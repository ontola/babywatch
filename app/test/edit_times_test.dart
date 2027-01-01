import 'package:babywatch/settings/settings.dart';
import 'package:babywatch/src/rust/api/babywatch.dart';
import 'package:babywatch/state.dart';
import 'package:babywatch/ui/close_screen.dart';
import 'package:babywatch/ui/edit_times.dart';
import 'package:babywatch/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeState extends BabyState {
  _FakeState(this.events) : super(Settings());
  final List<EventDto> events;
  (String, int, int?)? saved;
  int saves = 0;
  Duration savingTakes = Duration.zero;

  @override
  List<EventDto> get visibleEvents => events;

  @override
  Future<bool> setTimes(String id, int startMs, int? endMs) async {
    saved = (id, startMs, endMs);
    saves++;
    await Future<void>.delayed(savingTakes);
    return true;
  }
}

void main() {
  group('ingetypte tijd', () {
    test('cijfers worden een tijd', () {
      expect(parseTypedTime('7'), (hour: 7, minute: 0));
      expect(parseTypedTime('7:15'), (hour: 7, minute: 15));
      expect(parseTypedTime('07:15'), (hour: 7, minute: 15));
      expect(parseTypedTime('715'), (hour: 7, minute: 15));
      expect(parseTypedTime('245'), (hour: 2, minute: 45));
      expect(parseTypedTime('2360'), isNull);
      expect(parseTypedTime('24'), isNull);
      expect(parseTypedTime('07:1'), isNull);
      expect(parseTypedTime(''), isNull);
    });

    final now = DateTime(2026, 12, 24, 10);
    test('valt op de dag die het dichtst bij ligt, nooit in de toekomst', () {
      expect(resolveTypedTime(6, 0, near: now, now: now), DateTime(2026, 12, 24, 6));
      expect(resolveTypedTime(22, 0, near: DateTime(2026, 12, 24, 2), now: now),
          DateTime(2026, 12, 23, 22));
      expect(resolveTypedTime(7, 30, near: DateTime(2026, 12, 23, 8), now: now),
          DateTime(2026, 12, 23, 7, 30));
      expect(resolveTypedTime(11, 0, near: now, now: now), DateTime(2026, 12, 23, 11));
    });

    test('een eindtijd valt na het begin', () {
      final start = DateTime(2026, 12, 23, 20);
      expect(resolveTypedTime(7, 0, near: DateTime(2026, 12, 23, 20, 5), now: now, after: start),
          DateTime(2026, 12, 24, 7));
      expect(resolveTypedTime(21, 0, near: now, now: now, after: start),
          DateTime(2026, 12, 23, 21));
    });
  });

  group('tijden wijzigen', () {
    final t = DateTime.now();
    final now = DateTime(t.year, t.month, t.day, t.hour, t.minute);
    int ago(int minutes) => now.subtract(Duration(minutes: minutes)).millisecondsSinceEpoch;
    EventDto sleep(String id, int start, int? end) =>
        EventDto(id: id, kind: 'sleep', startMs: ago(start), endMs: end == null ? null : ago(end));

    Future<_FakeState> open(WidgetTester tester, List<EventDto> events, {bool end = true}) async {
      final state = _FakeState(events);
      await tester.pumpWidget(MaterialApp(
        theme: babywatchTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => editTimes(context, state, events.last, end: end),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return state;
    }

    testWidgets('twee keer Opslaan sluit alleen dit venster', (tester) async {
      final state = await open(tester, [sleep('a', 120, 60)]);
      state.savingTakes = const Duration(milliseconds: 100);
      await tester.tap(find.text('Opslaan'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Opslaan'));
      await tester.pumpAndSettle();
      expect(state.saves, 1);
      expect(find.text('Opslaan'), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('sluiten na wachten laat het scherm eronder staan', (tester) async {
      late BuildContext sheet;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (c) {
                sheet = c;
                return const Text('venster');
              },
            ),
            child: const Text('hoofdscherm'),
          ),
        ),
      ));
      await tester.tap(find.text('hoofdscherm'));
      await tester.pumpAndSettle();
      closeScreen<void>(sheet);
      await tester.pump(const Duration(milliseconds: 50));
      closeScreen<void>(sheet);
      await tester.pumpAndSettle();
      expect(find.text('venster'), findsNothing);
      expect(find.text('hoofdscherm'), findsOneWidget);
    });

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Opslaan'));
      await tester.pumpAndSettle();
    }

    testWidgets('een gestopte slaap gaat weer door', (tester) async {
      final state = await open(tester, [sleep('s', 90, 10)]);
      await tester.tap(find.text('Slaapt nog'));
      await tester.pumpAndSettle();
      expect(find.text('slaapt nog'), findsOneWidget);
      await save(tester);
      expect(state.saved, ('s', ago(90), null));
    });

    testWidgets('een lopende slaap blijft open tot je een eind kiest', (tester) async {
      final state = await open(tester, [sleep('s', 90, null)]);
      await save(tester);
      expect(state.saved, ('s', ago(90), null));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nu'));
      await tester.pumpAndSettle();
      await save(tester);
      expect(state.saved!.$3, isNotNull);
    });

    testWidgets('alleen de laatste slaap kan doorgaan', (tester) async {
      await open(tester, [sleep('nieuw', 5, null), sleep('oud', 90, 10)]);
      expect(find.text('Slaapt nog'), findsNothing);
      expect(find.textContaining('nieuwere slaap'), findsOneWidget);
    });

    testWidgets('tik op de gekozen tijd en typ een andere', (tester) async {
      final state = await open(tester, [sleep('s', 30, null)], end: false);
      await tester.tapAt(tester.getCenter(find.byType(ListWheelScrollView)));
      await tester.pumpAndSettle();
      final want = now.subtract(const Duration(hours: 4));
      final digits = '${want.hour}'.padLeft(2, '0') + '${want.minute}'.padLeft(2, '0');
      await tester.enterText(find.byType(TextField), digits);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await save(tester);
      expect(state.saved, ('s', want.millisecondsSinceEpoch, null));
    });

    testWidgets('onzin typen geeft uitleg en slaat niets op', (tester) async {
      final state = await open(tester, [sleep('s', 30, null)], end: false);
      await tester.tapAt(tester.getCenter(find.byType(ListWheelScrollView)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '0775');
      await save(tester);
      expect(find.textContaining('geen tijd'), findsOneWidget);
      expect(state.saved, isNull);
    });

    testWidgets('tik op een andere tijd draait daarheen', (tester) async {
      final state = await open(tester, [sleep('s', 30, null)], end: false);
      await tester.tapAt(tester.getCenter(find.byType(ListWheelScrollView)) - const Offset(0, 48));
      await tester.pumpAndSettle();
      await save(tester);
      expect(state.saved, ('s', ago(31), null));
    });
  });
}
