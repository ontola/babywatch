import 'package:babywatch/growth/growth_log.dart';
import 'package:babywatch/growth/growth_screen.dart';
import 'package:babywatch/growth/who.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WHO-standaard', () {
    test('mediaan bij de geboorte en op 1 jaar (WHO-tabellen)', () {
      final boys = WhoStandard(GrowthMeasure.weight, BabySex.male);
      expect(boys.percentileValue(0, 50), closeTo(3.3464, 0.001));
      expect(boys.percentileValue(365, 50), closeTo(9.6, 0.05));
      final girls = WhoStandard(GrowthMeasure.length, BabySex.female);
      expect(girls.percentileValue(0, 50), closeTo(49.1, 0.05));
      final head = WhoStandard(GrowthMeasure.head, BabySex.female);
      expect(head.percentileValue(0, 50), closeTo(33.9, 0.05));
    });

    test('P3 en P97 zoals de WHO-percentieltabel', () {
      // WHO weight-for-age boys, 0 maanden: P3 2,5 kg, P97 4,3 kg.
      final boys = WhoStandard(GrowthMeasure.weight, BabySex.male);
      expect(boys.percentileValue(0, 3), closeTo(2.5, 0.05));
      expect(boys.percentileValue(0, 97), closeTo(4.3, 0.05));
    });

    test('percentiel en waarde zijn elkaars omgekeerde', () {
      final s = WhoStandard(GrowthMeasure.weight, BabySex.female);
      for (final p in [3, 15, 50, 85, 97]) {
        final v = s.percentileValue(100, p);
        expect(s.percentile(100, v), closeTo(p, 0.05));
      }
    });
  });

  test('meting naar entry en terug', () {
    const m = Measurement(atMs: 1000, weightG: 4250, lengthMm: 545, note: 'cb');
    final f = m.toFields();
    expect(f['kind'], 'measurement');
    expect(f['t'], 'Gewicht 4,25 kg, Lengte 54,5 cm');
    expect(f.containsKey('head-circumference-mm'), isFalse);
    final back = Measurement.fromFields({...f, 'id': 'p#k', 'a': 'agent'})!;
    expect(back.weightG, 4250);
    expect(back.lengthMm, 545);
    expect(back.headMm, isNull);
    expect(back.extra['a'], 'agent');
    expect(Measurement.fromFields({'kind': 'feed', 'start': 1}), isNull);
  });

  test('leeftijd zoals ouders hem zeggen', () {
    expect(ageLabel(3), '3 dagen');
    expect(ageLabel(42), '6 weken');
    expect(ageLabel(200), '6 maanden');
    expect(ageLabel(800), '2 jaar en 2 mnd');
  });
}
