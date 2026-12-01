import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:pulse_metrics/pulse_metrics.dart';

import 'server.dart' show constantTimeEquals;

String _hash(String secret) => sha256.convert(utf8.encode(secret)).toString();

String _random(int bytes) {
  final rng = Random.secure();
  return base64Url
      .encode(List<int>.generate(bytes, (_) => rng.nextInt(256)))
      .replaceAll('=', '');
}

String _randomHex(int bytes) {
  final rng = Random.secure();
  return List<String>.generate(
    bytes,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class Device {
  const Device({
    required this.id,
    required this.name,
    required this.tokenHash,
    required this.scopes,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String tokenHash;
  final Set<Scope> scopes;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'tokenHash': tokenHash,
    'scopes': [for (final s in scopes) s.name],
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  static Device? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    final hash = j['tokenHash'];
    final created = DateTime.tryParse('${j['createdAt']}');
    if (id is! String || hash is! String || created == null) return null;
    return Device(
      id: id,
      name: j['name'] is String ? j['name'] as String : id,
      tokenHash: hash,
      scopes: Scope.parseList(j['scopes']),
      createdAt: created,
    );
  }
}

class _Pending {
  const _Pending(this.codeHash, this.deviceName, this.scopes, this.expiresAt);
  final String codeHash;
  final String deviceName;
  final Set<Scope> scopes;
  final DateTime expiresAt;

  Map<String, Object?> toJson() => {
    'codeHash': codeHash,
    'deviceName': deviceName,
    'scopes': [for (final s in scopes) s.name],
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };

  static _Pending? fromJson(Object? j) {
    if (j is! Map) return null;
    final hash = j['codeHash'];
    final expires = DateTime.tryParse('${j['expiresAt']}');
    if (hash is! String || expires == null) return null;
    return _Pending(
      hash,
      j['deviceName'] is String ? j['deviceName'] as String : 'Device',
      Scope.parseList(j['scopes']),
      expires,
    );
  }
}

/// Host identity, paired devices and pending enrollments, stored in
/// `<stateDir>/state.json`. Only hashes of tokens and codes are stored.
///
/// The host CLI (`pair`, `devices`, `revoke`) and the running agent share the
/// file; both write atomically and the agent reloads it when it changes.
class DeviceRegistry {
  DeviceRegistry._(this._file, this.hostId, this._devices, this._pending);

  final File _file;

  /// Random identity of this host, created once and kept.
  final String hostId;
  final List<Device> _devices;
  final List<_Pending> _pending;
  DateTime? _loadedModified;

  List<Device> get devices => List.unmodifiable(_devices);

  static Future<DeviceRegistry> open(String stateDir) async {
    final dir = Directory(stateDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}/state.json');
    if (!await file.exists()) {
      final created = DeviceRegistry._(file, _randomHex(16), [], []);
      await created._save();
      return created;
    }
    return _read(file);
  }

  static Future<DeviceRegistry> _read(File file) async {
    final json = jsonDecode(await file.readAsString());
    if (json is! Map || json['hostId'] is! String) {
      throw const FormatException('Agent state file is not valid');
    }
    final registry = DeviceRegistry._(
      file,
      json['hostId'] as String,
      [
        if (json['devices'] is List)
          for (final d in (json['devices'] as List).map(Device.fromJson)) ?d,
      ],
      [
        if (json['pending'] is List)
          for (final p in (json['pending'] as List).map(_Pending.fromJson)) ?p,
      ],
    );
    registry._loadedModified = await file.lastModified();
    return registry;
  }

  /// Reloads from disk when the host CLI changed the file.
  Future<void> refresh() async {
    final modified = await _file.lastModified();
    if (_loadedModified != null && !modified.isAfter(_loadedModified!)) return;
    final fresh = await _read(_file);
    if (fresh.hostId != hostId) {
      throw const FormatException('Agent host identity changed on disk');
    }
    _devices
      ..clear()
      ..addAll(fresh._devices);
    _pending
      ..clear()
      ..addAll(fresh._pending);
    _loadedModified = fresh._loadedModified;
  }

  Future<void> _save() async {
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert({
        'hostId': hostId,
        'devices': [for (final d in _devices) d.toJson()],
        'pending': [for (final p in _pending) p.toJson()],
      }),
      flush: true,
    );
    await tmp.rename(_file.path);
    _loadedModified = await _file.lastModified();
  }

  /// Creates a single-use enrollment code. Called by the host operator, which
  /// is the explicit host-side approval of the new device.
  Future<String> createEnrollment({
    required String deviceName,
    required Set<Scope> scopes,
    required DateTime now,
    Duration ttl = const Duration(minutes: 10),
  }) async {
    final code = _random(18);
    _pending
      ..removeWhere((p) => !now.isBefore(p.expiresAt))
      ..add(_Pending(_hash(code), deviceName, scopes, now.add(ttl)));
    await _save();
    return code;
  }

  /// Exchanges a valid, unexpired code for a new device token. The code is
  /// consumed whether or not it has expired. Returns null when invalid.
  Future<PairingResult?> redeem(String code, {required DateTime now}) async {
    final hash = _hash(code);
    final match = _pending.where((p) => constantTimeEquals(p.codeHash, hash));
    final pending = match.isEmpty ? null : match.first;
    if (pending == null) return null;
    _pending.remove(pending);
    if (!now.isBefore(pending.expiresAt)) {
      await _save();
      return null;
    }
    final token = _random(32);
    final device = Device(
      id: _randomHex(6),
      name: pending.deviceName,
      tokenHash: _hash(token),
      scopes: pending.scopes,
      createdAt: now,
    );
    _devices.add(device);
    await _save();
    return PairingResult(
      deviceId: device.id,
      token: token,
      scopes: device.scopes,
      hostId: hostId,
    );
  }

  /// The device a bearer token belongs to, or null.
  Device? authenticate(String token) {
    final hash = _hash(token);
    for (final d in _devices) {
      if (constantTimeEquals(d.tokenHash, hash)) return d;
    }
    return null;
  }

  Future<bool> revoke(String deviceId) async {
    final before = _devices.length;
    _devices.removeWhere((d) => d.id == deviceId);
    if (_devices.length == before) return false;
    await _save();
    return true;
  }
}
