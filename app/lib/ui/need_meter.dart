import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import 'theme.dart';

/// Balk die laat zien hoe hard een voeding of slaapje nu waarschijnlijk nodig is.
class NeedMeter extends StatelessWidget {
  const NeedMeter({
    super.key,
    required this.label,
    required this.need,
    required this.color,
  });

  final String label;
  final NeedDto need;
  final Color color;

  static String levelText(NeedDto n) => switch (n.level) {
        Level.calm => 'Rustig',
        Level.soon => 'Binnenkort',
        Level.now => 'Nu',
        Level.asleep => 'Slaapt',
        Level.unknown => 'Nog niets gelogd',
      };

  static String dueText(NeedDto n, DateTime now) {
    final due = n.dueAtMs;
    if (due == null) return '';
    final diff = DateTime.fromMillisecondsSinceEpoch(due.toInt()).difference(now).inMinutes;
    if (diff > 0) return 'over ongeveer $diff min';
    if (diff == 0) return 'nu ongeveer';
    return '${-diff} min over tijd';
  }

  @override
  Widget build(BuildContext context) {
    final basis = need.fromHistory ? 'jullie eigen ritme' : 'richtwaarde voor zijn leeftijd';
    final due = dueText(need, DateTime.now());
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(levelText(need), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: (need.score / 1.0).clamp(0.0, 1.0),
                minHeight: 10,
                color: color,
                backgroundColor: color.withValues(alpha: 0.15),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              [if (due.isNotEmpty) due, 'elke ~${need.expectedMinutes} min, $basis'].join(' · '),
              style: const TextStyle(fontSize: 12, color: BabyColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}
