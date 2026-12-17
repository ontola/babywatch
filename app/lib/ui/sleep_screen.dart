import 'package:material_ui/material_ui.dart';

import '../growth/growth_screen.dart';
import '../state.dart';
import 'sleep_stats.dart';
import 'theme.dart';

/// Analyse: wanneer slaapt de baby meestal (gemiddelden, patroon per uur van
/// de dag, slaapdagboek per dag) en hoe vaak eet de baby en hoe vaak een luier. Met weinig data toont het wat er is en zegt
/// het eerlijk dat het patroon nog niet betrouwbaar is.
class SleepScreen extends StatefulWidget {
  const SleepScreen({super.key, required this.state});

  final BabyState state;

  @override
  State<SleepScreen> createState() => _SleepScreenState();
}

class _SleepScreenState extends State<SleepScreen> {
  int _days = 7;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Analyse')),
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          final events = widget.state.visibleEvents;
          final growth = GrowthSection(state: widget.state);
          if (events.isEmpty) {
            return ListView(padding: const EdgeInsets.all(16), children: [
              const _Empty(),
              const SizedBox(height: 24),
              growth,
            ]);
          }
          final first =
              events.map((e) => e.startMs.toInt()).reduce((a, b) => a < b ? a : b);
          final now = DateTime.now();
          EventRate rate(String kind) => EventRate.compute(
                times: [
                  for (final e in events)
                    if (e.kind == kind) e.startMs.toInt(),
                ],
                firstMs: first,
                now: now,
                days: _days,
              );
          return SleepReport(
            SleepStats.compute(
              sleeps: [
                for (final e in events)
                  if (e.kind == 'sleep') (start: e.startMs.toInt(), end: e.endMs?.toInt()),
              ],
              firstMs: first,
              now: now,
              days: _days,
            ),
            feed: rate('feed'),
            diaper: rate('diaper'),
            days: _days,
            onDays: (v) => setState(() => _days = v),
            growth: growth,
          );
        },
      ),
    );
  }
}

/// De analyse zelf, los van de app-state.
class SleepReport extends StatelessWidget {
  const SleepReport(this.s,
      {super.key,
      required this.feed,
      required this.diaper,
      required this.days,
      required this.onDays,
      this.growth});

  final SleepStats s;
  final EventRate feed;
  final EventRate diaper;
  final int days;
  final ValueChanged<int> onDays;

  /// Groei (metingen en WHO-curves), tussen het slaappatroon en het dagboek.
  final Widget? growth;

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
        Text('Slaap', style: title),
        const SizedBox(height: 12),
        _Tiles(s),
        const SizedBox(height: 24),
        Text('Eten en luier', style: title),
        const SizedBox(height: 12),
        _RateTiles(feed, diaper),
        const SizedBox(height: 24),
        Text('Wanneer slaapt de baby?', style: title),
        const SizedBox(height: 4),
        const Text('Hoe vaak de baby op dat uur sliep',
            style: TextStyle(color: BabyColors.muted, fontSize: 13)),
        const SizedBox(height: 12),
        _HourChart(s.hourly),
        if (growth != null) ...[const SizedBox(height: 24), growth!],
        const SizedBox(height: 24),
        Text('Per dag', style: title),
        const SizedBox(height: 12),
        _Diary(s.days),
      ],
    );
  }
}

String _decimal(double v) => v.toStringAsFixed(1).replaceAll('.', ',');

/// Hoe vaak eten en luier: per hele dag (of vandaag, zolang er nog geen hele
/// dag is) en de gemiddelde tijd ertussen.
class _RateTiles extends StatelessWidget {
  const _RateTiles(this.feed, this.diaper);
  final EventRate feed;
  final EventRate diaper;

  @override
  Widget build(BuildContext context) {
    Widget row(EventRate r, Color color, String perDay, String today, String between) =>
        Row(children: [
          r.perDay == null
              ? _Tile('${r.today}', today, color)
              : _Tile(_decimal(r.perDay!), perDay, color),
          const SizedBox(width: 8),
          _Tile(r.interval == null ? '-' : shortDuration(r.interval!), between, color),
        ]);
    return Column(children: [
      row(feed, BabyColors.feed, 'keer eten per dag', 'keer eten vandaag', 'tussen voedingen'),
      const SizedBox(height: 8),
      row(diaper, BabyColors.diaper, 'luiers per dag', 'luiers vandaag', 'tussen luiers'),
    ]);
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.value, this.label, this.color);
  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: BabyColors.card,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value,
                style: TextStyle(
                    color: color,
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(color: BabyColors.muted, fontSize: 13)),
          ]),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Nog niets gelogd. Na een paar dagen loggen zie je hier hoe vaak '
            'de baby eet, een schone luier krijgt en wanneer de baby meestal slaapt.',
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
    Widget tile(String value, String label) => _Tile(value, label, BabyColors.sleep);
    return Column(children: [
      Row(children: [
        tile(dur(s.averagePerDay), 'slaap per dag'),
        const SizedBox(width: 8),
        tile(perDay == null ? '-' : _decimal(perDay),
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
