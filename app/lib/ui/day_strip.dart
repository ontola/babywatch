import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import 'baby_icons.dart';
import 'need_meter.dart';
import 'theme.dart';

/// Eén kaart per onderwerp (voeding, slaap, luier) met de afgelopen 24 uur
/// als rij stipjes, één per half uur. Na het laatste moment kleuren de
/// stipjes zacht op naarmate het weer tijd wordt; het moment zelf is een
/// grote, volle stip.
class TrackCard extends StatelessWidget {
  const TrackCard({
    super.key,
    required this.kind,
    required this.label,
    required this.color,
    required this.status,
    required this.detail,
    required this.events,
    required this.hidden,
    required this.calmMinutes,
    required this.dueMinutes,
  });

  final String kind;
  final String label;
  final Color color;
  final String status;
  final String detail;
  final List<EventDto> events;
  final Set<String> hidden;

  /// Zo lang na het laatste moment blijft de rij rustig...
  final int calmMinutes;

  /// ...en hier staat de urgentie op z'n hoogst.
  final int dueMinutes;

  static const slots = 48;
  static const slotMs = 30 * 60 * 1000;

  /// Waarde per slot: 0 niets, 1 bezig (slaap), -1 moment (voeding, luier),
  /// daartussen de urgentie.
  List<double> _values(int nowMs) {
    final startMs = nowMs - slots * slotMs;
    int slotOf(int ms) => ((ms - startMs) ~/ slotMs).clamp(0, slots - 1);
    final v = List<double>.filled(slots, 0);
    final mine = events.where((e) => e.kind == kind && !hidden.contains(e.id)).toList();

    // Ijkpunt voor de urgentie: eind van een slaapje, anders het moment zelf.
    final marks = <int>[];
    var asleep = false;
    for (final e in mine) {
      final s = e.startMs.toInt();
      final end = e.endMs?.toInt();
      if (kind == 'sleep') {
        if (end == null) asleep = true;
        final to = end ?? nowMs;
        marks.add(to);
        if (to < startMs) continue;
        for (var i = slotOf(s); i <= slotOf(to); i++) {
          v[i] = 1;
        }
      } else {
        marks.add(s);
        if (s >= startMs) v[slotOf(s)] = -1;
      }
    }
    if (asleep) return v;

    marks.sort();
    for (var i = 0; i < slots; i++) {
      if (v[i] != 0) continue;
      final slotEnd = startMs + (i + 1) * slotMs;
      final last = marks.lastWhere((m) => m < slotEnd, orElse: () => -1);
      if (last < 0) continue;
      final mins = (slotEnd - last) / 60000;
      final t = ((mins - calmMinutes) / (dueMinutes - calmMinutes)).clamp(0.0, 1.0);
      if (t > 0) v[i] = 0.5 * t * t * (3 - 2 * t);
    }
    return v;
  }

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            BabyIcon(BabyIcon.forName(kind), size: 18, color: color),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(status, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            height: 14,
            child: CustomPaint(size: Size.infinite, painter: _DotsPainter(_values(nowMs), color)),
          ),
          const SizedBox(height: 4),
          const Row(children: [
            Text('24u geleden', style: TextStyle(fontSize: 10, color: BabyColors.muted)),
            Spacer(),
            Text('nu', style: TextStyle(fontSize: 10, color: BabyColors.muted)),
          ]),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(detail, style: const TextStyle(fontSize: 12, color: BabyColors.muted)),
          ],
        ]),
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.values, this.color);

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / values.length;
    final r = (step * 0.34).clamp(1.5, size.height / 2);
    final off = Paint()..color = Colors.white.withValues(alpha: 0.07);
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final c = Offset(step * (i + 0.5), size.height / 2);
      if (v < 0) {
        final big = r * 1.9;
        canvas.drawCircle(c, big + 1.5, Paint()..color = color.withValues(alpha: 0.35));
        canvas.drawCircle(c, big, Paint()..color = color);
      } else if (v >= 1) {
        canvas.drawCircle(c, r, Paint()..color = color);
      } else {
        canvas.drawCircle(c, r, off);
        if (v > 0) canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: v));
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => true;
}

String _hm(int minutes) => '${minutes ~/ 60}u${(minutes % 60).toString().padLeft(2, '0')}';

/// De drie kaarten onder elkaar, gevuld uit het dashboard.
class TrackCards extends StatelessWidget {
  const TrackCards({super.key, required this.d, required this.hidden});

  final Dashboard d;
  final Set<String> hidden;

  static const diaperCalm = 90;
  static const diaperDue = 210;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    String needDetail(NeedDto n) =>
        [NeedMeter.dueText(n, now), 'elke ~${n.expectedMinutes} min'].where((s) => s.isNotEmpty).join(' · ');
    int calm(NeedDto n) => (n.expectedMinutes.toInt() * 0.6).round();
    int due(NeedDto n) => n.expectedMinutes.toInt() + 1;

    final diaperAgo = d.diaperAgoMinutes?.toInt();
    final diaperStatus = diaperAgo == null
        ? 'Nog niets gelogd'
        : diaperAgo >= diaperDue
            ? 'Nu'
            : diaperAgo >= diaperCalm
                ? 'Binnenkort'
                : 'Rustig';

    return Column(children: [
      TrackCard(
        kind: 'feed',
        label: 'Voeding',
        color: BabyColors.feed,
        status: NeedMeter.levelText(d.feed),
        detail: needDetail(d.feed),
        events: d.events,
        hidden: hidden,
        calmMinutes: calm(d.feed),
        dueMinutes: due(d.feed),
      ),
      const SizedBox(height: 12),
      TrackCard(
        kind: 'sleep',
        label: 'Slaap',
        color: BabyColors.sleep,
        status: NeedMeter.levelText(d.sleep),
        detail: [
          NeedMeter.dueText(d.sleep, now),
          '${_hm(d.sleptLast24HMinutes.toInt())} geslapen in 24 uur',
        ].where((s) => s.isNotEmpty).join(' · '),
        events: d.events,
        hidden: hidden,
        calmMinutes: calm(d.sleep),
        dueMinutes: due(d.sleep),
      ),
      const SizedBox(height: 12),
      TrackCard(
        kind: 'diaper',
        label: 'Luier',
        color: BabyColors.diaper,
        status: diaperStatus,
        detail: diaperAgo == null ? '' : '${_hm(diaperAgo)} geleden verschoond',
        events: d.events,
        hidden: hidden,
        calmMinutes: diaperCalm,
        dueMinutes: diaperDue,
      ),
    ]);
  }
}
