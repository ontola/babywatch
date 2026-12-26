import 'package:babywatch/monitor/resume_lost.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Map<String, String> lost;
  late List<String> started;
  var forgotten = false;
  var readyAfter = 0;

  LostTargets targets() => LostTargets(
        lost: () async => Map.of(lost),
        forget: () async => forgotten = true,
        start: (mode, id) async {
          if (readyAfter-- > 0) return false;
          started.add('$mode:$id');
          lost.remove(mode);
          return true;
        },
      );

  Future<String?> run() => resumeLost(targets(), tries: 3, wait: Duration.zero);

  setUp(() {
    lost = {};
    started = [];
    forgotten = false;
    readyAfter = 0;
  });

  test('niets gestopt: geen melding', () async {
    expect(await run(), isNull);
    expect(started, isEmpty);
  });

  test('meeluisteren gaat weer aan, ook als de camera nog moet laden', () async {
    lost = {'camera': 'reolink-1'};
    readyAfter = 2;
    expect(await run(), 'Meeluisteren was gestopt en staat weer aan.');
    expect(started, ['camera:reolink-1']);
    expect(forgotten, isFalse);
  });

  test('de babyfoon gaat weer aan', () async {
    lost = {'monitor': 'Kinderkamer'};
    expect(await run(), 'De babyfoon was gestopt en staat weer aan.');
  });

  test('lukt het niet, dan zegt de app dat', () async {
    lost = {'camera': 'weg'};
    readyAfter = 99;
    expect(await run(), contains('zelf weer aan'));
    expect(forgotten, isTrue);
  });

  test('intussen uitgezet: niet weer aanzetten', () async {
    lost = {'camera': 'reolink-1'};
    final t = LostTargets(
      lost: () async => Map.of(lost),
      forget: () async {},
      start: (mode, id) async {
        started.add(mode);
        lost.clear();
        return false;
      },
    );
    expect(await resumeLost(t, tries: 3, wait: Duration.zero), isNull);
    expect(started, ['camera']);
  });
}
