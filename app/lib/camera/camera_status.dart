import 'package:material_ui/material_ui.dart';

import '../ui/theme.dart';

/// Wat er over een camerabeeld te zeggen valt: live, nog aan het laden, of
/// oud. Overal in de app dezelfde regel, zodat een oud beeld nooit voor live
/// wordt aangezien.
class CameraStatus {
  const CameraStatus(this.label, this.color, {this.stale = false});

  /// [frameAt] is wanneer het losse beeld gemaakt is, als dat er is.
  factory CameraStatus.of({required bool live, DateTime? frameAt, String? error, DateTime? now}) {
    if (live) return const CameraStatus('Live', Colors.green);
    final age = frameAt == null ? null : (now ?? DateTime.now()).difference(frameAt);
    final stale = age != null && age >= freshFor;
    final suffix = stale ? ', beeld ${ageText(age)} oud' : '';
    return error != null
        ? CameraStatus('Geen verbinding$suffix', Colors.redAccent, stale: stale)
        : CameraStatus(stale ? 'Laden$suffix' : 'Live laden...', BabyColors.feed, stale: stale);
  }

  /// Losse beelden komen elke paar seconden; ouder dan dit klopt er iets niet.
  static const freshFor = Duration(seconds: 15);

  final String label;
  final Color color;

  /// Het getoonde beeld is oud: toon het grijs ([StaleFilter]).
  final bool stale;

  static String ageText(Duration d) => switch (d) {
    _ when d.inMinutes < 1 => '${d.inSeconds} s',
    _ when d.inHours < 1 => '${d.inMinutes} min',
    _ when d.inHours < 48 => '${d.inHours} uur',
    _ => '${d.inDays} dagen',
  };
}

/// Maakt een oud beeld grijs en wat donkerder.
class StaleFilter extends StatelessWidget {
  const StaleFilter({super.key, required this.stale, required this.child});

  final bool stale;
  final Widget child;

  static const _r = 0.2126 * 0.7, _g = 0.7152 * 0.7, _b = 0.0722 * 0.7;
  static const _gray = ColorFilter.matrix([
    _r, _g, _b, 0, 0, //
    _r, _g, _b, 0, 0,
    _r, _g, _b, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) => stale ? ColorFiltered(colorFilter: _gray, child: child) : child;
}

/// Plaatje met een gekleurde stip: groen is live, oranje laadt, rood lukt niet.
class CameraStatusChip extends StatelessWidget {
  const CameraStatusChip({super.key, required this.status, this.crying = false});

  final CameraStatus status;
  final bool crying;

  @override
  Widget build(BuildContext context) {
    final live = status.color == Colors.green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: crying ? Colors.redAccent : status.color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              !crying ? status.label : (live ? 'Huilt' : 'Huilt. ${status.label}'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
