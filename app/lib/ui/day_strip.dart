import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import 'baby_icons.dart';
import 'need_meter.dart';
import 'theme.dart';

/// Eén kaart per onderwerp (voeding, slaap, luier) met de afgelopen 12 uur
/// als rij stipjes, één per kwartier. Na het laatste moment kleuren de
/// stipjes zacht op naarmate het weer tijd wordt; het moment zelf is een
/// grote, volle stip.
class TrackCard extends StatelessWidget {
  const TrackCard({
    super.key,
    required this.kind,
    required this.label,
    required this.color,
    required this.status,
    required this.face,
    required this.onPressed,
    required this.busy,
    required this.events,
    required this.hidden,
    required this.calmMinutes,
    required this.dueMinutes,
    required this.score,
    this.cry,
  });

  final String kind;
  final String label;
  final Color color;
  final String status;
  final FaceDto? face;
  final VoidCallback? onPressed;
  final bool busy;
  final List<EventDto> events;
  final Set<String> hidden;

  /// Zo lang na het laatste moment blijft de rij rustig...
  final int calmMinutes;

  /// ...en hier staat de urgentie op z'n hoogst.
  final int dueMinutes;

  /// Behoefte 0..1 (en hoger), voor de ring rond de knop, zoals op het horloge.
  final double score;

  /// Huilen uit de babycamera, als tweede rij stipjes vlak onder deze rij,
  /// op dezelfde tijdas.
  final CryRow? cry;

  static const slots = 48;
  static const slotMs = 15 * 60 * 1000;

  /// Waarde per slot: 0 niets, 1 bezig (slaap), -1 moment (voeding, luier,
/// begin van een slaapje),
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
        // Het begin als grote stip, net als bij eten en luier: zo zie je
        // waar het slaapje begon. Het eind valt al op (blauw naar donker).
        if (s >= startMs) v[slotOf(s)] = -1;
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
    // Geen kaart eromheen: titel en stipjes lijnen uit met 'Vandaag' en de
    // lijst eronder, de knop staat rechts onder de duim.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(label, style: Theme.of(context).textTheme.titleMedium),
                    const Spacer(),
                    Text(
                      status,
                      style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DotStrip(
                  values: _values(nowMs),
                  color: color,
                  fromMs: nowMs - slots * slotMs,
                  toMs: nowMs,
                  under: cry == null ? null : (cry!.values, CryRow.color),
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          // Rechts, onder de duim: dezelfde ronde knop als op het horloge.
          RoundBabyButton(
            glyph: BabyIcon.forName(face?.icon ?? kind),
            color: color,
            text: watchElapsed(face?.elapsed),
            score: score,
            label: face?.description ?? label,
            onTap: busy ? null : onPressed,
          ),
        ],
      ),
    );
  }
}

/// Rij stipjes over een tijdvak met kleine uurgetallen eronder. Waarde per
/// stip: 0 niets, 0..1 zacht gekleurd, 1 vol, negatief een grote stip.
class DotStrip extends StatelessWidget {
  const DotStrip({
    super.key,
    required this.values,
    required this.color,
    required this.fromMs,
    required this.toMs,
    this.under,
  });

  final List<double> values;
  final Color color;
  final int fromMs;
  final int toMs;

  /// Optioneel een tweede rij stipjes direct eronder, met dezelfde uren.
  final (List<double>, Color)? under;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 14, child: CustomPaint(size: Size.infinite, painter: _DotsPainter(values, color))),
        if (under case (final v, final c)) ...[
          const SizedBox(height: 4),
          SizedBox(height: 10, child: CustomPaint(size: Size.infinite, painter: _DotsPainter(v, c))),
        ],
        const SizedBox(height: 3),
        SizedBox(height: 12, child: CustomPaint(size: Size.infinite, painter: _HoursPainter(fromMs, toMs))),
      ],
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

/// Kleine uurgetallen onder de stipjes (elke 3 uur), zodat je ziet hoe laat
/// een stip was.
class _HoursPainter extends CustomPainter {
  _HoursPainter(this.fromMs, this.toMs);

  final int fromMs;
  final int toMs;

  @override
  void paint(Canvas canvas, Size size) {
    final span = toMs - fromMs;
    final from = DateTime.fromMillisecondsSinceEpoch(fromMs);
    var t = DateTime(from.year, from.month, from.day, from.hour + 1);
    while (t.millisecondsSinceEpoch < toMs) {
      if (t.hour % 3 == 0) {
        final x = (t.millisecondsSinceEpoch - fromMs) / span * size.width;
        final tp = TextPainter(
          text: TextSpan(
            text: '${t.hour}',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 10, height: 1),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final left = (x - tp.width / 2).clamp(0.0, size.width - tp.width);
        tp.paint(canvas, Offset(left, (size.height - tp.height) / 2));
      }
      t = DateTime(t.year, t.month, t.day, t.hour + 1);
    }
  }

  @override
  bool shouldRepaint(_HoursPainter old) => old.fromMs ~/ 60000 != fromMs ~/ 60000;
}

/// De drie kaarten onder elkaar, gevuld uit het dashboard.
class TrackCards extends StatelessWidget {
  const TrackCards({
    super.key,
    required this.d,
    required this.hidden,
    required this.busy,
    required this.onPress,
    this.cry,
  });

  /// Huilen, onder de slaaprij.
  final CryRow? cry;

  final Dashboard d;
  final Set<String> hidden;
  final bool busy;
  final void Function(Button) onPress;

  /// Na 5 uur is een schone luier echt aan de beurt: ring vol, zoals op het horloge.
  static const diaperCalm = 120;
  static const diaperDue = 300;

  @override
  Widget build(BuildContext context) {
    int calm(NeedDto n) => (n.expectedMinutes.toInt() * 0.6).round();
    int due(NeedDto n) => n.expectedMinutes.toInt() + 1;
    FaceDto? face(Button b) {
      for (final f in d.faces) {
        if (f.button == b) return f;
      }
      return null;
    }

    final diaperAgo = d.diaperAgoMinutes?.toInt();
    final diaperStatus = diaperAgo == null
        ? ''
        : diaperAgo >= diaperDue
        ? 'Nu'
        : diaperAgo >= diaperCalm
        ? 'Binnenkort'
        : '';
    String need(NeedDto n) => n.level == Level.unknown ? '' : NeedMeter.levelText(n);

    Widget card(String kind, String label, Color color, String status, Button b, int calmM, int dueM, double score) =>
        TrackCard(
          kind: kind,
          label: label,
          color: color,
          status: status,
          face: face(b),
          busy: busy,
          onPressed: () => onPress(b),
          events: d.events,
          hidden: hidden,
          calmMinutes: calmM,
          dueMinutes: dueM,
          score: score,
          cry: kind == 'sleep' ? cry : null,
        );

    return Column(
      children: [
        card('feed', 'Eten', BabyColors.feed, need(d.feed), Button.feed, calm(d.feed), due(d.feed), d.feed.score),
        card(
          'diaper',
          'Luier',
          BabyColors.diaper,
          diaperStatus,
          Button.diaper,
          diaperCalm,
          diaperDue,
          (diaperAgo ?? 0) / diaperDue,
        ),
        card(
          'sleep',
          'Slapen',
          BabyColors.sleep,
          need(d.sleep),
          Button.sleep,
          calm(d.sleep),
          due(d.sleep),
          d.sleep.score,
        ),
      ],
    );
  }
}

/// "2:10" wordt "2h 10m", "0:04" wordt "4m": zoals het horloge het toont.
String watchElapsed(String? elapsed) {
  final m = RegExp(r'^(\d+):(\d\d)$').firstMatch(elapsed ?? '');
  if (m == null) return elapsed ?? '--';
  final h = int.parse(m[1]!);
  final min = int.parse(m[2]!);
  return h == 0 ? '${min}m' : '${h}h ${min}m';
}

/// De ronde slimme knop van de watchface: donkere kleurvulling, een ring die
/// met de behoefte volloopt, icoon boven en tijd onder. Is de ring rond, dan
/// kleurt de hele knop.
class RoundBabyButton extends StatelessWidget {
  const RoundBabyButton({
    super.key,
    required this.glyph,
    required this.color,
    required this.text,
    required this.score,
    required this.label,
    required this.onTap,
    this.size = 92,
  });

  final BabyGlyph glyph;
  final Color color;
  final String text;
  final double score;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    // Ring rond: nu echt tijd, dan mag de knop opvallen.
    final now = score >= 1.0;
    final fg = now ? const Color(0xFF111111) : color;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: CustomPaint(
              painter: _RingPainter(color: color, score: score, full: now),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  BabyIcon(glyph, color: fg, size: size * 0.26),
                  SizedBox(height: size * 0.04),
                  // Uren dik, minuten dun, zoals op het horloge: "2h 30m".
                  Text.rich(
                    TextSpan(children: _timeSpans(text)),
                    maxLines: 1,
                    style: TextStyle(
                      color: fg,
                      fontSize: size * 0.18,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "2h 30m" wordt "2h" dik en "30m" dun; een losse "45m" blijft dik.
List<InlineSpan> _timeSpans(String text) {
  final i = text.indexOf(' ');
  if (i < 0) return [TextSpan(text: text)];
  return [
    TextSpan(text: text.substring(0, i + 1)),
    TextSpan(
      text: text.substring(i + 1),
      style: const TextStyle(fontWeight: FontWeight.w400),
    ),
  ];
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.score, required this.full});

  final Color color;
  final double score;
  final bool full;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()..color = full ? color : Color.alphaBlend(color.withValues(alpha: 0.2), Colors.black),
    );
    final stroke = size.width * 0.06;
    // Ring precies tegen de buitenrand, zonder randje van de vulling erbuiten.
    final rect = Rect.fromCircle(center: c, radius: r - stroke / 2);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    // Vol: de gekleurde knop zegt genoeg, geen ring. Anders een zachte ring
    // in de eigen kleur die met de behoefte volloopt.
    if (full) return;
    canvas.drawArc(rect, 0, 6.2832, false, ring..color = color.withValues(alpha: 0.25));
    final sweep = score.clamp(0.0, 1.0) * 6.2832;
    if (sweep > 0) canvas.drawArc(rect, -1.5708, sweep, false, ring..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.score != score || old.full != full;
}

/// Huilen per kwartier (0..1 per stip).
class CryRow {
  const CryRow(this.values);

  final List<double> values;

  static const color = Color(0xFFFF7A7A);
}
