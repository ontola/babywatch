import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../monitor/monitor_platform.dart';
import 'cameras.dart';
import 'live_video.dart';

/// "Scherm aan": zolang er een camerabeeld in beeld is (kaart op het
/// hoofdscherm of het volle scherm), gaat het scherm niet uit. De keuze
/// blijft bewaard op dit toestel.
class KeepAwake {
  static final on = ValueNotifier<bool>(false);
  static const _key = 'camera_keep_awake';
  static var _viewers = 0;
  static var _loaded = false;

  static void _load() {
    if (_loaded) return;
    _loaded = true;
    on.addListener(_apply);
    unawaited(
      SharedPreferences.getInstance()
          .then((p) {
            on.value = p.getBool(_key) ?? false;
          })
          .catchError((Object _) {}),
    );
  }

  /// Een camerabeeld komt in beeld.
  static void attach() {
    _load();
    _viewers++;
    _apply();
  }

  static void detach() {
    _viewers--;
    _apply();
  }

  static Future<void> set(bool v) async {
    on.value = v;
    try {
      (await SharedPreferences.getInstance()).setBool(_key, v);
    } catch (_) {}
  }

  static void _apply() {
    unawaited(WakelockPlus.toggle(enable: on.value && _viewers > 0).catchError((Object _) {}));
  }
}

/// Geluid van de camera, ook op de achtergrond, zoals een media-app: zet je
/// het geluid aan, dan blijft het spelen met de app dicht of het scherm uit,
/// met een melding om te stoppen. Op de voorgrond speelt het geluid mee met
/// het beeld; op de achtergrond neemt een speler in Android het over die
/// alleen het geluid ophaalt en geen video decodeert (zuinig, zoals op het
/// horloge). De achtergrond alleen op Android; elders alleen geluid aan of uit.
class BackgroundAudio {
  /// De camera (key) waarnaar je nu luistert, of null.
  static final camera = ValueNotifier<String?>(null);
  static bool get supported => MonitorPlatform.supported;
  static CameraSource? _source;
  static final _lifecycle = _Lifecycle();
  static var _init = false;
  static var _background = false;

  /// Geluid aan voor [cam], en blijven luisteren op de achtergrond.
  static Future<void> start(CameraSource cam) async {
    liveMuted.value = false;
    if (!supported) return;
    if (!_init) {
      _init = true;
      WidgetsBinding.instance.addObserver(_lifecycle);
      // Gestopt via de melding: dan staat de app meestal op de achtergrond,
      // en moet het straks niet ineens weer geluid geven.
      MonitorPlatform.onCameraAudioStopped(() {
        _end();
        liveMuted.value = true;
      });
    }
    _source = cam;
    camera.value = cam.key;
    try {
      // De dienst nu starten, nu de app op de voorgrond staat: vanaf de
      // achtergrond mag Android dat niet meer.
      await MonitorPlatform.startCameraAudio(cam.spec.name, cam.spec.key);
    } catch (e) {
      debugPrint('camerageluid op de achtergrond niet te starten: $e');
    }
  }

  /// Geluid uit, ook op de achtergrond.
  static Future<void> stop() async {
    _end();
    liveMuted.value = true;
    if (!supported) return;
    try {
      await MonitorPlatform.stopCameraAudio();
    } catch (_) {}
  }

  static void _end() {
    _source = null;
    camera.value = null;
  }

  static Future<void> _changed(AppLifecycleState s) async {
    final background = s == AppLifecycleState.paused || s == AppLifecycleState.hidden;
    if (s == AppLifecycleState.inactive || background == _background) return;
    _background = background;
    final cam = _source;
    if (cam == null) return;
    try {
      if (background) {
        final (uri, _) = await cam.live();
        // Intussen terug of gestopt?
        if (!_background || _source != cam) return;
        await MonitorPlatform.playCameraAudio(uri.toString());
      } else {
        await MonitorPlatform.pauseCameraAudio();
      }
    } catch (e) {
      debugPrint('camerageluid op de achtergrond haperde: $e');
    }
  }
}

class _Lifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => unawaited(BackgroundAudio._changed(state));
}

/// Maat van alle knoppen over het camerabeeld, zodat ze er hetzelfde uitzien.
const overlaySize = 44.0;
const _overlayIcon = 22.0;
const _overlayColor = Colors.black54;

/// Ronde knop over het camerabeeld.
class OverlayButton extends StatelessWidget {
  const OverlayButton({super.key, required this.tooltip, required this.icon, required this.onPressed});

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: _overlayColor,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox.square(
          dimension: overlaySize,
          child: Icon(icon, size: _overlayIcon, color: Colors.white),
        ),
      ),
    ),
  );
}

/// Een pil over het camerabeeld met een icoon, tekst en schuifje, even hoog
/// als [OverlayButton].
class _Toggle extends StatelessWidget {
  const _Toggle({required this.icon, required this.label, required this.value, required this.onChanged});

  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _overlayColor,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => onChanged(!value),
        child: SizedBox(
          height: overlaySize,
          child: Padding(
            padding: const EdgeInsets.only(left: 11, right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: _overlayIcon, color: Colors.white),
                const SizedBox(width: 6),
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
                SizedBox(
                  height: 28,
                  child: FittedBox(
                    child: Switch(value: value, onChanged: onChanged),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Schuifje "Scherm aan" over het camerabeeld.
class KeepAwakeSwitch extends StatelessWidget {
  const KeepAwakeSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: KeepAwake.on,
      builder: (context, on, _) =>
          _Toggle(icon: Icons.light_mode_outlined, label: 'Scherm aan', value: on, onChanged: KeepAwake.set),
    );
  }
}

/// Knop voor geluid aan of uit, over het beeld heen. Aan betekent ook
/// meeluisteren op de achtergrond (zie [BackgroundAudio]).
class MuteButton extends StatelessWidget {
  const MuteButton({super.key, required this.camera});

  final CameraSource camera;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: liveMuted,
      builder: (context, muted, _) => OverlayButton(
        tooltip: muted ? 'Geluid aan, ook op de achtergrond' : 'Geluid uit',
        icon: muted ? Icons.volume_off : Icons.volume_up,
        onPressed: () => muted ? BackgroundAudio.start(camera) : BackgroundAudio.stop(),
      ),
    );
  }
}
