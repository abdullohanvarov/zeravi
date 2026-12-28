import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Optional password/passphrase storage in the desktop keyring. Failures are
/// never fatal: the app falls back to asking.
class Credentials {
  const Credentials([this.storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage storage;

  String _key(String id) => 'server-secret-$id';

  Future<String?> read(String id) async {
    try {
      return await storage
          .read(key: _key(id))
          .timeout(const Duration(seconds: 60));
    } catch (_) {
      return null;
    }
  }

  /// Returns false when the keyring is missing, locked or refuses.
  Future<bool> save(String id, String secret) async {
    try {
      await storage.write(key: _key(id), value: secret);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> remove(String id) async {
    try {
      await storage.delete(key: _key(id));
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
