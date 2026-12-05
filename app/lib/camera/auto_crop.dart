import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'crop.dart';

/// Stelt een uitsnede voor op basis van beweging.
///
/// Het idee: een baby in bed beweegt steeds een beetje (ademen, armpjes),
/// de rest van de kamer staat stil. We nemen een paar snapshots, verkleinen ze
/// naar een raster van 64 bij 36, en kijken welke cellen steeds veranderen.
/// Het kader rond die cellen, met wat marge, is het voorstel. Alles gebeurt
/// op het toestel; er gaat geen beeld de deur uit.
///
/// Geeft `null` als er te weinig of juist overal beweging is (camera draait,
/// licht gaat aan), zodat de app terugvalt op handmatig kiezen.
CropRect? suggestCropFromFrames(
  List<Uint8List> jpegFrames, {
  int gridWidth = 64,
  int gridHeight = 36,
  int threshold = 18,
  double margin = 0.35,
}) {
  final frames = jpegFrames
      .map(img.decodeImage)
      .whereType<img.Image>()
      .map((f) => img.grayscale(img.copyResize(f,
          width: gridWidth,
          height: gridHeight,
          interpolation: img.Interpolation.average)))
      .toList();
  if (frames.length < 2) return null;
  return suggestCropFromGrids(
    [
      for (final f in frames)
        [
          for (var y = 0; y < gridHeight; y++)
            [for (var x = 0; x < gridWidth; x++) f.getPixel(x, y).r.toInt()]
        ]
    ],
    threshold: threshold,
    margin: margin,
  );
}

/// Kern van het algoritme, los van JPEG-decodering zodat het te testen is.
/// `grids[i][y][x]` is de helderheid (0..255) van frame i.
CropRect? suggestCropFromGrids(
  List<List<List<int>>> grids, {
  int threshold = 18,
  double margin = 0.35,
}) {
  final h = grids.first.length;
  final w = grids.first.first.length;
  final motion = List.generate(h, (_) => List.filled(w, 0));
  for (var i = 1; i < grids.length; i++) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if ((grids[i][y][x] - grids[i - 1][y][x]).abs() > threshold) {
          motion[y][x]++;
        }
      }
    }
  }

  // Alleen cellen die in minstens de helft van de overgangen bewogen tellen:
  // dat filtert ruis en een enkele schaduw weg.
  final needed = math.max(1, (grids.length - 1) ~/ 2);
  var minX = w, minY = h, maxX = -1, maxY = -1, count = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (motion[y][x] >= needed) {
        count++;
        minX = math.min(minX, x);
        minY = math.min(minY, y);
        maxX = math.max(maxX, x);
        maxY = math.max(maxY, y);
      }
    }
  }
  if (count == 0) return null;
  // Meer dan 40% van het beeld beweegt: dat is geen baby maar de kamer.
  if (count > w * h * 0.4) return null;

  var cw = (maxX - minX + 1) / w;
  var ch = (maxY - minY + 1) / h;
  final cx = (minX + (maxX - minX + 1) / 2) / w;
  final cy = (minY + (maxY - minY + 1) / 2) / h;
  cw = cw * (1 + 2 * margin);
  ch = ch * (1 + 2 * margin);
  return CropRect(cx - cw / 2, cy - ch / 2, cw, ch).clamp();
}
