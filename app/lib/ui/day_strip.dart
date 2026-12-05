import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import 'theme.dart';

/// De afgelopen 24 uur als drie rijen stipjes (één per half uur): wanneer hij
/// at, sliep en een schone luier kreeg. Bij de luier kleuren de stipjes na een
/// verschoning langzaam op, zodat je ziet dat het weer tijd wordt.
class DayStrip extends StatelessWidget {
  const DayStrip({super.key, required this.events, required this.hidden, this.now});

  final List<EventDto> events;
  final Set<String> hidden;
  final DateTime? now;

  static const slots = 48;
  static const slotMs = 30 * 60 * 1000;

  /// Luier-urgentie: tot [diaperCalmHours] na een verschoning blijft de rij
  /// rustig, daarna kleurt hij zacht op tot [diaperDueHours].
  static const diaperCalmHours = 1.5;
  static const diaperDueHours = 3.5;

  @override
  Widget build(BuildContext context) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    // Slot 0 is het oudste half uur, slot 47 het huidige.
    final startMs = nowMs - slots * slotMs;
    final live = events.where((e) => !hidden.contains(e.id)).toList();

    final feed = List<double>.filled(slots, 0);
    final sleep = List<double>.filled(slots, 0);
    final diaper = List<double>.filled(slots, 0);
    final changes = <int>[];

    int slotOf(int ms) => ((ms - startMs) ~/ slotMs).clamp(0, slots - 1);

    for (final e in live) {
      final s = e.startMs.toInt();
      final end = e.endMs?.toInt();
      switch (e.kind) {
        case 'sleep':
          final to = end ?? nowMs;
          if (to < startMs) continue;
          for (var i = slotOf(s); i <= slotOf(to); i++) {
            sleep[i] = 1;
          }
        case 'feed':
          if ((end ?? s) < startMs) continue;
          for (var i = slotOf(s); i <= slotOf(end ?? s); i++) {
            feed[i] = 1;
          }
        default:
          changes.add(s);
      }
    }

    // Luier: elke verschoning zet de teller op nul, daarna loopt hij op.
    changes.sort();
    for (var i = 0; i < slots; i++) {
      final slotEnd = startMs + (i + 1) * slotMs;
      final last = changes.lastWhere((c) => c < slotEnd, orElse: () => -1);
      if (last < 0) continue;
      if (last >= slotEnd - slotMs) {
        diaper[i] = -1; // verschoond in dit half uur
      } else {
        final hours = (slotEnd - last) / 3600000;
        final t = ((hours - diaperCalmHours) / (diaperDueHours - diaperCalmHours)).clamp(0.0, 1.0);
        // Gedempt: hoogstens half zo fel als een echte verschoning.
        diaper[i] = 0.001 + 0.5 * t * t * (3 - 2 * t);
      }
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Afgelopen 24 uur',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            _Row(label: 'Voeding', values: feed, color: BabyColors.feed),
            const SizedBox(height: 8),
            _Row(label: 'Slaap', values: sleep, color: BabyColors.sleep),
            const SizedBox(height: 8),
            _Row(label: 'Luier', values: diaper, color: BabyColors.diaper),
            const SizedBox(height: 6),
            _Axis(nowMs: nowMs),
          ],
        ),
      ),
    );
  }
}

const _labelWidth = 64.0;

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.values, required this.color});

  final String label;
  final List<double> values;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      SizedBox(
        width: _labelWidth,
        child: Text(label, style: const TextStyle(fontSize: 12, color: BabyColors.muted)),
      ),
      Expanded(
        child: SizedBox(
          height: 12,
          child: CustomPaint(painter: _DotsPainter(values, color)),
        ),
      ),
    ]);
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.values, this.color);

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / values.length;
    final r = (step * 0.36).clamp(1.5, size.height / 2);
    final off = Paint()..color = Colors.white.withValues(alpha: 0.07);
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final c = Offset(step * (i + 0.5), size.height / 2);
      if (v == 0) {
        canvas.drawCircle(c, r, off);
      } else if (v < 0) {
        // Moment van verschonen: grotere, volle stip met een lichte gloed.
        final big = r * 1.9;
        canvas.drawCircle(c, big + 1.5, Paint()..color = color.withValues(alpha: 0.35));
        canvas.drawCircle(c, big, Paint()..color = color);
      } else if (v < 1) {
        // Urgentie (luier): alleen de rand en een zachte vulling.
        canvas.drawCircle(c, r, off);
        canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: v * 0.6));
      } else {
        canvas.drawCircle(c, r, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.values != values || old.color != color;
}

class _Axis extends StatelessWidget {
  const _Axis({required this.nowMs});
  final int nowMs;

  @override
  Widget build(BuildContext context) {
    String hh(int msAgo) {
      final d = DateTime.fromMillisecondsSinceEpoch(nowMs - msAgo);
      return '${d.hour.toString().padLeft(2, '0')}:00';
    }

    const style = TextStyle(fontSize: 10, color: BabyColors.muted);
    return Row(children: [
      const SizedBox(width: _labelWidth),
      Expanded(
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(hh(24 * 3600000), style: style),
          Text(hh(18 * 3600000), style: style),
          Text(hh(12 * 3600000), style: style),
          Text(hh(6 * 3600000), style: style),
          const Text('nu', style: style),
        ]),
      ),
    ]);
  }
}
