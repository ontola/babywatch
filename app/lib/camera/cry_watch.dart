import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'baichuan.dart';
import 'cameras.dart';

/// Luistert rechtstreeks bij een Reolink naar huilen, via het eigen
/// protocol van de camera en het gastaccount. Blijft verbonden zolang hij
/// draait en verbindt opnieuw als de camera de verbinding verbreekt (of de
/// telefoon even niet thuis is), met een oplopende pauze. Niet thuis (geen
/// netwerk waar de camera in zit) probeert hij het niet eens: dat zou elke
/// paar minuten de mobiele radio wekken voor niets.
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

  /// Weer in beeld of terug op het netwerk: niet wachten op de pauze.
  void wake() {
    if (!_running || _client != null || _connecting) return;
    _retry?.cancel();
    _failures = 0;
    unawaited(_connect());
  }

  bool _connecting = false;

  Future<void> _connect() async {
    if (!_running || _connecting) return;
    if (!await _homeNetwork()) {
      _client = null;
      _retry?.cancel();
      _retry = Timer(const Duration(minutes: 5), () => unawaited(_connect()));
      return;
    }
    _connecting = true;
    try {
      await _connectNow();
    } finally {
      _connecting = false;
    }
  }

  /// Zit dit toestel in het netwerk van de camera? Voor een camera met een
  /// lokaal IPv4-adres: heeft de telefoon een adres in hetzelfde /24-net.
  /// Bij een hostnaam of publiek adres weten we het niet: dan proberen.
  Future<bool> _homeNetwork() async {
    final ip = InternetAddress.tryParse(spec.host!);
    if (ip == null || ip.type != InternetAddressType.IPv4) return true;
    final b = ip.rawAddress;
    final private = b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] < 32) || (b[0] == 192 && b[1] == 168);
    if (!private) return true;
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final r = a.rawAddress;
          if (r[0] == b[0] && r[1] == b[1] && r[2] == b[2]) return true;
        }
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  Future<void> _connectNow() async {
    // De vorige verbinding eerst echt opruimen, anders blijft bij elke
    // herverbinding een socket en luisteraar achter.
    await _sub?.cancel();
    _sub = null;
    await _client?.close();
    _client = null;
    final c = BaichuanClient(spec.host!, spec.user!, spec.password!);
    try {
      _sub = c.messages.listen((m) {
        if (m.cmd == -1) {
          unawaited(c.close());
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
