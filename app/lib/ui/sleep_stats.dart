/// Rekenwerk voor de slaapanalyse, los van Flutter zodat het te testen is.
///
/// Alles werkt op lokale tijd. Een dag telt pas mee vanaf het eerste gelogde
/// moment (van welke soort ook): daarvoor weten we niet of de baby sliep. Een
/// slaapje dat nog loopt telt mee tot nu.
library;

/// Duur kort en leesbaar: "45 min", "1u05".
String shortDuration(int minutes) {
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60}u${(minutes % 60).toString().padLeft(2, '0')}';
}

/// Eén slaapje, in milliseconden sinds epoch. `end` is null als het nog loopt.
typedef Sleep = ({int start, int? end});

/// Een stuk slaap binnen één dag, als fractie van die dag (0..1).
typedef DaySegment = ({double from, double to});

class SleepDay {
  SleepDay({
    required this.day,
    required this.observedFrom,
    required this.observedTo,
    required this.asleepMinutes,
    required this.segments,
    required this.complete,
  });

  /// Middernacht aan het begin van de dag.
  final DateTime day;

  /// Welk deel van de dag we kennen (fracties): vóór het eerste gelogde
  /// moment of na nu weten we niets.
  final double observedFrom;
  final double observedTo;

  final int asleepMinutes;
  final List<DaySegment> segments;

  /// De hele dag ligt binnen de gelogde periode en is voorbij.
  final bool complete;
}

class SleepStats {
  SleepStats._({
    required this.days,
    required this.hourly,
    required this.naps,
    required this.ongoing,
  });

  /// Nieuwste dag eerst; alleen dagen waar we iets van weten.
  final List<SleepDay> days;

  /// Per uur van de dag (0..23): welk deel van de tijd de baby sliep, over
  /// alle dagen in de periode. Null als we dat uur nog nooit gezien hebben.
  final List<double?> hourly;

  /// Afgeronde slaapjes in de periode, in minuten.
  final List<int> naps;

  /// Slaapt de baby nu?
  final bool ongoing;

  bool get hasSleep => naps.isNotEmpty || ongoing;

  List<SleepDay> get completeDays => days.where((d) => d.complete).toList();

  /// Gemiddelde slaap per hele dag, in minuten. Null zonder hele dag.
  int? get averagePerDay {
    final c = completeDays;
    if (c.isEmpty) return null;
    return (c.fold<int>(0, (s, d) => s + d.asleepMinutes) / c.length).round();
  }

  /// Gemiddeld aantal slaapjes per hele dag (een slaapje telt op de dag waarop
  /// het begon).
  double? napsPerDay;

  int? get averageNap =>
      naps.isEmpty ? null : (naps.fold<int>(0, (s, n) => s + n) / naps.length).round();

  int? get longestNap => naps.isEmpty ? null : naps.reduce((a, b) => a > b ? a : b);

  static DateTime _midnight(DateTime t) => DateTime(t.year, t.month, t.day);

  /// [firstMs]: het eerste gelogde moment, van welke soort ook. [days]: hoeveel
  /// dagen terug, vandaag meegeteld.
  static SleepStats compute({
    required List<Sleep> sleeps,
    required int firstMs,
    required DateTime now,
    required int days,
  }) {
    final nowMs = now.millisecondsSinceEpoch;
    final today = _midnight(now);
    final periodStart = DateTime(today.year, today.month, today.day - (days - 1));
    final windowStart =
        firstMs > periodStart.millisecondsSinceEpoch ? firstMs : periodStart.millisecondsSinceEpoch;

    final spans = [
      for (final s in sleeps)
        if ((s.end ?? nowMs) > windowStart && s.start < nowMs)
          (start: s.start < windowStart ? windowStart : s.start, end: s.end ?? nowMs),
    ];

    final hourAsleep = List<int>.filled(24, 0);
    final hourSeen = List<int>.filled(24, 0);
    int overlap(int a, int b) {
      var total = 0;
      for (final s in spans) {
        final from = s.start > a ? s.start : a;
        final to = s.end < b ? s.end : b;
        if (to > from) total += to - from;
      }
      return total;
    }

    final out = <SleepDay>[];
    var napsOnCompleteDays = 0;
    for (var i = days - 1; i >= 0; i--) {
      final day = DateTime(periodStart.year, periodStart.month, periodStart.day + i);
      final dayStart = day.millisecondsSinceEpoch;
      final dayEnd = DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;
      final from = windowStart > dayStart ? windowStart : dayStart;
      final to = nowMs < dayEnd ? nowMs : dayEnd;
      if (to <= from) continue;
      final len = (dayEnd - dayStart).toDouble();
      final complete = from == dayStart && to == dayEnd;

      for (var h = 0; h < 24; h++) {
        final hs = DateTime(day.year, day.month, day.day, h).millisecondsSinceEpoch;
        final he = DateTime(day.year, day.month, day.day, h + 1).millisecondsSinceEpoch;
        final a = hs > from ? hs : from;
        final b = he < to ? he : to;
        if (b <= a) continue;
        hourSeen[h] += b - a;
        hourAsleep[h] += overlap(a, b);
      }

      final segments = <DaySegment>[];
      for (final s in spans) {
        final a = s.start > from ? s.start : from;
        final b = s.end < to ? s.end : to;
        if (b > a) segments.add((from: (a - dayStart) / len, to: (b - dayStart) / len));
      }
      if (complete) {
        napsOnCompleteDays +=
            sleeps.where((s) => s.start >= dayStart && s.start < dayEnd).length;
      }
      out.add(SleepDay(
        day: day,
        observedFrom: (from - dayStart) / len,
        observedTo: (to - dayStart) / len,
        asleepMinutes: overlap(from, to) ~/ 60000,
        segments: segments,
        complete: complete,
      ));
    }

    final stats = SleepStats._(
      days: out,
      hourly: [
        for (var h = 0; h < 24; h++) hourSeen[h] == 0 ? null : hourAsleep[h] / hourSeen[h],
      ],
      naps: [
        for (final s in sleeps)
          if (s.end != null && s.start >= windowStart && s.end! > s.start)
            (s.end! - s.start) ~/ 60000,
      ],
      ongoing: sleeps.any((s) => s.end == null && s.start < nowMs),
    );
    final c = stats.completeDays.length;
    stats.napsPerDay = c == 0 ? null : napsOnCompleteDays / c;
    return stats;
  }
}

/// Hoe vaak iets gebeurt (eten, luier) over de laatste [days] dagen.
class EventRate {
  EventRate._(this.perDay, this.interval, this.today);

  /// Gemiddeld aantal per hele dag; null zonder hele dag.
  final double? perDay;

  /// Gemiddelde tijd tussen twee keer, in minuten; null bij minder dan twee.
  final int? interval;

  /// Hoe vaak vandaag tot nu.
  final int today;

  static EventRate compute({
    required List<int> times,
    required int firstMs,
    required DateTime now,
    required int days,
  }) {
    final nowMs = now.millisecondsSinceEpoch;
    final today = DateTime(now.year, now.month, now.day);
    final periodStart = DateTime(today.year, today.month, today.day - (days - 1));
    final windowStart =
        firstMs > periodStart.millisecondsSinceEpoch ? firstMs : periodStart.millisecondsSinceEpoch;
    final inWindow = [
      for (final t in times)
        if (t >= windowStart && t <= nowMs) t,
    ]..sort();

    var completeDays = 0;
    var onCompleteDays = 0;
    for (var i = 0; i < days - 1; i++) {
      final day = DateTime(periodStart.year, periodStart.month, periodStart.day + i);
      final dayStart = day.millisecondsSinceEpoch;
      final dayEnd = DateTime(day.year, day.month, day.day + 1).millisecondsSinceEpoch;
      if (dayStart < windowStart || dayEnd > nowMs) continue;
      completeDays++;
      onCompleteDays += inWindow.where((t) => t >= dayStart && t < dayEnd).length;
    }

    return EventRate._(
      completeDays == 0 ? null : onCompleteDays / completeDays,
      inWindow.length < 2
          ? null
          : ((inWindow.last - inWindow.first) / (inWindow.length - 1) / 60000).round(),
      inWindow.where((t) => t >= today.millisecondsSinceEpoch).length,
    );
  }
}
