import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'camera_fullscreen.dart';
import 'cameras.dart';
import 'reolink.dart';
import 'camera_overview.dart';
import 'crop.dart';
import 'keep_watching.dart';
import 'live_video.dart';

/// Live camerabeeld bovenaan het hoofdscherm, ingezoomd op het bedje, met een
/// knop voor het geluid en een schuifje "Scherm aan". Streamt alleen zolang
/// de app op de voorgrond staat; tot het live beeld er is ververst een los
/// beeld elke twee seconden. Tik voor het volle scherm. Zonder camera niets: "Camera toevoegen" staat bij
/// de acties onderaan het hoofdscherm.
class CameraCard extends StatefulWidget {
  const CameraCard({super.key, required this.state, this.size = 300, this.margin = const EdgeInsets.only(bottom: 16)});

  final BabyState state;

  /// Breedte (en hoogte) van het vierkante beeld. Op de telefoon 300; op een
  /// tablet zoveel als er past.
  final double size;
  final EdgeInsets margin;

  @override
  State<CameraCard> createState() => _CameraCardState();
}

class _CameraCardState extends State<CameraCard> with WidgetsBindingObserver {
  CameraSource? _camera;
  String? _cameraKey;
  Uint8List? _frame;
  double _aspect = 16 / 9;
  String? _error;
  Timer? _timer;
  bool _visible = true;
  bool _covered = false;
  bool _live = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    KeepAwake.attach();
    _sync();
  }

  @override
  void didUpdateWidget(CameraCard old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _visible = s == AppLifecycleState.resumed;
    _sync();
  }

  /// Start of stopt het verversen, en maakt de camera opnieuw als de
  /// instellingen veranderd zijn.
  void _sync() {
    final cam = widget.state.mainSource;
    final key = cam?.key;
    if (key != _cameraKey) {
      _cameraKey = key;
      _frame = null;
      _error = null;
      _camera = cam;
    }
    final run = _camera != null && _visible && !_covered && !_live;
    if (run && _timer == null) {
      _tick();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
    } else if (!run) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _tick() async {
    final cam = _camera;
    if (cam == null) return;
    try {
      final f = await cam.snapshot();
      final a = _frame == null ? await imageAspect(f) : _aspect;
      if (mounted && cam == _camera) setState(() => (_frame = f, _error = null, _aspect = a));
    } catch (e) {
      if (mounted && cam == _camera) setState(() => _error = friendlyCameraError(e));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    KeepAwake.detach();
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _open(Widget page) async {
    final route = MaterialPageRoute<void>(builder: (_) => page);
    final closed = Navigator.of(context).push(route);
    // Het grote beeld neemt dezelfde lopende stream over (zie LiveVideo).
    // Pas na de overgang laat dit beeld los, zodat het niet leeg wordt
    // terwijl het nog in beeld schuift.
    var open = true;
    unawaited(
      Future<void>.delayed(route.transitionDuration, () {
        if (!mounted || !open) return;
        setState(() => _covered = true);
        _sync();
      }),
    );
    await closed;
    open = false;
    if (!mounted) return;
    setState(() => _covered = false);
    _sync();
  }

  @override
  Widget build(BuildContext context) {
    // Geen (bereikbare) camera: dat staat bij de acties onderaan.
    if (_camera == null) return const SizedBox.shrink();
    final crying = widget.state.crying == true;
    // Ingezoomd op het bedje: dezelfde vierkante uitsnede als op het horloge.
    final cropRect = _camera!.spec.crop;
    final crop = cropRect.squareIn(_aspect);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.size),
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: widget.margin,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: InkWell(
            onTap: () => _open(
              CameraFullscreen(
                state: widget.state,
                camera: _camera!.spec,
                initialFrame: _frame,
                initialAspect: _frame == null ? null : _aspect,
              ),
            ),
            onLongPress: () => _open(CameraOverview(state: widget.state)),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  LiveVideo(
                    camera: _camera!,
                    active: _visible && !_covered,
                    crop: (aspect) => cropRect.squareIn(aspect),
                    onPlaying: (live) => setState(() {
                      _live = live;
                      _sync();
                    }),
                    placeholder: _frame != null
                        ? CroppedImage(image: MemoryImage(_frame!), crop: crop)
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                _error ?? 'Camera laden...',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: BabyColors.muted),
                              ),
                            ),
                          ),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    // Even hoog als de knoppen, zodat ze op één lijn staan.
                    child: SizedBox(
                      height: overlaySize,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Chip(
                            color: crying
                                ? Colors.redAccent
                                : (_live || _error == null ? Colors.green : BabyColors.muted),
                            label: crying ? 'Huilt' : (_live || _error == null ? 'Live' : 'Geen verbinding'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Positioned(left: 8, bottom: 8, child: KeepAwakeSwitch()),
                  Positioned(right: 8, bottom: 8, child: MuteButton(camera: _camera!)),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: OverlayButton(
                      tooltip: "Alle camera's",
                      icon: Icons.grid_view,
                      onPressed: () => _open(CameraOverview(state: widget.state)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ],
      ),
    );
  }
}
