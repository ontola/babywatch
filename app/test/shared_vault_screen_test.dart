import 'package:babywatch/atomic/vault_log.dart';
import 'package:babywatch/settings/vault_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DeviceLog extends Fake implements FamilyVaultLog {
  String? code;
  int syncs = 0;
  bool denied = false;
  @override
  Future<String?> enrollment() async => code;
  @override
  Future<void> enable(String id) async {
    if (denied) throw StateError('access denied');
    code = id;
  }

  @override
  Future<void> sync() async {
    syncs++;
  }

  @override
  Future<void> disable() async {
    code = null;
  }
}

void main() {
  testWidgets(
    'Vault staat uit tot toestemming, synchroniseert en kan weer uit',
    (tester) async {
      final log = _DeviceLog();
      await tester.pumpWidget(MaterialApp(home: VaultScreen(log)));
      await tester.pumpAndSettle();
      expect(find.text('Nu synchroniseren'), findsNothing);
      await tester.enterText(find.byType(TextField), 'gezinscode');
      log.denied = true;
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(log.code, isNull);
      expect(find.textContaining('Niet gelukt'), findsOneWidget);
      log.denied = false;
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(log.code, 'gezinscode');
      await tester.tap(find.text('Nu synchroniseren'));
      await tester.pumpAndSettle();
      expect(log.syncs, 1);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(log.code, isNull);
      expect(find.text('Nu synchroniseren'), findsNothing);
    },
  );
}
