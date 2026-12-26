import 'package:babywatch/camera/auto_crop.dart';
import 'package:babywatch/camera/crop.dart';
import 'package:flutter_test/flutter_test.dart';

List<List<int>> grid(int w, int h, int Function(int x, int y) f) => [
  for (var y = 0; y < h; y++) [for (var x = 0; x < w; x++) f(x, y)],
];

void main() {
  group('CropRect', () {
    test('blijft binnen het beeld', () {
      final c = const CropRect(0.9, 0.9, 0.5, 0.5).clamp();
      expect(c.x + c.width, lessThanOrEqualTo(1.0));
      expect(c.y + c.height, lessThanOrEqualTo(1.0));
    });

    test('zoomen rond het midden', () {
      const c = CropRect(0.25, 0.25, 0.5, 0.5);
      final z = c.scale(0.5);
      expect(z.width, closeTo(0.25, 1e-9));
      expect(z.x + z.width / 2, closeTo(0.5, 1e-9));
      expect(z.zoom, closeTo(4, 1e-9));
    });

    test('nooit kleiner dan de minimale uitsnede', () {
      expect(CropRect.full.scale(0.01).width, CropRect.minSize);
    });

    test('verder uitzoomen dan schermvullend, tot het hele beeld', () {
      // 16:9-beeld op een staande telefoon: het hele beeld past in de breedte.
      final all = CropRect.everything.viewIn(16 / 9, 9 / 20);
      expect(all.width, closeTo(1, 1e-9));
      expect(all.x, closeTo(0, 1e-9));
      expect(all.height, greaterThan(1));
      expect(all.y + all.height / 2, closeTo(0.5, 1e-9));
      // Ingezoomd blijft het kader binnen het beeld, net als fillIn.
      const baby = CropRect(0.4, 0.3, 0.2, 0.355);
      final f = baby.fillIn(16 / 9, 9 / 20);
      final v = baby.fillIn(16 / 9, 9 / 20).viewIn(16 / 9, 9 / 20);
      expect(v.x, closeTo(f.x, 1e-9));
      expect(v.height, closeTo(f.height, 1e-9));
    });

    test('json heen en terug', () {
      const c = CropRect(0.1, 0.2, 0.3, 0.4);
      expect(CropRect.fromJson(c.toJson()), c);
    });
  });

  group('automatisch kader', () {
    test('vindt het bewegende gebied', () {
      // Achtergrond staat stil; in het vlak x 40..47, y 20..25 wisselt de helderheid.
      final frames = [
        for (var i = 0; i < 6; i++)
          grid(64, 36, (x, y) {
            final inBaby = x >= 40 && x < 48 && y >= 20 && y < 26;
            return inBaby ? (i.isEven ? 80 : 140) : 100;
          }),
      ];
      final c = suggestCropFromGrids(frames)!;
      final cx = c.x + c.width / 2;
      final cy = c.y + c.height / 2;
      expect(cx, closeTo(44 / 64, 0.02));
      expect(cy, closeTo(23 / 36, 0.02));
      expect(c.width, greaterThan(8 / 64));
      expect(c.width, lessThan(0.5));
    });

    test('geen voorstel als niets beweegt', () {
      final frames = [for (var i = 0; i < 4; i++) grid(64, 36, (_, _) => 100)];
      expect(suggestCropFromGrids(frames), isNull);
    });

    test('geen voorstel als het hele beeld verandert (licht aan)', () {
      final frames = [for (var i = 0; i < 4; i++) grid(64, 36, (_, _) => i * 60)];
      expect(suggestCropFromGrids(frames), isNull);
    });
  });

  group('vierkant voor het ronde horloge', () {
    const a = 16 / 9;
    test('een breed kader wordt vierkant in pixels', () {
      final c = const CropRect(0.3, 0.3, 0.4, 0.2).squareIn(a);
      expect(c.width * a, closeTo(c.height, 1e-9));
      expect(c.height, closeTo(0.4 * a, 1e-9));
      // Zelfde midden.
      expect(c.x + c.width / 2, closeTo(0.5, 1e-9));
    });
    test('het hele beeld wordt het grootste vierkant', () {
      final c = CropRect.full.squareIn(a);
      expect(c.height, 1.0);
      expect(c.width, closeTo(9 / 16, 1e-9));
      expect(c.x, closeTo((1 - 9 / 16) / 2, 1e-9));
    });
  });
}
