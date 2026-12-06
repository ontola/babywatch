import 'package:babywatch/ui/sleep_stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int at(int day, int hour, [int minute = 0]) =>
      DateTime(2026, 12, day, hour, minute).millisecondsSinceEpoch;

  test('korte duur', () {
    expect(shortDuration(45), '45 min');
    expect(shortDuration(65), '1u05');
    expect(shortDuration(600), '10u00');
  });

  test('geen slaap', () {
    final s = SleepStats.compute(
        sleeps: [], firstMs: at(6, 8), now: DateTime(2026, 12, 6, 12), days: 7);
    expect(s.hasSleep, isFalse);
    expect(s.averagePerDay, isNull);
    expect(s.days, hasLength(1));
  });

  test('alleen vandaag: geen hele dag, wel slaapjes en uurpatroon', () {
    final s = SleepStats.compute(
      sleeps: [(start: at(6, 9), end: at(6, 10, 30)), (start: at(6, 13), end: null)],
      firstMs: at(6, 8),
      now: DateTime(2026, 12, 6, 14),
      days: 7,
    );
    expect(s.completeDays, isEmpty);
    expect(s.averagePerDay, isNull);
    expect(s.naps, [90]);
    expect(s.ongoing, isTrue);
    expect(s.days.single.asleepMinutes, 150);
    expect(s.hourly[7], isNull);
    expect(s.hourly[8], 0);
    expect(s.hourly[9], 1);
    expect(s.hourly[10], 0.5);
    expect(s.hourly[13], 1);
    expect(s.hourly[15], isNull);
  });

  test('nachtslaap over middernacht telt op beide dagen', () {
    final s = SleepStats.compute(
      sleeps: [
        (start: at(3, 20), end: at(4, 6)),
        (start: at(4, 13), end: at(4, 14)),
        (start: at(4, 20), end: at(5, 6)),
      ],
      firstMs: at(3, 7),
      now: DateTime(2026, 12, 5, 12),
      days: 7,
    );
    // 3 dec (deels), 4 dec (heel), 5 dec (tot nu). Nieuwste eerst.
    expect(s.days.map((d) => d.day.day), [5, 4, 3]);
    final full = s.completeDays.single;
    expect(full.day.day, 4);
    expect(full.asleepMinutes, 6 * 60 + 60 + 4 * 60);
    expect(s.averagePerDay, 11 * 60);
    expect(s.napsPerDay, 2);
    expect(full.segments, hasLength(3));
    expect(s.longestNap, 600);
    expect(s.averageNap, (600 + 60 + 600) ~/ 3);
  });

  test('periode knipt oudere data af', () {
    final s = SleepStats.compute(
      sleeps: [(start: at(1, 10), end: at(1, 11)), (start: at(6, 10), end: at(6, 11))],
      firstMs: at(1, 8),
      now: DateTime(2026, 12, 6, 12),
      days: 2,
    );
    expect(s.days.map((d) => d.day.day), [6, 5]);
    expect(s.naps, [60]);
  });

  test('eten en luier: per hele dag, tussentijd en vandaag', () {
    final r = EventRate.compute(
      times: [at(4, 3), at(4, 6), at(4, 9), at(4, 12), at(5, 2), at(5, 5), at(5, 8)],
      firstMs: at(3, 23),
      now: DateTime(2026, 12, 5, 9),
      days: 7,
    );
    expect(r.perDay, 4);
    expect(r.today, 3);
    expect(r.interval, ((at(5, 8) - at(4, 3)) / 6 / 60000).round());
  });

  test('eten: nog geen hele dag', () {
    final r = EventRate.compute(
        times: [at(6, 9)], firstMs: at(6, 8), now: DateTime(2026, 12, 6, 12), days: 7);
    expect(r.perDay, isNull);
    expect(r.interval, isNull);
    expect(r.today, 1);
  });
}
