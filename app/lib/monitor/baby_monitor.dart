import 'dart:async';

import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
import 'package:flutter/foundation.dart';

import 'monitor_platform.dart';
import 'monitor_protocol.dart';
import 'sound_detector.dart';

/// Deze telefoon als babyfoon: neemt op, bepaalt stil/geluid/huilt, en stuurt
/// het geluid naar de luisteraars die erom vragen. Elke seconde krijgt elke
/// luisteraar een [Heartbeat]; die gebruiken ze ook om te merken dat de
/// babyfoon wegvalt.
class BabyMonitor extends ChangeNotifier {
  BabyMonitor(this.node, {required this.name, this.onState});

  final AtomicNode node;
  final String name;

  /// Bij elke overgang tussen stil, geluid en huilen.
  final void Function(SoundState state, int since)? onState;

  final detector = SoundDetector();

  /// Huilen en geluid per kwartier, voor de tijdlijn met stipjes.
  final history = SoundHistory();
  int _lastBeatMs = 0;
  final _listeners = <_Listener>[];
  StreamSubscription<MicFrame>? _mic;
  StreamSubscription<AppStream>? _incoming;
  Timer? _beat;
  int _seq = 0;
  Battery? battery;
  String? micError;
  bool running = false;

  /// Niveau van de laatste seconde (dBFS), voor de meter.
  double level = -96;
  double _levelSum = 0;
  int _levelFrames = 0;

  int get listenerCount => _listeners.length;
  int get audioListenerCount => _listeners.where((l) => l.listen).length;

  Future<void> start() async {
    if (running) return;
    running = true;
    micError = null;
    _incoming = node.apps.listen(monitorChannel).listen(_accept);
    _mic = MonitorPlatform.capture(name).listen(_frame, onError: (Object e) {
      micError = e.toString();
      notifyListeners();
    });
    _beat = Timer.periodic(const Duration(seconds: 1), (_) => _heartbeat());
    notifyListeners();
  }

  /// Zet alles meteen uit. Het afmelden bij wie meeluistert loopt daarna nog
  /// even door; wie op stoppen drukt, hoeft daar niet op te wachten.
  Future<void> stop() async {
    if (!running) return;
    running = false;
    _beat?.cancel();
    node.apps.unlisten(monitorChannel);
    // Nooit wachten op het opzeggen van een stream uit Rust: dat is pas klaar
    // als er nog iets binnenkomt, en hier komt er niets meer.
    unawaited(_incoming?.cancel());
    final gone = List.of(_listeners);
    _listeners.clear();
    for (final l in gone) {
      unawaited(_sayBye(l));
    }
    notifyListeners();
    await _mic?.cancel();
  }

  /// Afmelden, zodat wie meeluistert geen alarm krijgt, en dan ophangen.
  static Future<void> _sayBye(_Listener l) async {
    try {
      await l.stream.sendMessage(data: encodeBye()).timeout(const Duration(seconds: 2));
      // Ophangen gooit weg wat nog onderweg is.
      await Future<void>.delayed(const Duration(milliseconds: 300));
    } catch (_) {}
    l.close();
  }

  void _accept(AppStream s) {
    if (!running) return s.close();
    final l = _Listener(s);
    _listeners.add(l);
    l.sub = s.messages().listen((m) {
      final on = decodeListen(m);
      if (on != null) {
        l.listen = on;
        notifyListeners();
      }
    }, onDone: () => _drop(l));
    unawaited(s.closed().then((_) => _drop(l)));
    unawaited(_send(l, _beatFor()));
    notifyListeners();
  }

  void _drop(_Listener l) {
    if (!_listeners.remove(l)) return;
    l.close();
    notifyListeners();
  }

  void _frame(MicFrame f) {
    if (!running) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = detector.add(f.db, now);
    _levelSum += f.db;
    _levelFrames++;
    if (changed != null) {
      onState?.call(changed, detector.since);
      // Meteen melden, niet pas bij de volgende hartslag.
      _heartbeat();
    }
    final seq = _seq = (_seq + 1) & 0xffff;
    List<int>? packet;
    for (final l in _listeners) {
      if (!l.listen) continue;
      packet ??= encodeAudio(seq, f.ulaw);
      try {
        l.stream.sendDatagram(data: packet);
      } catch (_) {
        // Verbinding weg: dat merkt [closed] ook.
      }
    }
  }

  Heartbeat _beatFor() => Heartbeat(
        name: name,
        level: level,
        floor: detector.floor,
        state: detector.state,
        since: detector.since == 0 ? DateTime.now().millisecondsSinceEpoch : detector.since,
        battery: battery?.level,
        charging: battery?.charging,
        listeners: _listeners.length,
        micError: micError,
        history: history,
      );

  int _beats = 0;

  void _heartbeat() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastBeatMs > 0) history.add(detector.state, _lastBeatMs, now);
    _lastBeatMs = now;
    if (_levelFrames > 0) {
      level = _levelSum / _levelFrames;
      _levelSum = 0;
      _levelFrames = 0;
    }
    if (_beats++ % 30 == 0) {
      unawaited(MonitorPlatform.battery().then((b) => battery = b).catchError((_) => null));
    }
    final hb = _beatFor();
    for (final l in List.of(_listeners)) {
      unawaited(_send(l, hb));
    }
    notifyListeners();
  }

  Future<void> _send(_Listener l, Heartbeat hb) async {
    try {
      await l.stream.sendMessage(data: hb.encode());
    } catch (_) {
      _drop(l);
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}

class _Listener {
  _Listener(this.stream);
  final AppStream stream;
  StreamSubscription<List<int>>? sub;
  bool listen = false;

  void close() {
    unawaited(sub?.cancel());
    try {
      stream.close();
    } catch (_) {}
  }
}
