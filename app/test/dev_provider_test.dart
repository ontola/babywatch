import 'dart:convert';
import 'dart:io';

import 'package:babywatch/atomic/vault_log.dart';
import 'package:babywatch/settings/account_provider.dart';
import 'package:babywatch/settings/secure_session_store.dart';
import 'package:babywatch/settings/settings.dart';
import 'package:babywatch/settings/welcome_screen.dart';
import 'package:babywatch/state.dart';
import 'package:flutter/foundation.dart' as foundation;
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart';

// Family discovery is covered by the native tests. Capture the identity the
// real welcome-screen sign-in hands to discovery.
class _Phone extends BabyState {
  _Phone() : super(Settings());
  String? recovered;
  @override
  Future<void> restoreFamily(String secret) async {
    recovered = secret;
  }
}

// Widget tests normally replace HTTP with a canned 400. Use a normal TLS
// client trusting only the temporary local fixture CA for these requests.
class _FixtureHttp extends HttpOverrides {}

void main() {
  final run = Platform.environment['BABYWATCH_PROVIDER_FIXTURE'];
  if (run == null) {
    test('gewone telefoon gebruikt de productieprovider', () {
      expect(babywatchAccountProvider.toString(), 'https://atomic.place');
      expect(FamilyVaultLog.available, isFalse);
    });
    return;
  }
  LiveTestWidgetsFlutterBinding();
  testWidgets('inloggen, sessie heropenen en Vault op dezelfde testprovider',
      (tester) async {
    final root = Directory(run);
    final devices = File('${root.path}/devices').readAsStringSync();
    final origin = File('${root.path}/origin').readAsStringSync();
    expect(babywatchAccountProvider.toString(), origin);
    expect(FamilyVaultLog.available, isTrue);
    final ca = SecurityContext()
      ..setTrustedCertificates('${root.path}/ca.pem');
    for (final role in ['writer', 'reader']) {
      final state = _Phone();
      FlutterSecureStorage.setMockInitialValues({});
      final client = IOClient(_FixtureHttp().createHttpClient(ca));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: const [sdk.DefaultMaterialLocalizations.delegate],
        home: WelcomeScreen(key: ValueKey(role), state: state, accountHttpClient: client),
      ));
      await tester.tap(find.text('Inloggen met Atomic'));
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (state.recovered == null && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(state.accountAddress, '$role@example.invalid');
      expect(state.recovered == File('$devices/$role-secret').readAsStringSync(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      final id = '0' * 64;
      final (base, token) = await FamilyVaultLog.connection(id);
      expect(base, '$origin/api/cloud-vault/$id/shared/');
      expect(token == role, isTrue);
      await File('${root.path}/$role.json').writeAsString(jsonEncode([base, token]));
    }
    final store = SecureSessionStore();
    await store.save(jsonEncode({'origin': 'https://other.invalid', 'token': 'synthetic'}));
    await expectLater(FamilyVaultLog.connection('0' * 64), throwsStateError);
  }, variant: TargetPlatformVariant.only(foundation.TargetPlatform.android));
}
