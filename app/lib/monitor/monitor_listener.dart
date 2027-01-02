import 'dart:async';

import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
import 'package:flutter/foundation.dart';

import 'monitor_platform.dart';
import 'monitor_protocol.dart';
import 'sound_detector.dart';

enum LinkState { connecting, live, lost }

/// Verbinding met één babyfoon: hartslag, geluid en het alarm als hij
/// wegvalt. Blijft opnieuw verbinden tot [stop].
class MonitorListener extends ChangeNotifier {
  MonitorListener(this.node, this.spec, {this.onState});

  final AtomicNode node;
  final MonitorSpec spec;

  /// Bij elke overgang tussen stil, geluid en huilen.
  final void Function(SoundState state)? onState;

  /// Zo lang zonder hartslag is de babyfoon weg: alarm.
  static const lostAfter = Duration(seconds: 10);

  LinkState link = LinkState.connecting;
  Heartbeat? last;
  DateTime? lastBeatAt;
  String? error;

  /// Luistert deze telefoon mee (geluid aan)?
  bool listening = false;

  /// Alarm staat aan, en is nog niet weggedrukt.
  bool alarm = false;
  bool _alarmDismissed = false;

  AppStream? _stream;
  StreamSubscription<List<int>>? _messages;
  StreamSubscription<List<int>>? _audio;
  Timer? _watchdog;
  bool _stopped = false;
  bool _wasLive = false;
  int _attempt = 0;

  DateTime _startedAt = DateTime.now();
  bool _gone = false;

  /// Geen teken van leven sinds we begonnen, of bewust uitgezet: deze
  /// babyfoon staat (waarschijnlijk) uit. Geen alarm, de kaart verdwijnt.
  bool get absent =>
      _gone ||
      (last == null &&
          link != LinkState.lost &&
          DateTime.now().difference(_startedAt) > const Duration(seconds: 15));

  void start() {
    _startedAt = DateTime.now();
    _stopped = false;
    _watchdog ??= Timer.periodic(const Duration(seconds: 1), (_) => _check());
    unawaited(_connect());
  }

  Future<void> stop() async {
    _stopped = true;
    _watchdog?.cancel();
    _watchdog = null;
    await setListening(false);
    await _close();
    await _setAlarm(false);
    link = LinkState.connecting;
  }

  Future<void> setListening(bool on) async {
    if (listening == on) return;
    listening = on;
    // Eerst de knop, dan de rest: het netwerk kan traag zijn.
    notifyListeners();
    if (on) {
      await MonitorPlatform.startPlayback(spec.node);
    } else {
      await MonitorPlatform.stopPlayback();
    }
    unawaited(_stream?.sendMessage(data: encodeListen(on)).catchError((_) {}));
  }

  /// Alarm uit tot de babyfoon terug is en weer wegvalt.
  Future<void> dismissAlarm() async {
    _alarmDismissed = true;
    await _setAlarm(false);
  }

  Future<void> _connect() async {
    if (_stopped || _stream != null) return;
    try {
      final s = await node.apps.dial(spec.node, monitorChannel);
      if (_stopped) {
        s.close();
        return;
      }
      _stream = s;
      _attempt = 0;
      error = null;
      _messages = s.messages().listen((m) {
        if (isBye(m)) {
          _bye();
          return;
        }
        final hb = Heartbeat.decode(m);
        if (hb != null) _beat(hb);
      }, onDone: _disconnected);
      _audio = s.datagrams().listen((d) {
        if (!listening) return;
        final a = decodeAudio(d);
        if (a != null) MonitorPlatform.play(a.$2);
      });
      unawaited(s.closed().then((_) => _disconnected()));
      if (listening) await s.sendMessage(data: encodeListen(true));
    } catch (e) {
      if (_stopped) return;
      error = e.toString();
      notifyListeners();
      _retry();
    }
  }

  /// Uitgezet door de babyfoon zelf: geen alarm, wel stil verder proberen
  /// (staat hij weer aan, dan is hij er vanzelf).
  void onBye(void Function() f) => _onBye = f;
  void Function()? _onBye;

  void _bye() {
    _gone = true;
    _wasLive = false;
    lastBeatAt = null;
    last = null;
    link = LinkState.connecting;
    _alarmDismissed = false;
    unawaited(_setAlarm(false));
    notifyListeners();
    _onBye?.call();
  }

  void _retry() {
    if (_stopped) return;
    final wait = Duration(seconds: [2, 4, 8, 10][_attempt.clamp(0, 3)]);
    _attempt++;
    Timer(wait, () => unawaited(_connect()));
  }

  void _disconnected() {
    if (_stream == null) return;
    unawaited(_close());
    _retry();
  }

  Future<void> _close() async {
    final s = _stream;
    _stream = null;
    // Eerst ophangen. Op het opzeggen niet wachten: dat is pas klaar als er
    // nog iets binnenkomt, en zonder meeluisteren komt er geen geluid meer.
    try {
      s?.close();
    } catch (_) {}
    unawaited(_messages?.cancel());
    unawaited(_audio?.cancel());
  }

  void _beat(Heartbeat hb) {
    _gone = false;
    final before = last?.state;
    last = hb;
    lastBeatAt = DateTime.now();
    if (link != LinkState.live) {
      link = LinkState.live;
      _wasLive = true;
      _alarmDismissed = false;
      unawaited(_setAlarm(false));
    }
    if (before != null && before != hb.state) onState?.call(hb.state);
    notifyListeners();
  }

  bool _wasAbsent = false;

  void _check() {
    if (_stopped) return;
    if (absent != _wasAbsent) {
      _wasAbsent = absent;
      notifyListeners();
    }
    final at = lastBeatAt;
    final silent = at == null || DateTime.now().difference(at) > lostAfter;
    if (!silent) return;
    if (link == LinkState.live || (link == LinkState.connecting && _wasLive)) {
      link = LinkState.lost;
      notifyListeners();
    }
    if (link == LinkState.lost && !_alarmDismissed && !alarm) {
      unawaited(_setAlarm(true));
    }
    // Lang stil maar de verbinding nog open? Opnieuw.
    if (_stream != null && at != null && DateTime.now().difference(at) > lostAfter * 2) {
      _disconnected();
    }
  }

  Future<void> _setAlarm(bool on) async {
    if (alarm == on) return;
    alarm = on;
    notifyListeners();
    try {
      await MonitorPlatform.alarm(on, text: '${spec.name} geeft al even geen teken.');
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
