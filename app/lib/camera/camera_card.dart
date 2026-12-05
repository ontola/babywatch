import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'camera_screen.dart';
import 'camera_wizard.dart';
import 'crop.dart';
import 'ha_camera.dart';
import 'live_video.dart';

/// Live camerabeeld bovenaan het hoofdscherm, ingezoomd op het bedje, met een
/// knop voor het geluid. Streamt alleen zolang de app op de voorgrond staat;
/// tot het live beeld er is ververst een los beeld elke twee seconden. Tik
/// voor het grote beeld. Zonder camera een knop om er een te koppelen.
class CameraCard extends StatefulWidget {
  const CameraCard({super.key, required this.state});

  final BabyState state;

  @override
  State<CameraCard> createState() => _CameraCardState();
}

class _CameraCardState extends State<CameraCard> with WidgetsBindingObserver {
  HaCamera? _camera;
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
    final s = widget.state.settings;
    final key = s.hasCamera ? '${s.haUrl}|${s.cameraEntity}|${s.haToken.hashCode}' : null;
    if (key != _cameraKey) {
      _cameraKey = key;
      _frame = null;
      _error = null;
      _camera = key == null
          ? null
          : HaCamera(baseUrl: s.haUrl!, token: s.haToken!, entity: s.cameraEntity!);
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
      if (mounted && cam == _camera) setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _open(Widget page) async {
    // Niet twee streams tegelijk: het grote beeld neemt het over.
    setState(() => _covered = true);
    _sync();
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() => _covered = false);
    if (mounted) setState(_sync);
  }

  @override
  Widget build(BuildContext context) {
    if (_camera == null) {
      return Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: ListTile(
          leading: const Icon(Icons.videocam_outlined),
          title: const Text('Camera toevoegen'),
          subtitle: const Text('Zie je baby hier en op je horloge'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(CameraWizard(state: widget.state)),
        ),
      );
    }
    final crying = widget.state.crying == true;
    // Ingezoomd op het bedje: dezelfde vierkante uitsnede als op het horloge.
    final crop = widget.state.settings.crop.squareIn(_aspect);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: const EdgeInsets.only(bottom: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: InkWell(
            onTap: () => _open(CameraScreen(state: widget.state)),
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(fit: StackFit.expand, children: [
                LiveVideo(
                  camera: _camera!,
                  active: _visible && !_covered,
                  crop: (aspect) => widget.state.settings.crop.squareIn(aspect),
                  onPlaying: (live) => setState(() {
                    _live = live;
                    _sync();
                  }),
                  placeholder: _frame != null
                      ? CroppedImage(image: MemoryImage(_frame!), crop: crop)
                      : Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(_error ?? 'Camera laden...',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: BabyColors.muted)),
                          ),
                        ),
                ),
                Positioned(
                  left: 10,
                  top: 10,
                  child: _Chip(
                    color: crying
                        ? Colors.redAccent
                        : (_live || _error == null ? Colors.green : BabyColors.muted),
                    label: crying ? 'Huilt' : (_live || _error == null ? 'Live' : 'Geen verbinding'),
                  ),
                ),
                const Positioned(right: 8, bottom: 8, child: MuteButton()),
              ]),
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
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
      ]),
    );
  }
}
