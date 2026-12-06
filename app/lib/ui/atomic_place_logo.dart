import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Het Atomic Place-merk (brand/src/place-mark.svg in atomic-server): een
/// donkere tegel met een vervagend baanspoor rond een blauwe bol.
/// Getekend in plaats van een SVG-asset, zodat er geen extra pakket nodig is.
class AtomicPlaceLogo extends StatelessWidget {
  const AtomicPlaceLogo({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _PlaceMarkPainter());
}

class _PlaceMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Werk in het 100x100-raster van de SVG.
    final s = size.width / 100;
    canvas.scale(s, s);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(1, 1, 98, 98), const Radius.circular(22)),
      Paint()..color = const Color(0xFF111111),
    );
    canvas.translate(50, 50);
    canvas.scale(1.05);
    canvas.translate(-50, -50);

    // Het spoor: een boog van rechts, rondom, tot bovenaan; steeds feller
    // naar de kop toe, net als de lagen in de SVG.
    const c = Offset(50, 50);
    const r = 24.0;
    final rect = Rect.fromCircle(center: c, radius: r);
    final trail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.butt
      ..shader = SweepGradient(
        center: Alignment.center,
        startAngle: 0,
        endAngle: 1.5 * math.pi,
        colors: [
          Colors.white.withValues(alpha: 0.03),
          Colors.white.withValues(alpha: 0.06),
          Colors.white.withValues(alpha: 0.12),
          Colors.white.withValues(alpha: 0.35),
          Colors.white,
        ],
        stops: const [0, 0.45, 0.75, 0.92, 1],
      ).createShader(rect);
    canvas.drawArc(rect, 0, 1.5 * math.pi, false, trail);
    canvas.drawCircle(const Offset(50, 26), 7, Paint()..color = Colors.white);

    // De bol in het midden, cyaan naar blauw.
    canvas.drawCircle(
      c,
      12,
      Paint()
        ..shader = const LinearGradient(colors: [Color(0xFF01ECFF), Color(0xFF2210FF)])
            .createShader(Rect.fromPoints(const Offset(62, 50), const Offset(38, 50))),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
