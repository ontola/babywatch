import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

/// Wat [BackgroundSync] aanstuurt; in tests een namaakversie.
abstract interface class SyncLinks {
  /// Doet dit toestel mee met de gedeelde opslag op atomic.place?
  bool get shared;

  /// Moet de rechtstreekse verbinding open blijven? Bijvoorbeeld omdat deze
  /// telefoon de babyfoon is of ernaar luistert, of omdat het horloge de
  /// telefoon nog niet kan wekken.
  bool get needsPeer;

  /// Ophalen wat anderen schreven en brengen wat hier veranderde. Zonder
  /// nieuws is dat één klein verzoek.
  Future<void> pass({required bool changed});

  Future<void> startPeer();
  Future<void> stopPeer();
}

/// Beslist wanneer de rechtstreekse verbinding (Iroh) open is en wanneer de
/// gedeelde opslag aan de beurt is.
///
/// In beeld staat alles open, zoals altijd. Op de achtergrond houdt een open
/// verbinding de mobiele radio wakker. Doet dit toestel mee met de gedeelde
/// opslag, dan gaat de verbinding daar dicht zodra alles gebracht is: een
/// wijziging gaat meteen naar de opslag, en eens per kwartier kijkt de
/// telefoon of er iets nieuws is.
///
/// Werkt de opslag niet, dan gaat de verbinding weer open: liever een lege
/// batterij dan een log dat stil blijft staan.
class BackgroundSync {
  BackgroundSync(this._links,
      {this.settle = const Duration(seconds: 5),
      this.retry = const Duration(minutes: 1),
      this.awake = const Duration(seconds: 75)});

  final SyncLinks _links;

  /// Zo lang wachten na een wijziging: een tik schrijft vaak meer dingen.
  final Duration settle;

  /// Na een mislukte poging.
  final Duration retry;

  /// Zo lang open blijven als het horloge komt syncen.
  final Duration awake;

  /// Mislukte pogingen achter elkaar waarna de verbinding weer opengaat.
  static const failuresBeforePeer = 2;

  bool _inView = true;
  bool _peerOpen = true;
  bool _disposed = false;

  /// Nog te brengen. Bij de start altijd: wat er vóór een herstart
  /// veranderde, weten we niet.
  bool _changed = true;
  int _failures = 0;
  DateTime? _awakeUntil;
  Timer? _next;
  Timer? _sleep;
  Future<void>? _running;
  bool _again = false;
  Future<void> _peerWork = Future.value();

  bool get peerOpen => _peerOpen;

  /// Waarom de laatste poging mislukte; `null` als hij lukte.
  Object? lastError;
  DateTime? lastPass;

  void setInView(bool inView) {
    _inView = inView;
    if (inView) unawaited(_open());
    unawaited(run());
  }

  /// Er veranderde iets in de lokale opslag.
  void changed() {
    _changed = true;
    if (!_links.shared) return;
    _schedule(settle);
  }

  /// Deze telefoon doet net mee, of liet een andere toe. Meteen alles brengen,
  /// ook zonder nieuws: onder een nieuwe sleutel kan de andere telefoon pas
  /// verder als de eigenaar de eerste stand heeft neergezet.
  Future<void> joined() {
    _changed = true;
    _failures = 0;
    return run();
  }

  /// Het horloge wil syncen: even open, en brengen wat het meeneemt.
  Future<void> wake() async {
    _awakeUntil = DateTime.now().add(awake);
    _sleep?.cancel();
    _sleep = Timer(awake, () {
      _awakeUntil = null;
      unawaited(run());
    });
    await _open();
  }

  /// Eén ronde: de opslag, en daarna de verbinding open of dicht. Loopt er al
  /// een, dan volgt er daarna precies één.
  Future<void> run() {
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      await _once();
    } while (_again && !_disposed);
  }

  Future<void> _once() async {
    if (_disposed) return;
    if (!_links.shared) {
      await _open();
      return;
    }
    _next?.cancel();
    final bringing = _changed;
    _changed = false;
    try {
      await _links.pass(changed: bringing);
      _failures = 0;
      lastError = null;
      lastPass = DateTime.now();
    } catch (e) {
      debugPrint('[babywatch] gedeelde opslag: $e');
      lastError = e;
      _changed |= bringing;
      _failures++;
      // Daarna is het ritme van een kwartier genoeg.
      if (_failures <= failuresBeforePeer) _schedule(retry);
    }
    if (_mayClose) {
      await _close();
    } else if (_inView || _links.needsPeer || _failures >= failuresBeforePeer) {
      await _open();
    }
  }

  bool get _mayClose =>
      !_disposed &&
      !_inView &&
      !_links.needsPeer &&
      _awakeUntil == null &&
      _failures == 0 &&
      _links.shared;

  void _schedule(Duration after) {
    _next?.cancel();
    if (_disposed) return;
    _next = Timer(after, () => unawaited(run()));
  }

  Future<void> _open() => _peer(true);
  Future<void> _close() => _peer(false);

  /// Openen en sluiten na elkaar, nooit door elkaar. Sluiten kijkt op het
  /// moment zelf nog eens of het mag: de app kan net in beeld zijn gekomen.
  Future<void> _peer(bool open) => _peerWork = _peerWork.then((_) async {
        if (open == _peerOpen || (!open && !_mayClose)) return;
        try {
          await (open ? _links.startPeer() : _links.stopPeer());
          _peerOpen = open;
          debugPrint('[babywatch] rechtstreekse verbinding ${open ? 'open' : 'dicht'}');
        } catch (e) {
          debugPrint('[babywatch] verbinding ${open ? 'openen' : 'sluiten'}: $e');
        }
      });

  void dispose() {
    _disposed = true;
    _next?.cancel();
    _sleep?.cancel();
  }
}
