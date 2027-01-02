import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'crop.dart';
import 'cameras.dart';

/// Geluid aan of uit, voor alle live beelden in de app tegelijk. Standaard
/// uit: de app gaat open zonder dat er ineens geluid uit de babykamer komt.
final liveMuted = ValueNotifier<bool>(true);

/// Live beeld en geluid van de camera (HLS via Home Assistant, of RTSP
/// rechtstreeks van een Reolink). Streamt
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

  final CameraSource camera;

  /// Welk deel van het beeld te tonen, gegeven de beeldverhouding.
  final CropRect Function(double aspect) crop;
  final Widget placeholder;
  final bool active;
  final ValueChanged<bool>? onPlaying;
  final ValueChanged<double>? onAspect;

  @override
  State<LiveVideo> createState() => _LiveVideoState();
}

/// Eén videospeler per camera, gedeeld door alle [LiveVideo]'s die hem
/// tonen. Tik je op het kleine beeld, dan pakt het grote beeld dezelfde
/// lopende stream op in plaats van een nieuwe verbinding te openen. Wie
/// loslaat, laat de speler nog even staan, zodat de volgende hem kan
/// overnemen.
class _Shared {
  _Shared(this.key);
  final String key;
  Future<VideoPlayerController>? ready;
  VideoPlayerController? controller;
  int users = 0;
  Timer? closing;
  bool broken = false;
}

final _shared = <String, _Shared>{};

/// Hoe lang een speler zonder kijkers blijft lopen voor hij sluit.
const _linger = Duration(seconds: 3);

/// Loopt er nu live beeld van deze camera? Dan hoeft een nieuw scherm niet
/// eerst "laden" te tonen.
bool livePlaying(CameraSource camera) {
  final v = _shared[camera.key]?.controller;
  return v != null && v.value.isInitialized && v.value.isPlaying && !v.value.hasError;
}

_Shared _acquire(CameraSource camera) {
  final s = _shared[camera.key] ??= _Shared(camera.key);
  s.users++;
  s.closing?.cancel();
  s.closing = null;
  s.ready ??= _open(camera, s);
  return s;
}

Future<VideoPlayerController> _open(CameraSource camera, _Shared s) async {
  try {
    final (uri, format) = await camera.live();
    // Op de achtergrond pauzeert de speler; geluid daar komt van een
    // eigen speler zonder beeld (zie BackgroundAudio).
    final v = VideoPlayerController.networkUrl(uri, formatHint: format);
    s.controller = v;
    // Een camera die niet antwoordt geeft geen fout: zelf opgeven.
    await v.initialize().timeout(const Duration(seconds: 25));
    await v.setVolume(liveMuted.value ? 0 : 1);
    await v.play();
    return v;
  } catch (_) {
    s.broken = true;
    rethrow;
  }
}

void _release(_Shared s, {bool broken = false}) {
  s.users--;
  if (broken) s.broken = true;
  // Een kapotte speler niet meer uitdelen: wie hierna komt, begint opnieuw.
  if (s.broken && identical(_shared[s.key], s)) _shared.remove(s.key);
  if (s.users > 0) return;
  void close() {
    if (s.users > 0) return;
    if (identical(_shared[s.key], s)) _shared.remove(s.key);
    final v = s.controller;
    s.controller = null;
    if (v != null) unawaited(v.dispose());
  }

  if (s.broken) {
    close();
  } else {
    s.closing = Timer(_linger, close);
  }
}

void _volumeAll() {
  for (final s in _shared.values) {
    s.controller?.setVolume(liveMuted.value ? 0 : 1);
  }
}

/// Merkt dat een live stream stilstaat: [limit] keer achter elkaar geen
/// voortgang. Een speler die loopt maar nooit een tijd meldt, telt niet als
/// stil, want die zou anders steeds opnieuw verbinden.
class StallWatch {
  static const every = Duration(seconds: 5);
  static const limit = 3;

  Duration? _last;
  bool _moved = false;
  int _still = 0;

  /// Bij de laatste meting stond het beeld stil: niet meer "Live" noemen.
  bool get still => _still > 0;

  bool stalled(Duration position, {required bool running}) {
    final moved = _last != null && position != _last;
    _last = position;
    if (moved) _moved = true;
    final ok = running && (moved || !_moved);
    _still = ok ? 0 : _still + 1;
    return _still >= limit;
  }
}

class _LiveVideoState extends State<LiveVideo> with WidgetsBindingObserver {
  _Shared? _slot;
  VideoPlayerController? _video;
  bool _foreground = true;
  bool _playing = false;
  int _generation = 0;
  Timer? _retry;
  Timer? _watch;
  StallWatch? _stall;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    liveMuted.addListener(_volumeAll);
    _sync();
  }

  @override
  void didUpdateWidget(LiveVideo old) {
    super.didUpdateWidget(old);
    if (old.camera.key != widget.camera.key) {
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
    if (_shouldRun && _slot == null && _retry == null) {
      unawaited(_start());
    } else if (!_shouldRun) {
      _stop();
    }
  }

  Future<void> _start() async {
    final gen = ++_generation;
    final slot = _acquire(widget.camera);
    _slot = slot;
    try {
      final v = await slot.ready!;
      if (gen != _generation || !mounted) return;
      _video = v;
      v.addListener(_onVideo);
      _watchStall(v);
      if (!v.value.isPlaying) await v.play();
      if (gen != _generation || !mounted) return;
      widget.onAspect?.call(v.value.aspectRatio);
      _onVideo();
      setState(() {});
    } catch (e) {
      debugPrint('live beeld mislukt: $e');
      if (gen != _generation) return;
      _stop(broken: true);
      // Over een tijdje opnieuw; tot dan blijft het losse beeld staan.
      _retry = Timer(const Duration(seconds: 15), () {
        _retry = null;
        if (mounted) _sync();
      });
    }
  }

  /// Valt de camera stil zonder fout, dan blijft de speler eeuwig wachten.
  /// Opnieuw verbinden, anders staat er "Live" zonder beeld en geluid.
  void _watchStall(VideoPlayerController v) {
    final stall = _stall = StallWatch();
    _watch?.cancel();
    _watch = Timer.periodic(StallWatch.every, (_) {
      final s = v.value;
      if (!stall.stalled(s.position, running: s.isPlaying && !s.isBuffering)) {
        _onVideo();
        return;
      }
      debugPrint('live beeld staat stil, opnieuw verbinden');
      _stop(broken: true);
      _retry ??= Timer(const Duration(seconds: 1), () {
        _retry = null;
        if (mounted) _sync();
      });
    });
  }

  void _onVideo() {
    final v = _video;
    if (v == null) return;
    if (v.value.hasError) {
      debugPrint('live beeld haperde: ${v.value.errorDescription}');
      _stop(broken: true);
      _retry ??= Timer(const Duration(seconds: 5), () {
        _retry = null;
        if (mounted) _sync();
      });
      return;
    }
    final playing = v.value.isInitialized && v.value.isPlaying && !v.value.isBuffering && !(_stall?.still ?? false);
    if (playing != _playing) {
      _playing = playing;
      _report(playing);
      if (mounted) setState(() {});
    }
  }

  void _stop({bool broken = false}) {
    _generation++;
    _watch?.cancel();
    _stall = null;
    final v = _video;
    final slot = _slot;
    _video = null;
    _slot = null;
    if (_playing) {
      _playing = false;
      _report(false);
    }
    v?.removeListener(_onVideo);
    if (slot != null) _release(slot, broken: broken);
    if (mounted) setState(() {});
  }

  /// Meldt aan de ouder of het beeld loopt. Stopt het beeld tijdens het
  /// opbouwen (de ouder zette [LiveVideo.active] uit), dan na dit frame: de
  /// ouder mag dan nog geen setState doen.
  void _report(bool playing) {
    final cb = widget.onPlaying;
    if (cb == null) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) cb(playing);
      });
    } else {
      cb(playing);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    liveMuted.removeListener(_volumeAll);
    _retry?.cancel();
    _watch?.cancel();
    _generation++;
    _video?.removeListener(_onVideo);
    _video = null;
    final slot = _slot;
    _slot = null;
    if (slot != null) _release(slot);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    final ready = v != null && v.value.isInitialized;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.placeholder,
        if (ready)
          AnimatedOpacity(
            opacity: _playing ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            child: Cropped(crop: widget.crop(v.value.aspectRatio), child: VideoPlayer(v)),
          ),
      ],
    );
  }
}
