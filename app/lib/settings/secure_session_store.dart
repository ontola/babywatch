import 'package:atomic_flutter/atomic_flutter.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// De sessie bij het account, in de veilige opslag.
class SecureSessionStore implements AtomicAccountSessionStore {
  static const _secure = FlutterSecureStorage();
  static const _key = 'atomicAccountSession';

  @override
  Future<String?> read() async {
    try {
      return await _secure.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(String session) async {
    try {
      await _secure.write(key: _key, value: session);
    } catch (_) {}
  }

  @override
  Future<void> clear() async {
    try {
      await _secure.delete(key: _key);
    } catch (_) {}
  }
}
