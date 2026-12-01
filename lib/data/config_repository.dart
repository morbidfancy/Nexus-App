import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_config.dart';
import 'config_codec.dart';

/// Minimal key-value storage, so persistence can be tested without plugins.
abstract interface class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

class SharedPreferencesStore implements KeyValueStore {
  SharedPreferencesStore(this._prefs);
  final SharedPreferencesAsync _prefs;

  @override
  Future<String?> read(String key) => _prefs.getString(key);

  @override
  Future<void> write(String key, String value) => _prefs.setString(key, value);

  @override
  Future<void> remove(String key) => _prefs.remove(key);
}

class InMemoryStore implements KeyValueStore {
  InMemoryStore([Map<String, String>? initial]) : data = {...?initial};
  final Map<String, String> data;

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> remove(String key) async => data.remove(key);
}

/// Loads and saves [AppConfig]. Secrets never pass through here.
class ConfigRepository {
  ConfigRepository(this._store, {this.clock = DateTime.now});

  static const configKey = 'nexus_pulse.config';
  static const legacyKey = 'nexus-config';

  final KeyValueStore _store;

  /// Injected for tests.
  final DateTime Function() clock;

  /// Loads the config. Unreadable data is copied to a backup key before
  /// defaults are used, so it is never silently lost.
  Future<AppConfig> load() async {
    final raw = await _store.read(configKey) ?? await _readLegacy();
    if (raw == null) return AppConfig();
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      await _backup(raw);
      return AppConfig();
    }
    return decodeConfig(json);
  }

  Future<void> save(AppConfig config) =>
      _store.write(configKey, jsonEncode(encodeConfig(config)));

  /// The prototype stored `{"state": {"services": ...}}` under a zustand key.
  Future<String?> _readLegacy() async {
    final raw = await _store.read(legacyKey);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map && json['state'] is Map) return jsonEncode(json['state']);
    } on FormatException {
      return null;
    }
    return raw;
  }

  Future<void> _backup(String raw) => _store.write(
    '$configKey.unreadable.${clock().millisecondsSinceEpoch}',
    raw,
  );
}
