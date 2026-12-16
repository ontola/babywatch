import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'cameras.dart';
import 'crop.dart';
import 'crop_editor.dart';
import 'keep_watching.dart';
import 'live_video.dart';
import 'reolink.dart';

/// Camerabeeld over het hele scherm, met geluid aan. Begint ingezoomd op het
/// bedje, zo ver dat het scherm gevuld is. Knijpen zoomt, slepen schuift,
/// dubbeltikken wisselt tussen de baby en het hele camerabeeld. Tik om de
/// knoppen te tonen of te verbergen.
class CameraFullscreen extends StatefulWidget {
  const CameraFullscreen({super.key, required this.state, required this.camera, this.initialFrame, this.initialAspect});

  final BabyState state;
  final CameraSpec camera;

  /// Het laatste losse beeld van het kleine camerabeeld, om meteen te tonen.
  final Uint8List? initialFrame;
  final double? initialAspect;

  @override
  State<CameraFullscreen> createState() => _CameraFullscreenState();
}

class _CameraFullscreenState extends State<CameraFullscreen> {
  late CameraSpec _spec = widget.camera;
  late CameraSource _camera = widget.state.sourceOf(widget.camera)!;
  late Uint8List? _frame = widget.initialFrame;
  String? _error;
  // Liep het live beeld al (op het hoofdscherm), dan neemt dit scherm die
  // stream over en is er niets te laden.
  late bool _live = livePlaying(_camera);
  late double _aspect = widget.initialAspect ?? 16 / 9;

  /// Het hele camerabeeld (met zwarte randen) in plaats van ingezoomd.
  bool _whole = false;

  /// Zelf gezoomd of geschoven; null is de standaard: de baby, schermvullend.
  CropRect? _view;
  CropRect? _gestureStart;
  Offset _focalStart = Offset.zero;
  double _scaleBase = 1;

  bool _controls = true;
  Timer? _hide;
  late final bool _wasMuted = liveMuted.value;

  /// Zelf het geluid aan- of uitgezet in dit scherm? Dan blijft dat zo.
  bool _touched = false;
  void _onMute() => _touched = true;

  @override
  void initState() {
    super.initState();
    // Geluid aan, net als met de luidsprekerknop: luistert ook door op de
    // achtergrond. Ging het scherm open zonder geluid, dan bij terug weer uit.
    if (_wasMuted) unawaited(BackgroundAudio.start(_camera).then((_) => liveMuted.addListener(_onMute)));
    KeepAwake.attach();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _hideSoon();
    if (!_live) _still();
  }

  @override
  void dispose() {
    _hide?.cancel();
    KeepAwake.detach();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    liveMuted.removeListener(_onMute);
    // Terug naar het hoofdscherm zonder geluid, zoals het was, tenzij je hier
    // zelf het geluid hebt aan- of uitgezet.
    if (_wasMuted && !_touched && !liveMuted.value) unawaited(BackgroundAudio.stop());
    super.dispose();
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

  /// Camera's die dit toestel kan tonen, op naam.
  List<(CameraSpec, CameraSource)> get _others => [
    for (final c in [...widget.state.cameras]..sort((a, b) => a.name.compareTo(b.name)))
      if (widget.state.sourceOf(c) case final src?) (c, src),
  ];

  /// Andere camera kiezen, in hetzelfde volle scherm.
  Future<void> _pickCamera() async {
    _hide?.cancel();
    final picked = await showModalBottomSheet<(CameraSpec, CameraSource)>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final (c, src) in _others)
              ListTile(
                leading: Icon(src.key == _camera.key ? Icons.videocam : Icons.videocam_outlined),
                title: Text(c.name),
                selected: src.key == _camera.key,
                onTap: () => Navigator.of(context).pop((c, src)),
              ),
          ],
        ),
      ),
    );
    _hideSoon();
    if (picked == null || !mounted || picked.$2.key == _camera.key) return;
    final (spec, src) = picked;
    setState(() {
      _spec = spec;
      _camera = src;
      _frame = null;
      _error = null;
      _live = livePlaying(src);
      _view = null;
      _whole = false;
    });
    // Luister je mee, dan naar de nieuwe camera.
    if (BackgroundAudio.camera.value != null) unawaited(BackgroundAudio.start(src));
    if (!_live) unawaited(_still());
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _hideSoon();
  }

  Future<void> _editCrop() async {
    final result = await Navigator.of(context).push<CropRect>(
      MaterialPageRoute(
        builder: (_) => CropEditor(camera: _camera, initial: _spec.crop),
      ),
    );
    if (result != null) {
      setState(() {
        _spec = _spec.copyWith(crop: result);
        _view = null;
        _whole = false;
      });
      await widget.state.saveCamera(_spec);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) => LayoutBuilder(
          builder: (context, c) {
            final crying = widget.state.crying == true;
            final size = c.biggest;
            final viewAspect = size.width / size.height;
            CropRect fill(double aspect) => (_view ?? _spec.crop).fillIn(aspect, viewAspect);
            CropRect crop(double aspect) => _whole ? CropRect.full : fill(aspect);

            Widget video = LiveVideo(
              camera: _camera,
              crop: crop,
              onAspect: (a) => setState(() => _aspect = a),
              onPlaying: (live) {
                setState(() => _live = live);
                // Viel de overgenomen stream weg voor er een los beeld was?
                if (!live && _frame == null) _still();
              },
              placeholder: _frame != null
                  ? CroppedImage(image: MemoryImage(_frame!), crop: crop(_aspect))
                  : Center(
                      child: Text(_error ?? 'Camera laden...', style: const TextStyle(color: Colors.white70)),
                    ),
            );
            if (_whole) {
              video = Center(
                child: AspectRatio(aspectRatio: _aspect, child: video),
              );
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleControls,
                  onDoubleTap: () => setState(() {
                    _whole = !_whole;
                    _view = null;
                  }),
                  onScaleStart: (d) {
                    _gestureStart = _whole ? null : fill(_aspect);
                    _focalStart = d.localFocalPoint;
                    _scaleBase = 1;
                  },
                  onScaleUpdate: (d) {
                    var start = _gestureStart;
                    if (start == null) {
                      // Vanuit het hele beeld inzoomen: verder vanaf schermvullend.
                      if (d.scale < 1.1) return;
                      start = CropRect.full.fillIn(_aspect, viewAspect);
                      _gestureStart = start;
                      _scaleBase = d.scale;
                      _focalStart = d.localFocalPoint;
                      setState(() => _whole = false);
                    }
                    final scale = d.scale / _scaleBase;
                    final moved = d.localFocalPoint - _focalStart;
                    final w = start.width / scale;
                    final h = start.height / scale;
                    // Slepen schuift het beeld mee met je vinger.
                    final cx = start.x + start.width / 2 - moved.dx / size.width * start.width;
                    final cy = start.y + start.height / 2 - moved.dy / size.height * start.height;
                    setState(() => _view = CropRect(cx - w / 2, cy - h / 2, w, h).fillIn(_aspect, viewAspect));
                  },
                  child: video,
                ),
                IgnorePointer(
                  ignoring: !_controls,
                  child: AnimatedOpacity(
                    opacity: _controls ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                OverlayButton(
                                  tooltip: 'Terug',
                                  icon: Icons.arrow_back,
                                  onPressed: () => Navigator.of(context).maybePop(),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    crying ? '${_spec.name}: huilt' : (_live ? _spec.name : '${_spec.name}: laden...'),
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: crying ? Colors.redAccent : Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      shadows: const [Shadow(blurRadius: 4)],
                                    ),
                                  ),
                                ),
                                OverlayButton(
                                  tooltip: _whole ? 'Inzoomen op de baby' : 'Hele camerabeeld',
                                  icon: _whole ? Icons.center_focus_strong : Icons.zoom_out_map,
                                  onPressed: () => setState(() {
                                    _whole = !_whole;
                                    _view = null;
                                  }),
                                ),
                                const SizedBox(width: 8),
                                OverlayButton(tooltip: 'Uitsnede aanpassen', icon: Icons.crop, onPressed: _editCrop),
                                if (_others.length > 1) ...[
                                  const SizedBox(width: 8),
                                  OverlayButton(
                                    tooltip: 'Andere camera',
                                    icon: Icons.grid_view,
                                    onPressed: _pickCamera,
                                  ),
                                ],
                              ],
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                const KeepAwakeSwitch(),
                                const Spacer(),
                                MuteButton(camera: _camera),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
