import 'dart:async';
import 'dart:convert';

import 'package:path_provider/path_provider.dart';

import 'package:material_ui/material_ui.dart';

import 'camera/ha_connect.dart';
import 'settings/settings.dart';
import 'settings/wear_sync.dart';
import 'src/rust/api/babywatch.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Houdt de Rust-kern vast en tikt elke 20 seconden, zodat de tellers ("2:10")
/// meelopen. De data staat in een lokale Atomic-store en synct peer-to-peer met
/// de andere apparaten; elke minuut lezen we hem opnieuw.
class BabyState extends ChangeNotifier {
  BabyState(this.settings);

  final Settings settings;
  BabyClient? _client;
  Dashboard? dashboard;
  String? error;
  bool busy = false;
  Timer? _tick;
  Timer? _sync;

  bool get connected => dashboard?.source == 'atomic';

  WatchStatus watch = const WatchStatus([], []);

  /// Huilt de baby volgens de Reolink-huildetectie? `null`: onbekend of geen sensor.
  bool? crying;

  /// Na het koppelen van een (andere) camera.
  void cameraChanged() {
    crying = null;
    unawaited(checkCrying());
    notifyListeners();
  }

  Future<void> checkCrying() async {
    final s = settings;
    if (!s.hasCamera || s.cryEntity == null) return;
    final now = await isCrying(s.haUrl!, s.haToken!, s.cryEntity!);
    if (now != crying) {
      crying = now;
      notifyListeners();
    }
  }

  Future<void> start() async {
    await connect();
    unawaited(checkWatch());
    unawaited(checkCrying());
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      _redraw();
      checkCrying();
    });
    _sync = Timer.periodic(const Duration(minutes: 1), (_) {
      refresh();
      checkWatch();
    });
  }

  /// Map voor de lokale Atomic-store van deze telefoon.
  static Future<String> dataDir() async =>
      '${(await getApplicationSupportDirectory()).path}/atomic';

  Future<void> connect() async {
    error = null;
    if (settings.hasAtomic) {
      try {
        _client = await BabyClient.open(
          dataDir: await dataDir(),
          configJson: settings.atomicConfigJson!,
          agentSecret: settings.agentSecret!,
          birthMs: settings.birthMs,
        );
      } catch (e) {
        error = 'Lokale opslag niet te openen: $e';
        _client = BabyClient.demo(nowMs: nowMs());
      }
    } else {
      _client = BabyClient.demo(nowMs: nowMs());
    }
    _redraw();
  }

  /// Eerste telefoon van het gezin.
  Future<void> createFamily(String parentName, String babyName) async {
    final c = await BabyClient.createFamily(
      dataDir: await dataDir(),
      parentName: parentName,
      babyName: babyName,
      birthMs: settings.birthMs,
    );
    await _adopt(c);
  }

  /// De andere ouder neemt de uitnodiging (tekst uit de QR-code) aan.
  Future<void> acceptInvite(String parentName, String inviteJson) async {
    final c = await BabyClient.acceptInvite(
      dataDir: await dataDir(),
      parentName: parentName,
      inviteJson: inviteJson,
      birthMs: settings.birthMs,
    );
    await _adopt(c);
  }

  Future<void> _adopt(BabyClient c) async {
    _client = c;
    settings
      ..agentSecret = c.takeNewSecret() ?? settings.agentSecret
      ..atomicConfigJson = c.configJson();
    await settings.save();
    await sendToWatch();
    _redraw();
  }

  /// Uitnodiging voor de andere ouder, voor in een QR-code.
  String? inviteJson() {
    try {
      return _client?.inviteJson();
    } catch (_) {
      return null;
    }
  }

  String? get nodeId => _client?.nodeId();

  /// Kijkt welke horloges er zijn en of Babywatch erop staat. Koppelt
  /// vanzelf als de app net op een horloge is gezet.
  Future<void> checkWatch() async {
    watch = await WearSync.status();
    if (settings.hasAtomic &&
        watch.installed.isNotEmpty &&
        !watch.installed.contains(settings.linkedWatch)) {
      await sendToWatch();
    }
    notifyListeners();
  }

  /// Het horloge krijgt dezelfde agent en synct met deze telefoon.
  Future<bool> sendToWatch() async {
    final id = nodeId;
    final cfg = settings.atomicConfigJson;
    if (id == null || cfg == null) return false;
    final watchConfig = jsonDecode(cfg) as Map<String, dynamic>;
    watchConfig['peers'] = [id];
    final ok = await WearSync.send(settings, jsonEncode(watchConfig));
    if (ok && watch.installed.isNotEmpty) {
      settings.linkedWatch = watch.installed.first;
      await settings.save();
      notifyListeners();
    }
    return ok;
  }

  void _redraw() {
    final c = _client;
    if (c == null) return;
    dashboard = c.dashboard(nowMs: nowMs());
    notifyListeners();
  }

  Future<void> refresh() async {
    try {
      await _client?.refresh();
      error = null;
    } catch (e) {
      error = '$e';
    }
    _redraw();
  }

  Future<void> press(Button button) async {
    final c = _client;
    if (c == null || busy) return;
    busy = true;
    notifyListeners();
    try {
      await c.press(button: button, nowMs: nowMs());
      error = null;
    } catch (e) {
      error = 'Niet opgeslagen: $e';
    } finally {
      busy = false;
      _redraw();
    }
  }

  /// Net weggeswipet: meteen uit de lijst, nog voor de kern klaar is.
  final Set<String> hidden = {};

  /// Eén swipe: weg. Geeft false als het niet lukte.
  Future<bool> delete(String id) async {
    final c = _client;
    if (c == null) return false;
    hidden.add(id);
    try {
      await c.delete(id: id);
      error = null;
      return true;
    } catch (e) {
      error = 'Niet verwijderd: $e';
      return false;
    } finally {
      hidden.remove(id);
      _redraw();
    }
  }

  Future<void> restore(String id) async {
    try {
      await _client?.restore(id: id);
      error = null;
    } catch (e) {
      error = 'Niet teruggezet: $e';
    }
    _redraw();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _sync?.cancel();
    super.dispose();
  }
}
