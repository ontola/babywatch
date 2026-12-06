import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'sleep_stats.dart';
import 'theme.dart';

/// Wanneer slaapt de baby meestal? Gemiddelden, een patroon per uur van de dag
/// en een slaapdagboek per dag. Met weinig data toont het wat er is en zegt
/// het eerlijk dat het patroon nog niet betrouwbaar is.
class SleepScreen extends StatefulWidget {
  const SleepScreen({super.key, required this.state});

  final BabyState state;

  @override
  State<SleepScreen> createState() => _SleepScreenState();
}

class _SleepScreenState extends State<SleepScreen> {
  int _days = 7;

  SleepStats? _stats() {
    final events = widget.state.visibleEvents;
    if (events.isEmpty) return null;
    final first = events.map((e) => e.startMs.toInt()).reduce((a, b) => a < b ? a : b);
    return SleepStats.compute(
      sleeps: [
        for (final e in events)
          if (e.kind == 'sleep') (start: e.startMs.toInt(), end: e.endMs?.toInt()),
      ],
      firstMs: first,
      now: DateTime.now(),
      days: _days,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Slaap')),
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          final s = _stats();
          if (s == null || !s.hasSleep) return const _Empty();
          return SleepReport(
            s,
            days: _days,
            onDays: (v) => setState(() => _days = v),
          );
        },
      ),
    );
  }
}

/// De analyse zelf, los van de app-state.
class SleepReport extends StatelessWidget {
  const SleepReport(this.s, {super.key, required this.days, required this.onDays});

  final SleepStats s;
  final int days;
  final ValueChanged<int> onDays;

  @override
  Widget build(BuildContext context) {
    final title = Theme.of(context).textTheme.titleMedium;
    final complete = s.completeDays.length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 7, label: Text('7 dagen')),
            ButtonSegment(value: 14, label: Text('14 dagen')),
          ],
          selected: {days},
          showSelectedIcon: false,
          // Geen witte rand: vlakken in kaartkleur, de keuze in slaapblauw.
          style: SegmentedButton.styleFrom(
            side: BorderSide.none,
            backgroundColor: BabyColors.card,
            selectedBackgroundColor: BabyColors.sleepBg,
            selectedForegroundColor: BabyColors.sleep,
            foregroundColor: BabyColors.muted,
          ),
          onSelectionChanged: (v) => onDays(v.first),
        ),
        if (complete < 3) ...[
          const SizedBox(height: 12),
          _Note(complete == 0
              ? 'Nog geen hele dag gelogd. Na een paar dagen loggen zie je hier wanneer de baby meestal slaapt.'
              : 'Nog maar $complete ${complete == 1 ? 'hele dag' : 'hele dagen'} gelogd. Na een week wordt het patroon betrouwbaar.'),
        ],
        const SizedBox(height: 16),
        _Tiles(s),
        const SizedBox(height: 24),
        Text('Wanneer slaapt de baby?', style: title),
        const SizedBox(height: 4),
        const Text('Hoe vaak de baby op dat uur sliep',
            style: TextStyle(color: BabyColors.muted, fontSize: 13)),
        const SizedBox(height: 12),
        _HourChart(s.hourly),
        const SizedBox(height: 24),
        Text('Per dag', style: title),
        const SizedBox(height: 12),
        _Diary(s.days),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Nog geen slaapjes gelogd. Tik op de maan als de baby gaat slapen, '
            'dan zie je hier na een paar dagen het slaappatroon.',
            textAlign: TextAlign.center,
            style: TextStyle(color: BabyColors.muted),
          ),
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: BabyColors.sleepBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(text, style: const TextStyle(color: Color(0xFFE6E8EC))),
      );
}

/// Vier getallen bovenaan.
class _Tiles extends StatelessWidget {
  const _Tiles(this.s);
  final SleepStats s;

  @override
  Widget build(BuildContext context) {
    String dur(int? m) => m == null ? '-' : shortDuration(m);
    final perDay = s.napsPerDay;
    Widget tile(String value, String label) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: BabyColors.card,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value,
                  style: const TextStyle(
                      color: BabyColors.sleep,
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(color: BabyColors.muted, fontSize: 13)),
            ]),
          ),
        );
    return Column(children: [
      Row(children: [
        tile(dur(s.averagePerDay), 'slaap per dag'),
        const SizedBox(width: 8),
        tile(perDay == null ? '-' : perDay.toStringAsFixed(1).replaceAll('.', ','),
            'slaapjes per dag'),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        tile(dur(s.averageNap), 'gemiddeld slaapje'),
        const SizedBox(width: 8),
        tile(dur(s.longestNap), 'langste slaapje'),
      ]),
    ]);
  }
}

/// 24 staafjes: per uur van de dag hoe vaak de baby toen sliep.
class _HourChart extends StatelessWidget {
  const _HourChart(this.hourly);
  final List<double?> hourly;

  @override
  Widget build(BuildContext context) {
    const height = 96.0;
    final nowHour = DateTime.now().hour;
    return Column(children: [
      SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var h = 0; h < 24; h++)
              Expanded(
                child: Tooltip(
                  message: hourly[h] == null
                      ? '$h:00 nog geen data'
                      : '$h:00 tot ${h + 1}:00: ${(hourly[h]! * 100).round()}% geslapen',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Container(
                          height: hourly[h] == null ? 2 : 2 + (height - 2) * hourly[h]!,
                          decoration: BoxDecoration(
                            color: hourly[h] == null
                                ? const Color(0x14FFFFFF)
                                : BabyColors.sleep
                                    .withValues(alpha: h == nowHour ? 1 : 0.75),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      const _HourAxis(),
    ]);
  }
}

/// Subtiele uurgetallen onder een as van 0 tot 24 uur.
class _HourAxis extends StatelessWidget {
  const _HourAxis();

  @override
  Widget build(BuildContext context) => Row(children: [
        for (final h in const [0, 6, 12, 18])
          Expanded(
            child: Text('$h',
                style: const TextStyle(color: BabyColors.muted, fontSize: 11)),
          ),
      ]);
}

/// Slaapdagboek: per dag een balk van middernacht tot middernacht met de
/// slaapjes erin, en rechts het totaal.
class _Diary extends StatelessWidget {
  const _Diary(this.days);
  final List<SleepDay> days;

  static const _names = ['ma', 'di', 'wo', 'do', 'vr', 'za', 'zo'];

  @override
  Widget build(BuildContext context) {
    const labelWidth = 48.0;
    const totalWidth = 52.0;
    return Column(children: [
      for (final d in days)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            SizedBox(
              width: labelWidth,
              child: Text('${_names[d.day.weekday - 1]} ${d.day.day}',
                  style: const TextStyle(color: BabyColors.muted, fontSize: 13)),
            ),
            Expanded(
              child: SizedBox(
                height: 16,
                child: LayoutBuilder(builder: (context, c) {
                  final w = c.maxWidth;
                  return Stack(children: [
                    Positioned(
                      left: w * d.observedFrom,
                      width: w * (d.observedTo - d.observedFrom),
                      top: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0x14FFFFFF),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    for (final seg in d.segments)
                      Positioned(
                        left: w * seg.from,
                        width: (w * (seg.to - seg.from)).clamp(2.0, w),
                        top: 0,
                        bottom: 0,
                        child: Container(
                          decoration: BoxDecoration(
                            color: BabyColors.sleep,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                  ]);
                }),
              ),
            ),
            SizedBox(
              width: totalWidth,
              child: Text(shortDuration(d.asleepMinutes),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      color: d.complete ? const Color(0xFFE6E8EC) : BabyColors.muted,
                      fontSize: 13,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ]),
        ),
      const SizedBox(height: 2),
      const Row(children: [
        SizedBox(width: labelWidth),
        Expanded(child: _HourAxis()),
        SizedBox(width: totalWidth),
      ]),
    ]);
  }
}
