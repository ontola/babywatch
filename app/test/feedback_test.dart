import 'dart:convert';
import 'dart:io';

import 'package:babywatch/feedback/feedback_screen.dart';
import 'package:babywatch/feedback/reporter.dart';
import 'package:babywatch/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const dsn = 'https://abc123@ingest.example.org/42';
const phone = ReportContext(version: '1.0.0', build: '3', platform: 'android');

List<Map<String, dynamic>> parts(String envelope) =>
    const LineSplitter().convert(envelope).map((l) => jsonDecode(l) as Map<String, dynamic>).toList();

void main() {
  late List<String> sent;
  late int status;
  late Reporter reporter;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
        appName: 'Babywatch', packageName: 'x', version: '1.0.0', buildNumber: '3', buildSignature: '');
    sent = [];
    status = 200;
    reporter = Reporter(
      dsn: dsn,
      post: (_, _, body) async {
        sent.add(body);
        return status;
      },
    );
  });

  test('alleen een https-DSN met publieke sleutel', () {
    expect('${envelopeEndpoint(dsn)}', 'https://ingest.example.org/api/42/envelope/');
    for (final bad in [
      '',
      'http://abc@ingest.example.org/42',
      'https://abc:geheim@ingest.example.org/42',
      'https://ingest.example.org/42',
      'https://abc@ingest.example.org/geen-project',
      'https://abc@ingest.example.org/42?a=b',
    ]) {
      expect(envelopeEndpoint(bad), isNull);
    }
    expect(Reporter(dsn: '').available, isFalse);
    expect(Reporter.instance.available, isTrue);
  });

  test('een fout gaat mee zonder tekst, URL of lokaal pad', () {
    final data = errorEnvelope(
      StateError('geheim http://admin:geheim@192.168.0.2/cam'),
      StackTrace.fromString('#0      BabyState.press.<anonymous closure> (package:babywatch/state.dart:42:7)\n'
          '#1      geheim (file:///geheim/map/file.dart:100:2)\n'
          '<asynchronous suspension>\n'
          '#2      Timer._run (dart:async-patch/timer.dart:12:8)\n'),
      'a' * 32,
      phone,
    );
    expect(data, isNot(contains('geheim')));
    expect(data, isNot(contains('192.168')));
    final [head, item, event] = parts(data);
    expect(head['event_id'], 'a' * 32);
    expect(item['type'], 'event');
    expect(event['release'], 'nl.ontola.babywatch@1.0.0+3');
    expect(event['user'], {'geo': <String, Object>{}});
    final exception = event['exception']['values'].single;
    expect(exception['type'], 'StateError');
    expect(exception['stacktrace']['frames'].map((f) => f['lineno']), [12, 42]);
    expect(exception['stacktrace']['frames'].last['function'], 'BabyState.press.<anonymous closure>');
  });

  test('een echte stacktrace levert regels op', () {
    try {
      phone.platformLabel.substring(99);
    } catch (_, stack) {
      expect(safeFrames(stack), isNotEmpty);
    }
  });

  test('fouten gaan pas weg na toestemming, en dezelfde maar één keer', () async {
    await reporter.captureError(StateError('x'), StackTrace.empty);
    expect(sent, isEmpty);
    await reporter.setCrashReports(true);
    await reporter.captureError(StateError('x'), StackTrace.empty);
    await reporter.captureError(StateError('y'), StackTrace.empty);
    expect(sent, hasLength(1));
    expect(reporter.lastErrorId, hasLength(32));
    final later = Reporter(dsn: dsn);
    await later.load();
    expect(later.crashReports, isTrue);
  });

  test('hooguit tien fouten per start', () async {
    await reporter.setCrashReports(true);
    for (var i = 0; i < 30; i++) {
      await reporter.captureError(StateError('x'), StackTrace.fromString('#0      f (package:babywatch/a.dart:$i:1)'));
    }
    expect(sent, hasLength(10));
  });

  test('een mislukte melding geeft zelf geen fout', () async {
    final offline = Reporter(dsn: dsn, post: (_, _, _) async => throw const FormatException());
    await offline.setCrashReports(true);
    await offline.captureError(StateError('x'), null);
    expect(offline.lastErrorId, isNull);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: babywatchTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => FeedbackScreen(from: 'Instellingen', reporter: reporter))),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  test('de titel bevat niets van de gebruiker', () {
    final event = parts(feedbackEnvelope(
            message: 'geheim', contact: 'ik@example.org', screen: 'Opstarten', errorId: 'e1', id: 'i', context: phone))
        .last;
    expect(event['message'], 'Feedback (Opstarten)');
    expect(event['extra']['bericht'], 'geheim');
    expect(event['tags']['fout'], 'e1');
  });

  testWidgets('feedback toont en verstuurt alleen de genoemde context', (tester) async {
    await open(tester);
    expect(find.textContaining('Versie: 1.0.0 (3)'), findsOneWidget);
    await tester.tap(find.text('Versturen'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty, reason: 'leeg bericht');

    await tester.enterText(find.byType(TextField).first, ' De knop doet niets\nOp het horloge wel ');
    await tester.pump();
    await tester.tap(find.text('Versturen'));
    await tester.pumpAndSettle();
    expect(find.text('Verstuurd. Dank je wel!'), findsOneWidget);
    final [_, item, event] = parts(sent.single);
    expect(item['type'], 'event');
    expect(event['message'], 'Feedback (Instellingen)');
    expect(event['extra'], {'bericht': 'De knop doet niets\nOp het horloge wel'});
    expect(event['fingerprint'], [event['event_id']]);
    expect(event['user'], {'geo': <String, Object>{}}, reason: 'geen adres ingevuld');
    expect(event['tags'], {'os': Platform.operatingSystem, 'soort': 'feedback', 'versie': '1.0.0', 'scherm': 'Instellingen'});
    expect(event.keys.toSet(), {
      'event_id', 'timestamp', 'platform', 'environment', 'release', 'dist', 'tags', 'sdk', 'user', 'level', 'message', 'extra', 'fingerprint', //
    });
  });

  testWidgets('lukt versturen niet, dan blijft de tekst staan', (tester) async {
    status = 500;
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'Hallo');
    await tester.enterText(find.byType(TextField).last, 'ik@example.org');
    await tester.pump();
    await tester.tap(find.text('Versturen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Versturen lukte niet'), findsOneWidget);
    expect(find.text('Hallo'), findsOneWidget);
    expect(parts(sent.single).last['user']['email'], 'ik@example.org');
  });

  testWidgets('de schakelaar staat standaard uit', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CrashReportsSwitch(reporter: reporter))));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(reporter.crashReports, isTrue);
  });
}
