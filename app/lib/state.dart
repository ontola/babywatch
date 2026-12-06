import 'dart:async';
import 'dart:convert';

import 'package:path_provider/path_provider.dart';

import 'package:material_ui/material_ui.dart';

import 'camera/ha_connect.dart';
import 'home_widget.dart';
import 'settings/settings.dart';
import 'settings/wear_sync.dart';
import 'src/rust/api/babywatch.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Houdt de Rust-kern vast en tikt elke 20 seconden, zodat de tellers ("2:10")
/// meelopen. De data staat in een lokale Atomic-store en synct peer-to-peer met
/// de andere apparaten; elke minuut lezen we hem opnieuw.
enum StartPhase { starting, ready, failed }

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

  /// Hoe ver het opstarten is. Het scherm toont altijd iets: een
  /// laadscherm, de app, of een foutmelding met "Opnieuw proberen".
  StartPhase phase = StartPhase.starting;
  final _ready = Completer<void>();
  String? startError;

  /// Start de kern. Gooit nooit: een fout of time-out komt in [startError].
  Future<void> start() async {
    if (phase == StartPhase.ready) return;
    phase = StartPhase.starting;
    startError = null;
    notifyListeners();
    try {
      await _acceptPending();
      if (_client == null) await connect();
      phase = StartPhase.ready;
      if (!_ready.isCompleted) _ready.complete();
    } catch (e) {
      debugPrint('start mislukt: $e');
      phase = StartPhase.failed;
      startError = e is TimeoutException ? 'Opstarten duurde te lang.' : '$e';
      notifyListeners();
      return;
    }
    unawaited(checkWatch().catchError((_) {}));
    unawaited(checkCrying().catchError((_) {}));
    unawaited(WearSync.camera(settings).catchError((_) {}));
    _tick ??= Timer.periodic(const Duration(seconds: 20), (_) {
      _redraw();
      checkCrying().catchError((_) {});
    });
    _sync ??= Timer.periodic(const Duration(minutes: 1), (_) {
      refresh();
      checkWatch().catchError((_) {});
    });
    notifyListeners();
  }

  /// Map voor de lokale Atomic-store van het gezin op deze telefoon. Elk
  /// gezin (aangemaakt of via een uitnodiging) krijgt een eigen, verse map.
  Future<String> dataDir() async =>
      '${(await getApplicationSupportDirectory()).path}/${settings.familyDir ?? 'atomic'}';

  Future<String> _newDataDir() async {
    settings.familyDir = 'gezin-${nowMs()}';
    return dataDir();
  }

  /// Een uitnodiging die bij de vorige start binnenkwam terwijl deze telefoon
  /// al in een gezin zat: nu, met een schone lei, aannemen.
  Future<void> _acceptPending() async {
    final link = settings.pendingInvite;
    final name = settings.pendingName;
    if (link == null || name == null) return;
    settings
      ..pendingInvite = null
      ..pendingName = null;
    await settings.save();
    try {
      await acceptInvite(name, link);
    } catch (e) {
      error = 'Meedoen met het gezin mislukte: $e';
    }
  }

  /// Een `open` die nog loopt. Na een time-out wacht "Opnieuw proberen" op
  /// dezelfde poging: een tweede open zou botsen op de al geopende store.
  Future<BabyClient>? _opening;

  Future<void> connect() async {
    error = null;
    if (!settings.hasAtomic) {
      _client = BabyClient.demo(nowMs: nowMs());
      _redraw();
      return;
    }
    final opening = _opening ??= dataDir().then((dir) => BabyClient.open(
          dataDir: dir,
          configJson: settings.atomicConfigJson!,
          agentSecret: settings.agentSecret!,
          birthMs: settings.birthMs,
        ));
    final BabyClient c;
    try {
      c = await opening.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      rethrow;
    } catch (e) {
      _opening = null;
      throw 'Lokale opslag niet te openen: $e';
    }
    _opening = null;
    _client = c;
    unawaited(WearSync.keepSyncing().catchError((_) {}));
    unawaited(loadBaby());
    unawaited(_watchChanges(c));
    _redraw();
  }

  /// Ingelogd met een Atomic-account maar nog geen gezin gekozen: de
  /// identiteit van dat account, voor een nieuw gezin of een uitnodiging.
  String? accountSecret;

  /// Het adres van dat account, om te laten zien als wie je bent ingelogd.
  String? accountAddress;

  /// Toont het welkomscherm in plaats van de app.
  bool get welcome => phase == StartPhase.ready && !settings.hasAtomic && !settings.browsing;

  /// Toch eerst rondkijken met voorbeelddata, of terug naar het welkomscherm.
  Future<void> setBrowsing(bool on) async {
    settings.browsing = on;
    await settings.save();
    notifyListeners();
  }

  /// Een nieuw apparaat van een ouder die al in een gezin zit: zoekt met de
  /// sleutel de andere apparaten op en haalt het gezin daar vandaan.
  Future<void> restoreFamily(String secret) async {
    if (inFamily) throw 'Deze telefoon zit al in een gezin.';
    final c = await BabyClient.restoreFamily(
      dataDir: await _newDataDir(),
      agentSecret: secret,
      birthMs: settings.birthMs,
    );
    accountSecret = null;
    await _adopt(c);
  }

  /// Eerste telefoon van het gezin.
  Future<void> createFamily(String parentName, String babyName) async {
    final c = await BabyClient.createFamily(
      dataDir: await _newDataDir(),
      agentSecret: accountSecret,
      parentName: parentName,
      babyName: babyName,
      birthMs: settings.birthMs,
    );
    await _adopt(c);
  }

  /// Zit deze telefoon al in een echt gezin? Dan kan meedoen met een ander
  /// gezin pas na een herstart (de p2p-node hoort bij één store).
  bool get inFamily => settings.hasAtomic && connected;

  /// De andere ouder neemt de uitnodigingslink aan.
  Future<void> acceptInvite(String parentName, String link) async {
    if (inFamily) {
      settings
        ..pendingInvite = link
        ..pendingName = parentName
        ..atomicConfigJson = null
        ..agentSecret = null
        ..linkedWatch = null;
      await settings.save();
      throw const RestartNeeded();
    }
    final c = await BabyClient.acceptInvite(
      dataDir: await _newDataDir(),
      agentSecret: accountSecret,
      parentName: parentName,
      inviteLink: link,
      birthMs: settings.birthMs,
    );
    await _adopt(c);
  }

  Future<void> _adopt(BabyClient c) async {
    _client = c;
    accountSecret = null;
    settings.browsing = false;
    settings
      ..agentSecret = c.takeNewSecret() ?? settings.agentSecret
      ..atomicConfigJson = c.configJson();
    await settings.save();
    await sendToWatch();
    unawaited(WearSync.keepSyncing());
    unawaited(loadBaby());
    unawaited(_watchChanges(c));
    _redraw();
  }

  /// Uitnodigingslink voor de andere ouder (voor delen en in een QR-code).
  String? inviteLink() {
    try {
      return _client?.inviteLink();
    } catch (_) {
      return null;
    }
  }

  String? get nodeId => _client?.nodeId();

  /// Voor de gedeelde Atomic-instellingen.
  String? agentName() => _client?.agentName();
  String deviceName() => _client?.deviceName() ?? '';
  void setDeviceName(String name) => _client?.setDeviceName(name: name);
  void removePeer(String nodeId) => _client?.removePeer(nodeId: nodeId);
  List<String> livePeerIds() => _client?.livePeerIds() ?? const [];

  /// Agent, drive en apparaten voor het Atomic-scherm; null in demo.
  AtomicInfo? atomicInfo() => _client?.atomicInfo();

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
    unawaited(WearSync.camera(settings).catchError((_) {}));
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
    try {
      final d = dashboard = c.dashboard(nowMs: nowMs());
      unawaited(HomeWidget.update(d).catchError((_) {}));
    } catch (e) {
      error = '$e';
    }
    notifyListeners();
  }

  ChangeWatcher? _watcher;

  /// Ververst zodra de lokale store verandert, ook door een commit die live
  /// van de andere telefoon of het horloge binnenkomt. Zo staat een tik op
  /// het andere apparaat binnen een seconde hier.
  Future<void> _watchChanges(BabyClient c) async {
    final w = c.watchChanges();
    if (w == null) return;
    _watcher = w;
    while (identical(_watcher, w) && identical(_client, c)) {
      final bool changed;
      try {
        changed = await w.next(timeoutMs: 30000);
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 5));
        continue;
      }
      if (!changed || !identical(_client, c)) continue;
      // Een commit raakt vaak meerdere resources; even laten landen.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await refresh();
    }
  }

  /// Naam en geboortedatum van de baby, uit de gedeelde drive.
  BabyInfo? baby;

  /// Leest de baby uit de drive. Een geboortedatum die de andere ouder heeft
  /// ingevuld komt zo ook hier, en wordt lokaal bewaard voor het horloge.
  Future<void> loadBaby() async {
    final c = _client;
    if (c == null) return;
    final BabyInfo? info;
    try {
      info = await c.babyInfo();
    } catch (_) {
      return;
    }
    if (info == null) return;
    baby = info;
    final b = info.birthMs;
    if (b != null) c.setBirthMs(birthMs: b);
    if (b != null && b != settings.birthMs) {
      settings.birthMs = b;
      await settings.save();
    }
    notifyListeners();
  }

  /// Nieuwe naam en/of geboortedatum; synct naar de andere ouder.
  Future<void> setBaby({String? name, int? birthMs}) async {
    await _client?.setBaby(name: name, birthMs: birthMs);
    await loadBaby();
  }

  Future<void> refresh() async {
    try {
      await _client?.refresh();
      unawaited(loadBaby());
      error = null;
    } catch (e) {
      error = '$e';
    }
    _redraw();
  }

  Future<void> press(Button button) async {
    // Een tik op de widget bij een koude start: wacht tot de kern er is.
    if (_client == null && phase != StartPhase.failed) {
      await _ready.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    }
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

  /// Nieuwe tijden voor een entry. `endMs` alleen bij slaap.
  Future<bool> setTimes(String id, int startMs, int? endMs) async {
    try {
      await _client?.setTimes(id: id, startMs: startMs, endMs: endMs);
      error = null;
      return true;
    } catch (e) {
      error = 'Niet opgeslagen: $e';
      return false;
    } finally {
      _redraw();
    }
  }

  /// Net weggeswipet: meteen uit de lijst, nog voor de kern klaar is.
  final Set<String> hidden = {};

  /// De events zonder de net weggeswipete, nieuwste eerst.
  List<EventDto> get visibleEvents =>
      dashboard?.events.where((e) => !hidden.contains(e.id)).toList() ?? const [];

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

/// Meedoen met een ander gezin vraagt een herstart van de app.
class RestartNeeded implements Exception {
  const RestartNeeded();
  @override
  String toString() => 'Start Babywatch opnieuw om mee te doen met het nieuwe gezin.';
}
