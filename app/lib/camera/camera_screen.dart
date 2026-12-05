import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../settings/settings.dart';
import '../state.dart';
import '../ui/theme.dart';
import 'auto_crop.dart';
import 'crop.dart';
import 'ha_camera.dart';

/// Camerabeeld, ingezoomd op de baby. Ververst elke seconde via Home Assistant.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, required this.state});

  final BabyState state;
  Settings get settings => state.settings;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  late final HaCamera _camera = HaCamera(
    baseUrl: widget.settings.haUrl!,
    token: widget.settings.haToken!,
    entity: widget.settings.cameraEntity!,
  );
  Uint8List? _frame;
  String? _error;
  bool _full = false;
  double _aspect = 16 / 9;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  Future<void> _tick() async {
    try {
      final f = await _camera.snapshot();
      final a = _frame == null ? await imageAspect(f) : _aspect;
      if (mounted) setState(() => (_frame = f, _error = null, _aspect = a));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final crop = _full ? CropRect.full : widget.settings.crop.squareIn(_aspect);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Camera'),
        actions: [
          IconButton(
            tooltip: 'Uitsnede aanpassen',
            icon: const Icon(Icons.crop),
            onPressed: () async {
              final result = await Navigator.of(context).push<CropRect>(
                MaterialPageRoute(
                    builder: (_) => CropEditor(
                        camera: _camera, initial: widget.settings.crop)),
              );
              if (result != null) {
                widget.settings.crop = result;
                await widget.settings.save();
                await widget.state.sendToWatch();
                setState(() {});
              }
            },
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Zo ziet het horloge het: vierkant, rond afgesneden.
          AspectRatio(
            aspectRatio: _full ? _aspect : 1,
            child: _frame == null
                ? Center(
                    child: Text(_error ?? 'Camera laden...',
                        style: const TextStyle(color: BabyColors.muted)))
                : _full
                    ? CroppedImage(image: MemoryImage(_frame!), crop: crop)
                    : Padding(
                        padding: const EdgeInsets.all(16),
                        child: ClipOval(child: CroppedImage(image: MemoryImage(_frame!), crop: crop)),
                      ),
          ),
          SwitchListTile(
            title: const Text('Volledig beeld'),
            value: _full,
            onChanged: (v) => setState(() => _full = v),
          ),
          if (_error != null && _frame != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Laatste beeld is oud: $_error',
                  style: const TextStyle(color: BabyColors.muted)),
            ),
        ],
      ),
    );
  }
}

/// Kader op het bedje zetten: de app stelt er een voor op basis van beweging,
/// jij sleept en knijpt om bij te schuiven.
class CropEditor extends StatefulWidget {
  const CropEditor({super.key, required this.camera, required this.initial});

  final HaCamera camera;
  final CropRect initial;

  @override
  State<CropEditor> createState() => _CropEditorState();
}

class _CropEditorState extends State<CropEditor> {
  late CropRect _crop = widget.initial;
  Uint8List? _frame;
  double _aspect = 16 / 9;
  String _hint = 'Sleep het kader en knijp om te zoomen. De cirkel is wat je horloge toont.';
  bool _searching = false;
  CropRect? _gestureStart;
  Offset _focalStart = Offset.zero;

  @override
  void initState() {
    super.initState();
    widget.camera.snapshot().then((f) async {
      final a = await imageAspect(f);
      if (mounted) {
        setState(() {
          _frame = f;
          _aspect = a;
          _crop = _crop.squareIn(a);
        });
      }
    }).catchError((Object e) {
      if (mounted) setState(() => _hint = '$e');
    });
    if (widget.initial == CropRect.full) _suggest();
  }

  Future<void> _suggest() async {
    setState(() {
      _searching = true;
      _hint = 'Baby zoeken: even stilhouden...';
    });
    final frames = <Uint8List>[];
    for (var i = 0; i < 6; i++) {
      try {
        frames.add(await widget.camera.snapshot());
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    final s = suggestCropFromFrames(frames);
    if (!mounted) return;
    setState(() {
      _searching = false;
      if (frames.isNotEmpty) _frame = frames.last;
      if (s != null) {
        _crop = s.squareIn(_aspect);
        _hint = 'Baby gevonden. Klopt dit kader?';
      } else {
        _hint = 'Geen duidelijke beweging gevonden. Zet het kader zelf.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Uitsnede aanpassen')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: _aspect,
              child: LayoutBuilder(builder: (context, c) {
                return GestureDetector(
                  onScaleStart: (d) {
                    _gestureStart = _crop;
                    _focalStart = d.localFocalPoint;
                  },
                  onScaleUpdate: (d) {
                    // Knijpen schaalt het kader, slepen verschuift het; beide
                    // gerekend vanaf het begin van het gebaar.
                    final start = _gestureStart ?? _crop;
                    final moved = d.localFocalPoint - _focalStart;
                    setState(() => _crop = start
                        .scale(1 / d.scale)
                        .translate(moved.dx / c.maxWidth, moved.dy / c.maxHeight)
                        .squareIn(_aspect));
                  },
                  child: Stack(fit: StackFit.expand, children: [
                    if (_frame != null)
                      Image.memory(_frame!, fit: BoxFit.fill, gaplessPlayback: true)
                    else
                      Container(color: BabyColors.card),
                    CustomPaint(painter: _CropPainter(_crop)),
                  ]),
                );
              }),
            ),
            const SizedBox(height: 16),
            Text(_hint, style: const TextStyle(fontSize: 15)),
            const SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              IconButton.outlined(
                tooltip: 'Uitzoomen',
                onPressed: () => setState(() => _crop = _crop.scale(1.2).squareIn(_aspect)),
                icon: const Icon(Icons.remove),
              ),
              Text('${_crop.zoom.toStringAsFixed(1).replaceAll('.', ',')}x',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
              IconButton.outlined(
                tooltip: 'Inzoomen',
                onPressed: () => setState(() => _crop = _crop.scale(1 / 1.2).squareIn(_aspect)),
                icon: const Icon(Icons.add),
              ),
            ]),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _searching ? null : _suggest,
              icon: const Icon(Icons.center_focus_strong),
              label: const Text('Zoek de baby opnieuw'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_crop.squareIn(_aspect)),
              child: const Padding(
                padding: EdgeInsets.all(14),
                child: Text('Opslaan'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.crop);
  final CropRect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(crop.x * size.width, crop.y * size.height,
        crop.width * size.width, crop.height * size.height);
    final shade = Path()
      ..addRect(Offset.zero & size)
      ..addRect(r)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(shade, Paint()..color = const Color(0x99000000));
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, const Radius.circular(6)),
      Paint()
        ..color = BabyColors.feed
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    // Het ronde horloge toont de cirkel binnen het vierkant.
    canvas.drawOval(
      r.deflate(1),
      Paint()
        ..color = Colors.white70
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.crop != crop;
}
