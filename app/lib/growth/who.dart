import 'dart:math' as math;

import 'who_tables.dart';

/// Wat we meten, met de eenheid zoals de app hem toont.
enum GrowthMeasure {
  weight('Gewicht', 'kg', 'Gewicht naar leeftijd'),
  length('Lengte', 'cm', 'Lengte naar leeftijd'),
  head('Hoofdomtrek', 'cm', 'Hoofdomtrek naar leeftijd');

  const GrowthMeasure(this.label, this.unit, this.chartTitle);
  final String label;
  final String unit;
  final String chartTitle;
}

enum BabySex { female, male }

/// De percentielen die de curves tonen, zoals op de WHO-groeicurves.
const whoPercentiles = [3, 15, 50, 85, 97];

/// De WHO Child Growth Standards (0 tot 5 jaar) voor één maat en geslacht,
/// met de LMS-methode: L (scheefheid), M (mediaan) en S (spreiding) per
/// leeftijd. Hieruit volgt bij elke meting een z-score en percentiel, en
/// bij elke leeftijd de waarde op een percentielcurve.
class WhoStandard {
  WhoStandard(this.measure, this.sex) : _rows = _table(measure, sex);

  final GrowthMeasure measure;
  final BabySex sex;
  final List<WhoRow> _rows;

  /// Tot welke leeftijd de tabellen gaan.
  int get maxDays => _rows.last.$1;

  static List<WhoRow> _table(GrowthMeasure m, BabySex s) => switch ((m, s)) {
        (GrowthMeasure.weight, BabySex.male) => whoWeightBoys,
        (GrowthMeasure.weight, BabySex.female) => whoWeightGirls,
        (GrowthMeasure.length, BabySex.male) => whoLengthBoys,
        (GrowthMeasure.length, BabySex.female) => whoLengthGirls,
        (GrowthMeasure.head, BabySex.male) => whoHeadBoys,
        (GrowthMeasure.head, BabySex.female) => whoHeadGirls,
      };

  /// L, M en S op [days] (lineair tussen de tabelrijen).
  (double, double, double) lms(double days) {
    final d = days.clamp(0, maxDays.toDouble()).toDouble();
    var i = 0;
    while (i < _rows.length - 2 && _rows[i + 1].$1 <= d) {
      i++;
    }
    final a = _rows[i], b = _rows[i + 1];
    final f = ((d - a.$1) / (b.$1 - a.$1)).clamp(0.0, 1.0);
    double lerp(double x, double y) => x + (y - x) * f;
    return (lerp(a.$2, b.$2), lerp(a.$3, b.$3), lerp(a.$4, b.$4));
  }

  /// De z-score van [value] (in kg of cm) op leeftijd [days].
  double zScore(double days, double value) {
    final (l, m, s) = lms(days);
    if (l.abs() < 1e-6) return math.log(value / m) / s;
    return (math.pow(value / m, l) - 1) / (l * s);
  }

  /// De waarde bij z-score [z] op leeftijd [days].
  double valueAt(double days, double z) {
    final (l, m, s) = lms(days);
    if (l.abs() < 1e-6) return m * math.exp(s * z);
    return m * math.pow(1 + l * s * z, 1 / l).toDouble();
  }

  /// De waarde op percentiel [p] (1 tot 99) op leeftijd [days].
  double percentileValue(double days, num p) => valueAt(days, zForPercentile(p / 100));

  /// Het percentiel (0 tot 100) van [value] op leeftijd [days].
  double percentile(double days, double value) => normalCdf(zScore(days, value)) * 100;
}

/// De standaardnormale verdeling: kans op een z-score lager dan [z].
double normalCdf(double z) => 0.5 * (1 + _erf(z / math.sqrt2));

/// De z-score bij kans [p] (0 tot 1), via bisectie: snel genoeg voor vijf
/// curves en precies genoeg voor een grafiek.
double zForPercentile(double p) {
  var lo = -6.0, hi = 6.0;
  for (var i = 0; i < 60; i++) {
    final mid = (lo + hi) / 2;
    if (normalCdf(mid) < p) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

// Abramowitz en Stegun 7.1.26, fout kleiner dan 1,5e-7.
double _erf(double x) {
  final sign = x < 0 ? -1.0 : 1.0;
  x = x.abs();
  const a1 = 0.254829592, a2 = -0.284496736, a3 = 1.421413741;
  const a4 = -1.453152027, a5 = 1.061405429, p = 0.3275911;
  final t = 1 / (1 + p * x);
  final y = 1 - (((((a5 * t + a4) * t) + a3) * t + a2) * t + a1) * t * math.exp(-x * x);
  return sign * y;
}
