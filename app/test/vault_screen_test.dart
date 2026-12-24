import 'package:atomic_sync_flutter/atomic_sync_flutter.dart' show SharedVaultInfo;
import 'package:babywatch/atomic/family_vault.dart';
import 'package:babywatch/family/members.dart';
import 'package:babywatch/settings/settings.dart';
import 'package:babywatch/settings/vault_screen.dart';
import 'package:babywatch/state.dart';
import 'package:babywatch/ui/actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Een vault zonder netwerk: [away] doet niet open.
class _Vault extends ChangeNotifier implements FamilyVault {
  List<String> writers = ['did:ad:agent:noor', 'did:ad:agent:sam'];
  List<String> away = [];
  int calls = 0;

  @override
  List<String> former = ['did:ad:agent:sam'];
  @override
  bool get shared => true;
  @override
  SharedVaultInfo? get info => SharedVaultInfo(owner: 'did:ad:agent:ik', writers: writers);

  @override
  Future<int> pairAgain(Iterable<FamilyDevice> devices) async {
    calls++;
    if (away.isNotEmpty) throw StillAway(away);
    writers = stayingWriters(writers, former);
    former = [];
    notifyListeners();
    return writers.length;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Vault vault;
  late BabyState state;

  setUp(() {
    vault = _Vault();
    state = BabyState(Settings()..sharing = true)
      ..vault = vault
      ..members = const [
        FamilyMember(agent: 'did:ad:agent:noor', name: 'Noor', canWrite: true, devices: []),
        FamilyMember(agent: 'did:ad:agent:sam', name: 'Sam', canWrite: false, devices: []),
      ];
  });

  Future<void> open(WidgetTester t) =>
      t.pumpWidget(MaterialApp(home: VaultScreen(state: state)));

  testWidgets('opnieuw koppelen: eerst iemand afwezig, daarna gelukt', (t) async {
    vault.away = ['did:ad:agent:noor'];
    await open(t);
    expect(find.textContaining('Sam hoort niet meer bij het gezin'), findsOneWidget);
    expect(find.textContaining('op de telefoon van Noor'), findsOneWidget);
    expect(find.text('Andere telefoons toelaten'), findsNothing);

    await t.tap(find.text('Opnieuw koppelen'));
    await t.pumpAndSettle();
    expect(find.textContaining('Noor is er niet bij'), findsOneWidget);
    expect(find.text('Opnieuw koppelen'), findsOneWidget, reason: 'nog een keer kunnen');

    vault.away = [];
    await t.tap(find.text('Opnieuw koppelen'));
    await t.pumpAndSettle();
    expect(vault.calls, 2);
    expect(find.textContaining('gestopt voor Sam'), findsOneWidget);
    expect(find.text('Opnieuw koppelen'), findsNothing);
    expect(find.text('Andere telefoons toelaten'), findsOneWidget);
  });

  testWidgets('blijft er niemand over, dan hoeft er geen telefoon bij', (t) async {
    vault.writers = ['did:ad:agent:sam'];
    await open(t);
    expect(find.textContaining('alleen verder'), findsOneWidget);
  });

  testWidgets('zonder verandering geen stap om opnieuw te koppelen', (t) async {
    vault.former = [];
    await open(t);
    expect(find.text('Opnieuw koppelen'), findsNothing);
  });

  testWidgets('de tegel op het hoofdscherm brengt je erheen', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: ActionList(state: state, watchLinked: true)))));
    await t.tap(find.text('Koppel de telefoons opnieuw'));
    await t.pumpAndSettle();
    expect(find.text('Opnieuw koppelen'), findsOneWidget);
  });
}
