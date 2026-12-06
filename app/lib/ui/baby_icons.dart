import 'package:material_ui/material_ui.dart';

/// Dezelfde lijn-iconen als op het horloge (wear/app/src/main/res/drawable),
/// zodat telefoon en horloge er hetzelfde uitzien. 24x24, lijn van 2.
enum BabyGlyph { bottle, diaper, moon, sun }

class BabyIcon extends StatelessWidget {
  const BabyIcon(this.glyph, {super.key, this.size = 24, this.color});

  final BabyGlyph glyph;
  final double size;
  final Color? color;

  static BabyGlyph forName(String name) => switch (name) {
        'bottle' || 'feed' => BabyGlyph.bottle,
        'moon' || 'sleep' => BabyGlyph.moon,
        'sun' => BabyGlyph.sun,
        _ => BabyGlyph.diaper,
      };

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    // Luier: Joep vindt het Material-verschoonicoon mooier; het horloge
    // gebruikt hetzelfde (ic_diaper.xml).
    if (glyph == BabyGlyph.diaper) {
      return Icon(Icons.baby_changing_station_outlined, size: size, color: c);
    }
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GlyphPainter(glyph, c)),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);

  final BabyGlyph glyph;
  final Color color;

  static Path _path(BabyGlyph g) {
    final p = Path();
    switch (g) {
      case BabyGlyph.bottle:
        // Babyfles: ronde speen met tipje, ring, fles met maatstreepjes.
        p
          ..moveTo(10, 6.5)
          ..lineTo(10, 5)
          ..arcToPoint(const Offset(14, 5), radius: const Radius.circular(2))
          ..lineTo(14, 6.5)
          ..moveTo(12, 3)
          ..lineTo(12, 1.8)
          ..moveTo(7.5, 7.5)
          ..lineTo(16.5, 7.5)
          ..moveTo(8.5, 10)
          ..lineTo(8.5, 20)
          ..arcToPoint(const Offset(10.5, 22), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(13.5, 22)
          ..arcToPoint(const Offset(15.5, 20), radius: const Radius.circular(2), clockwise: false)
          ..lineTo(15.5, 10)
          ..moveTo(8.5, 13.5)
          ..lineTo(11, 13.5)
          ..moveTo(8.5, 17)
          ..lineTo(11, 17);
      case BabyGlyph.diaper:
        p
          ..moveTo(3, 7)
          ..lineTo(21, 7)
          ..lineTo(21, 10)
          ..arcToPoint(const Offset(3, 10), radius: const Radius.circular(9))
          ..close()
          ..moveTo(8, 7)
          ..lineTo(8, 10)
          ..moveTo(16, 7)
          ..lineTo(16, 10);
      case BabyGlyph.moon:
        p
          ..moveTo(20, 14.5)
          ..arcToPoint(const Offset(9.5, 4), radius: const Radius.circular(8), largeArc: true)
          ..arcToPoint(const Offset(20, 14.5), radius: const Radius.circular(6.5), clockwise: false)
          ..close();
      case BabyGlyph.sun:
        p.addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 4));
        for (final (a, b) in const [
          (Offset(12, 2), Offset(12, 4)),
          (Offset(12, 20), Offset(12, 22)),
          (Offset(4.9, 4.9), Offset(6.3, 6.3)),
          (Offset(17.7, 17.7), Offset(19.1, 19.1)),
          (Offset(2, 12), Offset(4, 12)),
          (Offset(20, 12), Offset(22, 12)),
          (Offset(4.9, 19.1), Offset(6.3, 17.7)),
          (Offset(17.7, 6.3), Offset(19.1, 4.9)),
        ]) {
          p
            ..moveTo(a.dx, a.dy)
            ..lineTo(b.dx, b.dy);
        }
    }
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      _path(glyph),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}
