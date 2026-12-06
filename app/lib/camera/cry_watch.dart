import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'baichuan.dart';
import 'cameras.dart';

/// Luistert rechtstreeks bij een Reolink naar huilen, via het eigen
/// protocol van de camera en het gastaccount. Blijft verbonden zolang hij
/// draait en verbindt opnieuw als de camera de verbinding verbreekt (of de
/// telefoon even niet thuis is), met een oplopende pauze.
class ReolinkCryWatch {
  ReolinkCryWatch(this.spec, this.onCrying);

  final CameraSpec spec;

  /// Huilt de baby (true), is hij gestopt (false)?
  final void Function(bool crying) onCrying;

  BaichuanClient? _client;
  StreamSubscription<BcMessage>? _sub;
  bool _running = false;
  int _failures = 0;
  Timer? _retry;
  bool? _last;

  /// Werkt alleen voor Reolink-camera's met een gastaccount.
  static bool supports(CameraSpec c) =>
      c.kind == CameraKind.reolink && c.host != null && c.user != null && c.password != null;

  void start() {
    if (_running) return;
    _running = true;
    unawaited(_connect());
  }

  Future<void> stop() async {
    _running = false;
    _retry?.cancel();
    await _sub?.cancel();
    await _client?.close();
    _client = null;
  }

  Future<void> _connect() async {
    if (!_running) return;
    final c = BaichuanClient(spec.host!, spec.user!, spec.password!);
    try {
      _sub = c.messages.listen((m) {
        if (m.cmd == -1) {
          _lost();
          return;
        }
        final cry = BaichuanClient.cryingIn(m);
        if (cry != null && cry != _last) {
          _last = cry;
          onCrying(cry);
        }
      });
      await c.connect();
      _client = c;
      _failures = 0;
      debugPrint('huildetectie: verbonden met ${spec.host}');
    } catch (e) {
      debugPrint('huildetectie: ${spec.host} niet bereikbaar: $e');
      await _sub?.cancel();
      await c.close();
      _lost();
    }
  }

  void _lost() {
    _client = null;
    if (!_running || _retry?.isActive == true) return;
    _failures++;
    final wait = Duration(seconds: min(300, 5 * pow(2, min(_failures, 6)).toInt()));
    _retry = Timer(wait, () => unawaited(_connect()));
  }
}
