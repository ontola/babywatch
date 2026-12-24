import 'dart:convert';

import 'package:atomic_flutter/atomic_flutter.dart';
import 'package:atomic_store_flutter/atomic_store_flutter.dart' show VaultSession;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Waar het Atomic-account staat.
final accountProvider = Uri.parse('https://atomic.place');

/// De sessie bij het account, in de veilige opslag.
class SecureSessionStore implements AtomicAccountSessionStore {
  // Op macOS de gewone sleutelhanger: de data-protection-sleutelhanger vraagt
  // een provisioning profile (keychain-access-groups).
  static const _secure = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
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

/// De ouder op deze telefoon heeft nog geen account bij atomic.place.
class NoAccount implements Exception {
  const NoAccount();
  @override
  String toString() => 'Je hebt nog geen account bij atomic.place.';
}

/// De sleutel van de ouder, om mee te tekenen: subject en privésleutel uit de
/// secret (base64 van JSON).
class AgentKey {
  AgentKey._(this.subject, this._seed);

  factory AgentKey.fromSecret(String secret) {
    final json = jsonDecode(utf8.decode(_bytes(secret))) as Map<String, dynamic>;
    return AgentKey._(json['subject'] as String, _bytes(json['privateKey'] as String));
  }

  final String subject;
  final List<int> _seed;

  static List<int> _bytes(String b64) =>
      base64Decode(base64.normalize(b64.trim().replaceAll('-', '+').replaceAll('_', '/')));

  Future<String> sign(String message) async {
    final algorithm = Ed25519();
    final pair = await algorithm.newKeyPairFromSeed(_seed);
    final signature = await algorithm.sign(utf8.encode(message), keyPair: pair);
    return base64Encode(signature.bytes);
  }
}

/// De sessie waarmee deze ouder bij de gedeelde opslag komt. Inloggen gaat
/// met de sleutel die al op de telefoon staat: geen browser en geen
/// wachtwoord, en een verlopen sessie vernieuwt vanzelf.
class AccountSession {
  AccountSession(this._secret,
      {AtomicAccountSessionStore? store, AtomicAccountClient Function()? client})
      : _store = store ?? SecureSessionStore(),
        _client = client ?? (() => AtomicAccountClient(accountProvider.toString()));

  final String? Function() _secret;
  final AtomicAccountSessionStore _store;
  final AtomicAccountClient Function() _client;

  /// De opgeslagen sessie, of een nieuwe. Gooit [NoAccount].
  Future<VaultSession> open() async {
    final saved = await _store.read();
    if (saved != null) {
      try {
        return parse(saved);
      } catch (_) {
        // Onleesbaar: opnieuw inloggen.
      }
    }
    return renew();
  }

  Future<VaultSession> renew() => _with((client, key) async {
        if (!await client.signInWithAgent(key.subject, key.sign)) {
          throw const NoAccount();
        }
        final session = client.exportSession();
        await _store.save(session);
        return parse(session);
      });

  /// Maakt een account voor deze ouder. atomic.place mailt een link; na een
  /// tik daarop werkt [open].
  Future<void> signUp(String email) =>
      _with((client, key) => client.signUpWithAgent(email, key.subject, key.sign));

  Future<T> _with<T>(Future<T> Function(AtomicAccountClient, AgentKey) run) async {
    final secret = _secret();
    if (secret == null) throw StateError('Geen sleutel op deze telefoon.');
    final client = _client();
    try {
      return await run(client, AgentKey.fromSecret(secret));
    } finally {
      client.close();
    }
  }

  static VaultSession parse(String saved) {
    final json = jsonDecode(saved) as Map<String, dynamic>;
    return VaultSession(
      origin: AtomicAccountClient.sessionOrigin(saved).toString(),
      token: json['token'] as String?,
      cookie: json['cookie'] as String?,
    );
  }
}
