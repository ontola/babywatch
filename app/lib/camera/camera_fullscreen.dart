import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'camera_status.dart';
import 'cameras.dart';
import 'crop.dart';
import 'crop_editor.dart';
import 'keep_watching.dart';
import 'live_video.dart';
import 'reolink.dart';

/// Camerabeeld over het hele scherm, met geluid aan. Begint ingezoomd op het
/// bedje, zo ver dat het scherm gevuld is. Knijpen zoomt, slepen schuift,
/// dubbeltikken wisselt tussen de baby en het hele camerabeeld. Uitzoomen
/// kan verder dan schermvullend, tot het hele beeld met zwarte randen. Tik om de
/// knoppen te tonen of te verbergen.
class CameraFullscreen extends StatefulWidget {
  const CameraFullscreen({super.key, required this.state, required this.camera, this.initialFrame, this.initialFrameAt, this.initialAspect});

  final BabyState state;
  final CameraSpec camera;

  /// Het laatste losse beeld van het kleine camerabeeld, om meteen te tonen.
  final Uint8List? initialFrame;
  final DateTime? initialFrameAt;
  final double? initialAspect;

  @override
  State<CameraFullscreen> createState() => _CameraFullscreenState();
}

class _CameraFullscreenState extends State<CameraFullscreen> {
  late CameraSpec _spec = widget.camera;
  late CameraSource _camera = widget.state.sourceOf(widget.camera)!;
  late Uint8List? _frame = widget.initialFrame;
  late DateTime? _frameAt = widget.initialFrameAt;
  Timer? _stills;
  bool _fetching = false;
  String? _error;
  // Liep het live beeld al (op het hoofdscherm), dan neemt dit scherm die
  // stream over en is er niets te laden.
  late bool _live = livePlaying(_camera);
  late double _aspect = widget.initialAspect ?? 16 / 9;

  /// Zelf gezoomd of geschoven; null is de standaard: de baby, schermvullend.
  CropRect? _view;
  CropRect? _gestureStart;
  Offset _focalStart = Offset.zero;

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
    _syncStills();
  }

  /// Zolang er geen live beeld is: elke twee seconden een los beeld.
  void _syncStills() {
    if (_live) {
      _stills?.cancel();
      _stills = null;
    } else if (_stills == null) {
      unawaited(_still());
      _stills = Timer.periodic(const Duration(seconds: 2), (_) {
        if (!mounted || !BabyState.inView) return;
        setState(() {}); // De leeftijd van het beeld loopt door.
        unawaited(_still());
      });
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _stills?.cancel();
    KeepAwake.detach();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    liveMuted.removeListener(_onMute);
    // Terug naar het hoofdscherm zonder geluid, zoals het was, tenzij je hier
    // zelf het geluid hebt aan- of uitgezet.
    if (_wasMuted && !_touched && !liveMuted.value) unawaited(BackgroundAudio.stop());
    super.dispose();
  }

  /// Een los beeld om te tonen tot het live beeld loopt.
  Future<void> _still() async {
    if (_fetching) return;
    _fetching = true;
    final cam = _camera;
    try {
      final f = await cam.snapshot();
      final a = await imageAspect(f);
      if (mounted && cam == _camera) {
        setState(() => (_frame = f, _frameAt = DateTime.now(), _error = null, _aspect = a));
      }
    } catch (e) {
      if (mounted && cam == _camera) setState(() => _error = friendlyCameraError(e));
    } finally {
      _fetching = false;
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
      _frameAt = null;
      _error = null;
      _live = livePlaying(src);
      _view = null;
    });
    // Luister je mee, dan naar de nieuwe camera.
    if (BackgroundAudio.camera.value != null) unawaited(BackgroundAudio.start(src));
    _syncStills();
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
            final status = CameraStatus.of(live: _live, frameAt: _frameAt, error: _error);
            final size = c.biggest;
            final viewAspect = size.width / size.height;
            // Standaard de baby, schermvullend; knijpen zoomt verder in of
            // uit, tot het hele camerabeeld met zwarte randen.
            CropRect crop(double aspect) => (_view ?? _spec.crop.fillIn(aspect, viewAspect)).viewIn(aspect, viewAspect);
            final whole = crop(_aspect).height >= CropRect.containHeight(_aspect, viewAspect) - 1e-6;
            void toggleWhole() => setState(() => _view = whole ? null : CropRect.everything);

            final video = LiveVideo(
              camera: _camera,
              crop: crop,
              onAspect: (a) => setState(() => _aspect = a),
              onPlaying: (live) {
                setState(() => _live = live);
                _syncStills();
              },
              placeholder: _frame != null
                  ? StaleFilter(
                      stale: status.stale,
                      child: CroppedImage(image: MemoryImage(_frame!), crop: crop(_aspect)),
                    )
                  : Center(
                      child: Text(_error ?? 'Camera laden...', style: const TextStyle(color: Colors.white70)),
                    ),
            );

            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleControls,
                  onDoubleTap: toggleWhole,
                  onScaleStart: (d) {
                    _gestureStart = crop(_aspect);
                    _focalStart = d.localFocalPoint;
                  },
                  onScaleUpdate: (d) {
                    final start = _gestureStart ?? crop(_aspect);
                    final moved = d.localFocalPoint - _focalStart;
                    final w = start.width / d.scale;
                    final h = start.height / d.scale;
                    // Slepen schuift het beeld mee met je vinger.
                    final cx = start.x + start.width / 2 - moved.dx / size.width * start.width;
                    final cy = start.y + start.height / 2 - moved.dy / size.height * start.height;
                    setState(() => _view = CropRect(cx - w / 2, cy - h / 2, w, h).viewIn(_aspect, viewAspect));
                  },
                  child: video,
                ),
                // Blijft staan als de knoppen verdwijnen: zonder dit lijkt een
                // oud beeld live.
                if (!_live)
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16 + overlaySize, 16, 0),
                        child: CameraStatusChip(status: status, crying: crying),
                      ),
                    ),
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
                                    crying ? '${_spec.name}: huilt' : _spec.name,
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
                                  tooltip: whole ? 'Inzoomen op de baby' : 'Hele camerabeeld',
                                  icon: whole ? Icons.center_focus_strong : Icons.zoom_out_map,
                                  onPressed: toggleWhole,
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
