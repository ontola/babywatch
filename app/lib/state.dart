import 'dart:async';
import 'dart:convert';

import 'package:path_provider/path_provider.dart';

import 'package:material_ui/material_ui.dart';

import 'atomic/family_store.dart';
import 'camera/ha_connect.dart';
import 'home_widget.dart';
import 'settings/settings.dart';
import 'settings/wear_sync.dart';
import 'src/rust/api/babywatch.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Houdt het babymodel (Rust) en de Atomic-store (atomic_store_flutter) vast en
/// tikt elke 20 seconden, zodat de tellers ("2:10") meelopen. De data staat in
/// een lokale Atomic-store en synct peer-to-peer met de andere apparaten; elke
/// minuut lezen we hem opnieuw.
enum StartPhase { starting, ready, failed }

class BabyState extends ChangeNotifier {
  BabyState(this.settings);

  final Settings settings;
  BabyModel? _model;

  /// De Atomic-node van dit gezin; `null` in demo of tijdens het opstarten.
  FamilyStore? family;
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
      if (_model == null) await connect();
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
  Future<FamilyStore>? _opening;

  Future<void> connect() async {
    error = null;
    if (!settings.hasAtomic) {
      _model = BabyModel.demo(nowMs: nowMs());
      _redraw();
      return;
    }
    final model = BabyModel.open(
        configJson: settings.atomicConfigJson!, birthMs: settings.birthMs);
    final opening = _opening ??= dataDir().then((dir) => FamilyStore.open(
        dir: dir, secret: settings.agentSecret!, drive: model.drive()!));
    final FamilyStore f;
    try {
      f = await opening.timeout(const Duration(seconds: 20));
    } on TimeoutException {
      rethrow;
    } catch (e) {
      _opening = null;
      throw 'Lokale opslag niet te openen: $e';
    }
    _opening = null;
    _model = model;
    family = f;
    _redraw();
    await refresh();
    unawaited(WearSync.keepSyncing().catchError((_) {}));
    unawaited(_watchChanges(f));
    unawaited(_migrate(f));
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
  /// Gooit [SearchCancelled] als de ouder intussen iets anders koos.
  Future<void> restoreFamily(String secret) async {
    if (inFamily) throw 'Deze telefoon zit al in een gezin.';
    _searchCancelled = false;
    final (f, config) = await FamilyStore.restoreFamily(
      dir: await _accountDir(),
      secret: secret,
      cancelled: () => _searchCancelled,
    );
    await _adopt(f, config);
  }

  bool _searchCancelled = false;

  /// Stopt het zoeken naar een gezin (de ouder koos een nieuw gezin of een
  /// uitnodiging).
  void stopSearching() => _searchCancelled = true;

  /// De map van de node die bij het zoeken met het account al open ging:
  /// een nieuw gezin of uitnodiging gaat daarin verder.
  String? _searchDir;

  Future<String> _accountDir() async => _searchDir ??= await _newDataDir();

  /// Eerste telefoon van het gezin.
  Future<void> createFamily(String parentName, String babyName) async {
    stopSearching();
    final (f, config) = await FamilyStore.createFamily(
      dir: accountSecret != null ? await _accountDir() : await _newDataDir(),
      agentSecret: accountSecret,
      parentName: parentName,
      babyName: babyName,
      birthMs: settings.birthMs,
    );
    await _adopt(f, config);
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
    stopSearching();
    final (f, config) = await FamilyStore.acceptInvite(
      dir: accountSecret != null ? await _accountDir() : await _newDataDir(),
      agentSecret: accountSecret,
      parentName: parentName,
      link: link,
    );
    await _adopt(f, config);
  }

  Future<void> _adopt(FamilyStore f, String config) async {
    _model = BabyModel.open(configJson: config, birthMs: settings.birthMs);
    family = f;
    accountSecret = null;
    settings.browsing = false;
    settings
      ..agentSecret = f.secret ?? settings.agentSecret
      ..atomicConfigJson = config;
    await settings.save();
    await refresh();
    await sendToWatch();
    unawaited(WearSync.keepSyncing());
    unawaited(_watchChanges(f));
  }

  /// Uitnodigingslink voor de andere ouder (voor delen en in een QR-code).
  String? inviteLink() {
    final drive = _model?.drive();
    if (drive == null) return null;
    try {
      return family?.inviteLink(drive);
    } catch (_) {
      return null;
    }
  }

  String? get nodeId => family?.nodeId;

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
    final m = _model;
    if (m == null) return;
    try {
      final d = dashboard = m.dashboard(nowMs: nowMs());
      unawaited(HomeWidget.update(d).catchError((_) {}));
    } catch (e) {
      error = '$e';
    }
    notifyListeners();
  }

  /// Ververst zodra de lokale store verandert, ook door een commit die live
  /// van de andere telefoon of het horloge binnenkomt. Zo staat een tik op
  /// het andere apparaat binnen een seconde hier.
  Future<void> _watchChanges(FamilyStore f) async {
    while (identical(family, f)) {
      final bool changed;
      try {
        changed = await f.nextChange(const Duration(seconds: 30));
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 5));
        continue;
      }
      if (!changed || !identical(family, f)) continue;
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
    final m = _model;
    final f = family;
    final subject = m?.baby();
    if (m == null || f == null || subject == null) return;
    final BabyInfo? info;
    try {
      final json = await f.resourceJson(subject);
      info = json == null ? null : m.babyInfo(babyJson: json);
    } catch (_) {
      return;
    }
    if (info == null) return;
    baby = info;
    final b = info.birthMs;
    if (b != null) m.setBirthMs(birthMs: b);
    if (b != null && b != settings.birthMs) {
      settings.birthMs = b;
      await settings.save();
    }
    notifyListeners();
  }

  /// Nieuwe naam en/of geboortedatum; synct naar de andere ouder.
  Future<void> setBaby({String? name, int? birthMs}) async {
    final m = _model;
    if (m == null) return;
    if (birthMs != null) m.setBirthMs(birthMs: birthMs);
    final subject = m.baby();
    final f = family;
    if (subject != null && f != null) {
      await f
          .update(subject, m.babyProps(name: name, birthMs: birthMs))
          .timeout(const Duration(seconds: 5));
    }
    await loadBaby();
  }

  /// Leest de events opnieuw uit de lokale store.
  Future<void> refresh() async {
    final m = _model;
    final f = family;
    final subject = m?.baby();
    if (m != null && f != null && subject != null) {
      try {
        m.setEntries(
            entriesJson: await f
                .recentEntries(subject)
                .timeout(const Duration(seconds: 10)));
        unawaited(loadBaby());
        error = null;
      } catch (e) {
        error = '$e';
      }
    }
    _redraw();
  }

  Future<void> press(Button button) async {
    // Een tik op de widget bij een koude start: wacht tot de kern er is.
    if (_model == null && phase != StartPhase.failed) {
      await _ready.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    }
    final m = _model;
    if (m == null || busy) return;
    busy = true;
    notifyListeners();
    String? localId;
    try {
      // Het scherm ziet de tik meteen; daarna de lokale store, en de
      // live-sync brengt hem naar de andere apparaten.
      final plan = m.press(
          button: button, nowMs: nowMs(), utcOffsetMinutes: _utcOffset());
      localId = plan.localId;
      _redraw();
      final f = family;
      final baby = m.baby();
      if (f != null && baby != null) {
        if (plan.create case final fields?) {
          final id = await f
              .appendEntry(baby, fields, plan.page)
              .timeout(const Duration(seconds: 10));
          m.created(localId: plan.localId, subject: id);
        }
        if ((plan.updateId, plan.update) case (final id?, final fields?)) {
          await f.putEntry(id, fields).timeout(const Duration(seconds: 10));
        }
      }
      error = null;
    } catch (e) {
      error = 'Niet opgeslagen: $e';
      if (localId != null) m.forget(localId: localId);
      unawaited(refresh());
    } finally {
      busy = false;
      _redraw();
    }
  }

  /// Nieuwe tijden voor een entry. `endMs` alleen bij slaap.
  Future<bool> setTimes(String id, int startMs, int? endMs) async {
    final m = _model;
    if (m == null) return false;
    try {
      final fields = m.setTimes(id: id, startMs: startMs, endMs: endMs);
      _redraw();
      final f = family;
      if (f != null && fields != null) {
        await f.putEntry(id, fields).timeout(const Duration(seconds: 10));
      }
      error = null;
      return true;
    } catch (e) {
      error = 'Niet opgeslagen: $e';
      unawaited(refresh());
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
    final m = _model;
    if (m == null) return false;
    hidden.add(id);
    m.removeLocal(id: id);
    try {
      final f = family;
      if (f != null) {
        await f.removeEntry(id).timeout(const Duration(seconds: 10));
      }
      error = null;
      return true;
    } catch (e) {
      m.restoreLocal(id: id);
      error = 'Niet verwijderd: $e';
      return false;
    } finally {
      hidden.remove(id);
      _redraw();
    }
  }

  Future<void> restore(String id) async {
    final m = _model;
    if (m == null) return;
    final fields = m.restoreLocal(id: id);
    _redraw();
    final f = family;
    if (fields == null || f == null) return;
    try {
      // Terug onder hetzelfde id.
      await f.putEntry(id, fields).timeout(const Duration(seconds: 10));
      error = null;
    } catch (e) {
      error = 'Niet teruggezet: $e';
    }
    await refresh();
  }

  static int _utcOffset() => DateTime.now().timeZoneOffset.inMinutes;

  /// Oude events (van vóór het log, elk een eigen resource) één keer omzetten.
  Future<void> _migrate(FamilyStore f) async {
    final m = _model;
    final baby = m?.baby();
    if (m == null || baby == null) return;
    try {
      if (await f.migrateLegacyEvents(m, baby) > 0) await refresh();
    } catch (_) {
      // Volgende start opnieuw; de oude events blijven tot dan gewoon staan.
    }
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
