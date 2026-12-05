import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import 'theme.dart';

/// Een knop die tegelijk status en actie is: icoon plus tijd sinds de laatste
/// keer. Tikken logt meteen. Zelfde gedrag als op de watchface.
class SmartButton extends StatelessWidget {
  const SmartButton({
    super.key,
    required this.face,
    required this.onPressed,
    this.busy = false,
  });

  final FaceDto face;
  final VoidCallback onPressed;
  final bool busy;

  static IconData iconFor(String icon) => switch (icon) {
        'bottle' => Icons.local_drink_outlined,
        'moon' => Icons.bedtime_outlined,
        'sun' => Icons.wb_sunny_outlined,
        _ => Icons.baby_changing_station_outlined,
      };

  static (Color, Color) colorsFor(Button b) => switch (b) {
        Button.feed => (BabyColors.feed, BabyColors.feedBg),
        Button.sleep => (BabyColors.sleep, BabyColors.sleepBg),
        Button.diaper => (BabyColors.diaper, BabyColors.diaperBg),
      };

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = colorsFor(face.button);
    return Semantics(
      button: true,
      label: face.description,
      excludeSemantics: true,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(26),
        child: InkWell(
          borderRadius: BorderRadius.circular(26),
          onTap: busy ? null : onPressed,
          child: SizedBox(
            height: 112,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(iconFor(face.icon), color: fg, size: 30),
                const SizedBox(height: 6),
                Text(
                  face.elapsed,
                  style: TextStyle(
                    color: fg,
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
