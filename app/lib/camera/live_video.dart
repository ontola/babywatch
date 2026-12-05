import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'crop.dart';
import 'ha_camera.dart';

/// Geluid aan of uit, voor alle live beelden in de app tegelijk. Standaard
/// uit: de app gaat open zonder dat er ineens geluid uit de babykamer komt.
final liveMuted = ValueNotifier<bool>(true);

/// Live beeld en geluid van de camera (HLS via Home Assistant). Streamt
/// alleen zolang [active] waar is en de app op de voorgrond staat. Tot het
/// eerste beeld binnen is, of als het niet lukt, toont hij [placeholder].
class LiveVideo extends StatefulWidget {
  const LiveVideo({
    super.key,
    required this.camera,
    required this.crop,
    required this.placeholder,
    this.active = true,
    this.onPlaying,
    this.onAspect,
  });

  final HaCamera camera;

  /// Welk deel van het beeld te tonen, gegeven de beeldverhouding.
  final CropRect Function(double aspect) crop;
  final Widget placeholder;
  final bool active;
  final ValueChanged<bool>? onPlaying;
  final ValueChanged<double>? onAspect;

  @override
  State<LiveVideo> createState() => _LiveVideoState();
}

class _LiveVideoState extends State<LiveVideo> with WidgetsBindingObserver {
  VideoPlayerController? _video;
  bool _foreground = true;
  bool _playing = false;
  int _generation = 0;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    liveMuted.addListener(_volume);
    _sync();
  }

  @override
  void didUpdateWidget(LiveVideo old) {
    super.didUpdateWidget(old);
    if (old.camera.entity != widget.camera.entity || old.camera.baseUrl != widget.camera.baseUrl) {
      _stop();
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _foreground = s == AppLifecycleState.resumed;
    _sync();
  }

  bool get _shouldRun => widget.active && _foreground;

  void _sync() {
    if (_shouldRun && _video == null && _retry == null) {
      unawaited(_start());
    } else if (!_shouldRun) {
      _stop();
    }
  }

  Future<void> _start() async {
    final gen = ++_generation;
    try {
      final uri = await widget.camera.liveUri();
      if (gen != _generation || !_shouldRun) return;
      final v = VideoPlayerController.networkUrl(uri, formatHint: VideoFormat.hls);
      _video = v;
      v.addListener(_onVideo);
      await v.initialize();
      if (gen != _generation) return;
      await v.setVolume(liveMuted.value ? 0 : 1);
      await v.play();
      widget.onAspect?.call(v.value.aspectRatio);
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('live beeld mislukt: $e');
      if (gen != _generation) return;
      _stop();
      // Over een tijdje opnieuw; tot dan blijft het losse beeld staan.
      _retry = Timer(const Duration(seconds: 15), () {
        _retry = null;
        if (mounted) _sync();
      });
    }
  }

  void _onVideo() {
    final v = _video;
    if (v == null) return;
    if (v.value.hasError) {
      debugPrint('live beeld haperde: ${v.value.errorDescription}');
      _stop();
      _retry ??= Timer(const Duration(seconds: 5), () {
        _retry = null;
        if (mounted) _sync();
      });
      return;
    }
    final playing = v.value.isInitialized && v.value.isPlaying && !v.value.isBuffering;
    if (playing != _playing) {
      _playing = playing;
      widget.onPlaying?.call(playing);
      if (mounted) setState(() {});
    }
  }

  void _volume() => _video?.setVolume(liveMuted.value ? 0 : 1);

  void _stop() {
    _generation++;
    final v = _video;
    _video = null;
    if (_playing) {
      _playing = false;
      widget.onPlaying?.call(false);
    }
    if (v != null) {
      v.removeListener(_onVideo);
      unawaited(v.dispose());
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    liveMuted.removeListener(_volume);
    _retry?.cancel();
    _generation++;
    final v = _video;
    _video = null;
    v?.removeListener(_onVideo);
    unawaited(v?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    final ready = v != null && v.value.isInitialized;
    return Stack(fit: StackFit.expand, children: [
      widget.placeholder,
      if (ready)
        AnimatedOpacity(
          opacity: _playing ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: Cropped(crop: widget.crop(v.value.aspectRatio), child: VideoPlayer(v)),
        ),
    ]);
  }
}

/// Knop voor geluid aan of uit, over het beeld heen.
class MuteButton extends StatelessWidget {
  const MuteButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: liveMuted,
      builder: (context, muted, _) => Material(
        color: Colors.black54,
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: muted ? 'Geluid aan' : 'Geluid uit',
          color: Colors.white,
          icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
          onPressed: () => liveMuted.value = !muted,
        ),
      ),
    );
  }
}
