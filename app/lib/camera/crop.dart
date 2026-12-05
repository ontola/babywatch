import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Uitsnede van het camerabeeld als fracties (0..1), zodat hij voor elke
/// resolutie en elk scherm hetzelfde is. Hoort bij de camera, niet bij het
/// toestel: in Atomic staat hij op de Camera-resource (crop-x, crop-y, ...).
@immutable
class CropRect {
  const CropRect(this.x, this.y, this.width, this.height);

  final double x;
  final double y;
  final double width;
  final double height;

  static const full = CropRect(0, 0, 1, 1);

  /// Kleinste uitsnede: 15% van het beeld, anders wordt het te korrelig.
  static const minSize = 0.15;

  double get zoom => 1 / math.max(width, height);

  CropRect clamp() {
    final w = width.clamp(minSize, 1.0);
    final h = height.clamp(minSize, 1.0);
    return CropRect(x.clamp(0.0, 1.0 - w), y.clamp(0.0, 1.0 - h), w, h);
  }

  CropRect translate(double dx, double dy) =>
      CropRect(x + dx, y + dy, width, height).clamp();

  /// Schaalt rond het midden; `factor` > 1 zoomt uit (groter kader).
  CropRect scale(double factor) {
    final cx = x + width / 2;
    final cy = y + height / 2;
    final w = width * factor;
    final h = height * factor;
    return CropRect(cx - w / 2, cy - h / 2, w, h).clamp();
  }

  /// Maakt het kader even hoog als breed ten opzichte van een doelverhouding
  /// (bijvoorbeeld 1:1 voor de ronde watchface), rond hetzelfde midden.
  CropRect withAspect(double targetAspect, double imageAspect) {
    final cx = x + width / 2;
    final cy = y + height / 2;
    var w = width;
    var h = w * imageAspect / targetAspect;
    if (h > 1) {
      h = 1;
      w = h * targetAspect / imageAspect;
    }
    return CropRect(cx - w / 2, cy - h / 2, w, h).clamp();
  }

  Map<String, dynamic> toJson() =>
      {'x': x, 'y': y, 'width': width, 'height': height};

  factory CropRect.fromJson(Map<String, dynamic> j) => CropRect(
        (j['x'] as num).toDouble(),
        (j['y'] as num).toDouble(),
        (j['width'] as num).toDouble(),
        (j['height'] as num).toDouble(),
      ).clamp();

  @override
  bool operator ==(Object other) =>
      other is CropRect &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);
}

/// Toont alleen de uitsnede van een afbeelding, gevuld in het beschikbare vlak.
class CroppedImage extends StatelessWidget {
  const CroppedImage({super.key, required this.image, required this.crop});

  final ImageProvider image;
  final CropRect crop;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      // Het hele beeld wordt 1/width keer zo breed als het vlak getekend en
      // verschoven, zodat precies de uitsnede in beeld valt.
      final w = c.maxWidth / crop.width;
      final h = c.maxHeight / crop.height;
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: w,
          maxWidth: w,
          minHeight: h,
          maxHeight: h,
          child: Transform.translate(
            offset: Offset(-crop.x * w, -crop.y * h),
            child: Image(
              image: image,
              width: w,
              height: h,
              fit: BoxFit.fill,
              gaplessPlayback: true,
            ),
          ),
        ),
      );
    });
  }
}
