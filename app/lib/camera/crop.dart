import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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

  CropRect translate(double dx, double dy) => CropRect(x + dx, y + dy, width, height).clamp();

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

  /// Maakt het kader vierkant in pixels (voor het ronde horloge), rond
  /// hetzelfde midden. Neemt de langste zijde, zodat de baby erin blijft.
  /// `imageAspect` is breedte gedeeld door hoogte van het camerabeeld.
  CropRect squareIn(double imageAspect) {
    final cx = x + width / 2;
    final cy = y + height / 2;
    // Zijde gemeten in beeldhoogtes; past altijd binnen het beeld.
    final maxSide = math.min(imageAspect, 1.0);
    final double side = math.max(width * imageAspect, height).clamp(math.min(minSize, maxSide), maxSide).toDouble();
    final fw = side / imageAspect;
    final fh = side;
    return CropRect(
      (cx - fw / 2).clamp(0.0, 1.0 - fw).toDouble(),
      (cy - fh / 2).clamp(0.0, 1.0 - fh).toDouble(),
      fw,
      fh,
    );
  }

  /// Kader met de verhouding van het scherm ([viewAspect], breedte gedeeld
  /// door hoogte in pixels) rond hetzelfde midden, groot genoeg om deze
  /// uitsnede te bevatten. Zo vult het beeld het hele scherm en blijft de
  /// baby erin. Past dat niet in het camerabeeld, dan het grootste kader dat
  /// wel past (het scherm blijft gevuld, de randen vallen weg).
  CropRect fillIn(double imageAspect, double viewAspect) {
    final cx = x + width / 2;
    final cy = y + height / 2;
    // Hoogte gemeten in beeldhoogtes; de breedte is dan hoogte * viewAspect
    // beeldhoogtes, en mag niet breder zijn dan het beeld.
    final maxH = math.min(1.0, imageAspect / viewAspect);
    final double h = math.max(height, width * imageAspect / viewAspect).clamp(math.min(minSize, maxH), maxH).toDouble();
    final fw = h * viewAspect / imageAspect;
    return CropRect((cx - fw / 2).clamp(0.0, 1.0 - fw).toDouble(), (cy - h / 2).clamp(0.0, 1.0 - h).toDouble(), fw, h);
  }

  /// Als [fillIn], maar je mag verder uitzoomen dan schermvullend: tot het
  /// hele camerabeeld in beeld is, met zwarte randen. Waar het kader groter
  /// is dan het camerabeeld, staat het beeld in het midden; anders blijft het
  /// kader binnen het beeld. Het kader kan dus buiten 0..1 vallen.
  CropRect viewIn(double imageAspect, double viewAspect) {
    final cx = x + width / 2;
    final cy = y + height / 2;
    final fullH = containHeight(imageAspect, viewAspect);
    final double h = math
        .max(height, width * imageAspect / viewAspect)
        .clamp(math.min(minSize, fullH), fullH)
        .toDouble();
    final fw = h * viewAspect / imageAspect;
    double place(double c, double size) =>
        size >= 1 ? (1 - size) / 2 : (c - size / 2).clamp(0.0, 1.0 - size).toDouble();
    return CropRect(place(cx, fw), place(cy, h), fw, h);
  }

  /// Hoogte (in beeldhoogtes) van het kader waarin het hele camerabeeld
  /// precies past.
  static double containHeight(double imageAspect, double viewAspect) => math.max(1.0, imageAspect / viewAspect);

  /// Een kader dat bij [viewIn] altijd het hele camerabeeld wordt.
  static const everything = CropRect(-1000, -1000, 2001, 2001);

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'width': width, 'height': height};

  factory CropRect.fromJson(Map<String, dynamic> j) => CropRect(
    (j['x'] as num).toDouble(),
    (j['y'] as num).toDouble(),
    (j['width'] as num).toDouble(),
    (j['height'] as num).toDouble(),
  ).clamp();

  @override
  bool operator ==(Object other) =>
      other is CropRect && other.x == x && other.y == y && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);
}

/// Breedte gedeeld door hoogte van een camerabeeld (JPEG).
Future<double> imageAspect(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final a = frame.image.width / frame.image.height;
  frame.image.dispose();
  return a;
}

/// Toont alleen de uitsnede van een afbeelding, gevuld in het beschikbare vlak.
class CroppedImage extends StatelessWidget {
  const CroppedImage({super.key, required this.image, required this.crop});

  final ImageProvider image;
  final CropRect crop;

  @override
  Widget build(BuildContext context) => Cropped(
    crop: crop,
    child: Image(image: image, fit: BoxFit.fill, gaplessPlayback: true),
  );
}

/// Toont alleen de uitsnede van [child] (een camerabeeld of live video),
/// schermvullend in het vlak.
class Cropped extends StatelessWidget {
  const Cropped({super.key, required this.crop, required this.child});

  final CropRect crop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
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
              child: SizedBox(width: w, height: h, child: child),
            ),
          ),
        );
      },
    );
  }
}
