import 'dart:convert';

import 'package:atomic_flutter/atomic_flutter.dart' show AtomicAccountClient;
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/account_provider.dart';
import '../settings/secure_session_store.dart';
import 'family_store.dart';

/// Optional foreground delivery of entries from one paired family's baby log.
class FamilyVaultLog {
  FamilyVaultLog(this.family, this.drive, this.parent);
  static const available = bool.fromEnvironment('BABYWATCH_SHARED_VAULT');
  final FamilyStore family;
  final String drive;
  final String parent;
  String get _key => 'babywatch.vault.v1.$drive.${family.agent}';
  Future<String?> enrollment() async =>
      (await SharedPreferences.getInstance()).getString(_key);

  static Future<(String, String)> connection(String id) async {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id)) {
      throw const FormatException('Voer de Vault-code van het gezin in.');
    }
    final session = await SecureSessionStore().read();
    if (session == null) {
      throw StateError('Log eerst in met je Atomic-account.');
    }
    final origin = AtomicAccountClient.sessionOrigin(session);
    if (devAccountProvider.isNotEmpty && origin != babywatchAccountProvider) {
      throw StateError('Log opnieuw in bij de testprovider van deze dev-app.');
    }
    final saved = jsonDecode(session) as Map<String, dynamic>;
    final token = (saved['token'] ?? saved['cookie']) as String?;
    if (token == null || token.isEmpty) {
      throw StateError('Log opnieuw in met je Atomic-account.');
    }
    return (
      origin.replace(path: '/api/cloud-vault/$id/shared/').toString(),
      token,
    );
  }

  Future<void> enable(String id) async {
    final (base, session) = await connection(id);
    await family.node.handle.enableVaultLog(
      drive: drive,
      parent: parent,
      base: base,
      session: session,
    );
    await (await SharedPreferences.getInstance()).setString(_key, id);
  }

  Future<void> disable() async {
    await family.node.handle.disableVaultLog(parent: parent);
    await (await SharedPreferences.getInstance()).remove(_key);
  }

  Future<void> sync() async {
    final id = await enrollment();
    if (id == null) return;
    final (base, session) = await connection(id);
    await family.node.handle.syncVaultLog(
      drive: drive,
      parent: parent,
      base: base,
      session: session,
    );
  }
}
