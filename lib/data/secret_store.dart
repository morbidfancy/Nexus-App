import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Credentials for one instance. Stored only in the Android Keystore-backed
/// secure storage, never in the regular config or logs.
abstract interface class SecretStore {
  Future<String?> read(String instanceId, String name);
  Future<void> write(String instanceId, String name, String value);
  Future<void> deleteAll(String instanceId);
}

class SecureSecretStore implements SecretStore {
  SecureSecretStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _prefix = 'nexus_pulse.secret';

  String _key(String id, String name) => '$_prefix.$id.$name';

  @override
  Future<String?> read(String instanceId, String name) =>
      _storage.read(key: _key(instanceId, name));

  @override
  Future<void> write(String instanceId, String name, String value) =>
      _storage.write(key: _key(instanceId, name), value: value);

  @override
  Future<void> deleteAll(String instanceId) async {
    final all = await _storage.readAll();
    for (final key in all.keys) {
      if (key.startsWith('$_prefix.$instanceId.')) {
        await _storage.delete(key: key);
      }
    }
  }
}

/// For tests and previews.
class InMemorySecretStore implements SecretStore {
  final data = <String, String>{};

  @override
  Future<String?> read(String instanceId, String name) async =>
      data['$instanceId.$name'];

  @override
  Future<void> write(String instanceId, String name, String value) async =>
      data['$instanceId.$name'] = value;

  @override
  Future<void> deleteAll(String instanceId) async =>
      data.removeWhere((k, _) => k.startsWith('$instanceId.'));
}
