import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'auto_crop.dart';
import 'camera_overview.dart';
import 'cameras.dart';
import 'reolink.dart';
import 'crop.dart';
import 'live_video.dart';

/// Groot live beeld met geluid. Standaard het hele camerabeeld; met
/// "Ingezoomd" alleen het bedje, zoals op het horloge.
class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    required this.state,
    required this.camera,
    this.initialFrame,
    this.initialAspect,
  });

  final BabyState state;
  final CameraSpec camera;

  /// Het laatste losse beeld van het kleine camerabeeld, om meteen te tonen.
  final Uint8List? initialFrame;
  final double? initialAspect;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  late CameraSpec _spec = widget.camera;
  late final CameraSource _camera = widget.state.sourceOf(widget.camera)!;
  late Uint8List? _frame = widget.initialFrame;
  String? _error;
  bool _zoomed = false;
  // Liep het live beeld al (op het hoofdscherm), dan neemt dit scherm die
  // stream over en is er niets te laden.
  late bool _live = livePlaying(_camera);
  late double _aspect = widget.initialAspect ?? 16 / 9;

  @override
  void initState() {
    super.initState();
    if (!_live) _still();
  }

  /// Eén los beeld om te tonen tot het live beeld loopt.
  Future<void> _still() async {
    try {
      final f = await _camera.snapshot();
      final a = await imageAspect(f);
      if (mounted) setState(() => (_frame = f, _error = null, _aspect = a));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyCameraError(e));
    }
  }

  CropRect _crop(double aspect) => _zoomed ? _spec.crop.squareIn(aspect) : CropRect.full;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_spec.name),
        actions: [
          IconButton(
            tooltip: "Alle camera's",
            icon: const Icon(Icons.grid_view),
            onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => CameraOverview(state: widget.state))),
          ),
          IconButton(
            tooltip: 'Uitsnede aanpassen',
            icon: const Icon(Icons.crop),
            onPressed: () async {
              final result = await Navigator.of(context).push<CropRect>(
                MaterialPageRoute(
                    builder: (_) => CropEditor(camera: _camera, initial: _spec.crop)),
              );
              if (result != null) {
                setState(() => _spec = _spec.copyWith(crop: result));
                await widget.state.saveCamera(_spec);
              }
            },
          ),
        ],
      ),
      body: ListView(
        children: [
          AspectRatio(
            aspectRatio: _zoomed ? 1 : _aspect,
            child: Stack(fit: StackFit.expand, children: [
              LiveVideo(
                camera: _camera,
                crop: _crop,
                onAspect: (a) => setState(() => _aspect = a),
                onPlaying: (live) {
                  setState(() => _live = live);
                  // Viel de overgenomen stream weg voor er een los beeld was?
                  if (!live && _frame == null) _still();
                },
                placeholder: _frame != null
                    ? CroppedImage(image: MemoryImage(_frame!), crop: _crop(_aspect))
                    : Center(
                        child: Text(_error ?? 'Camera laden...',
                            style: const TextStyle(color: BabyColors.muted))),
              ),
              if (!_live && _frame != null)
                const Positioned(
                  left: 12,
                  top: 12,
                  child: Text('Live beeld laden...', style: TextStyle(color: Colors.white70)),
                ),
              const Positioned(right: 12, bottom: 12, child: MuteButton()),
            ]),
          ),
          SwitchListTile(
            title: const Text('Ingezoomd op het bedje'),
            subtitle: const Text('Zoals op je horloge'),
            value: _zoomed,
            onChanged: (v) => setState(() => _zoomed = v),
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

  final CameraSource camera;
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
      if (mounted) setState(() => _hint = friendlyCameraError(e));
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
