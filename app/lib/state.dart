import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:atomic_sync_flutter/atomic_sync_flutter.dart' show ShareRole, Sharing;
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'package:material_ui/material_ui.dart';

import 'atomic/account_session.dart';
import 'atomic/background_sync.dart';
import 'atomic/family_store.dart';
import 'atomic/family_vault.dart';
import 'camera/cameras.dart';
import 'camera/cry_watch.dart';
import 'family/members.dart';
import 'family/origin.dart';
import 'feedback/reporter.dart';
import 'home_widget.dart';
import 'monitor/monitor_hub.dart';
import 'settings/settings.dart';
import 'settings/battery.dart';
import 'settings/wear_sync.dart';
import 'src/rust/api/babywatch.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Houdt het babymodel (Rust) en de Atomic-store (atomic_sync_flutter) vast en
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

  /// Huilt de baby volgens de huildetectie? `null`: onbekend of geen sensor.
  bool? crying;

  // ── Camera's ──

  /// De camera's van het gezin (zonder gezin: van dit toestel).
  List<CameraSpec> cameras = const [];

  /// De camera op het hoofdscherm en de watchface: de laatst gekozen.
  CameraSpec? get mainCamera {
    CameraSpec? best;
    for (final c in cameras) {
      if (best == null || c.mainAt > best.mainAt) best = c;
    }
    return best;
  }

  /// De hoofdcamera zoals dit toestel hem bereikt, of `null`.
  CameraSource? get mainSource {
    final c = mainCamera;
    return c == null ? null : sourceFor(c, settings.haLink);
  }

  CameraSource? sourceOf(CameraSpec c) => sourceFor(c, settings.haLink);

  static const _cameraPage = "camera's";
  String _camerasSig = '';

  /// Leest de camera's opnieuw; bij een wijziging gaan ze naar de
  /// telefoondienst en het horloge.
  Future<void> loadCameras({bool push = false}) async {
    unawaited(MonitorHub.of(this).load());
    final f = family;
    final drive = _model?.drive();
    var list = <CameraSpec>[];
    if (f != null && drive != null) {
      try {
        final byKey = <String, CameraSpec>{};
        for (final e in await f.node.log.recent(drive, limit: 100)) {
          final c = CameraSpec.fromFields(e);
          if (c != null) byKey[c.key] = c;
        }
        list = byKey.values.toList();
      } catch (_) {
        return;
      }
    } else {
      list = _localCameras();
    }
    if (list.isEmpty && settings.hasLegacyCamera) {
      // De HA-camera van vóór het overzicht wordt een camera van het gezin.
      final legacy = CameraSpec(
        name: settings.cameraEntity!.replaceFirst('camera.', '').replaceAll('_', ' '),
        kind: CameraKind.homeAssistant,
        entity: settings.cameraEntity,
        cryEntity: settings.cryEntity ?? _guessCry(settings.cameraEntity!),
        crop: settings.crop,
      );
      await saveCamera(legacy);
      settings.cameraEntity = null;
      await settings.save();
      return;
    }
    final sig = '${list.map((c) => c.toFields().toString()).join('|')}|${settings.haLink?.url}';
    if (sig == _camerasSig && !push) return;
    _camerasSig = sig;
    cameras = list;
    crying = null;
    _syncCryWatch();
    unawaited(checkCrying().catchError((_) {}));
    unawaited(sendToWatch().catchError((_) => false));
    notifyListeners();
  }

  /// `camera.kinderkamer_fluent` -> `binary_sensor.kinderkamer_baby_crying`,
  /// zoals de Reolink-integratie ze noemt.
  static String _guessCry(String camera) {
    final prefix = camera
        .replaceFirst('camera.', '')
        .replaceFirst(RegExp(r'_(fluent|clear|snapshots_fluent|snapshots_clear|sub|main|ext)$'), '');
    return 'binary_sensor.${prefix}_baby_crying';
  }

  List<CameraSpec> _localCameras() {
    final raw = settings.localCamerasJson;
    if (raw == null) return [];
    try {
      return [
        for (final e in jsonDecode(raw) as List<dynamic>)
          ?CameraSpec.fromFields((e as Map<String, dynamic>).cast<String, Object?>())
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveLocal(List<CameraSpec> list) async {
    settings.localCamerasJson = jsonEncode([
      for (final c in list) {...c.toFields(), 'id': 'local#${c.key}'}
    ]);
    await settings.save();
  }

  /// Voegt een camera toe of werkt hem bij (op sleutel: dezelfde camera
  /// twee keer toevoegen geeft één camera). De eerste wordt hoofdcamera.
  Future<void> saveCamera(CameraSpec spec) async {
    final same = cameras.where((c) => c.key == spec.key).firstOrNull;
    if (cameras.isEmpty && spec.mainAt == 0) spec = spec.copyWith(mainAt: nowMs());
    final f = family;
    final drive = _model?.drive();
    if (f != null && drive != null) {
      final id = spec.id ?? same?.id;
      if (id != null) {
        await f.node.log.put(id, spec.toFields());
      } else {
        await f.node.log.append(drive, spec.toFields(), page: _cameraPage, key: spec.key);
      }
    } else {
      await _saveLocal([
        for (final c in cameras)
          if (c.key != spec.key) c,
        spec,
      ]);
    }
    await loadCameras(push: true);
  }

  Future<void> removeCamera(CameraSpec spec) async {
    final f = family;
    final id = spec.id;
    if (f != null && id != null && !id.startsWith('local#')) {
      await f.node.log.remove(id);
    } else {
      await _saveLocal([for (final c in cameras) if (c.key != spec.key) c]);
    }
    await loadCameras(push: true);
  }

  Future<void> makeMain(CameraSpec spec) => saveCamera(spec.copyWith(mainAt: nowMs()));

  /// Home Assistant op dit toestel gekoppeld of losgekoppeld.
  Future<void> haChanged() => loadCameras(push: true);

  /// Rechtstreeks luisteren naar huilen bij de hoofdcamera (Reolink).
  ReolinkCryWatch? _cryWatch;

  void _syncCryWatch() {
    final main = mainCamera;
    final want = main != null && ReolinkCryWatch.supports(main) ? main : null;
    final cur = _cryWatch;
    if (cur != null && want != null && cur.spec.key == want.key && cur.spec.password == want.password) return;
    unawaited(cur?.stop());
    _cryWatch = null;
    if (want == null) return;
    _cryWatch = ReolinkCryWatch(want, (now) {
      crying = now;
      // Melding op de telefoon, trillen op het horloge, en vaker beeld.
      unawaited(WearSync.cry(now));
      notifyListeners();
    })
      ..start();
  }

  Future<void> checkCrying() async {
    // De Reolink meldt het zelf; niet ook nog via HA pollen.
    if (_cryWatch != null) return;
    final now = await mainSource?.crying();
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
      _explainRestart();
      if (!_ready.isCompleted) _ready.complete();
    } catch (e, stack) {
      debugPrint('start mislukt: $e');
      unawaited(Reporter.instance.captureError(e, stack));
      phase = StartPhase.failed;
      startError = e is TimeoutException ? 'Opstarten duurde te lang.' : '$e';
      notifyListeners();
      return;
    }
    unawaited(checkWatch().catchError((_) {}));
    unawaited(loadCameras(push: true).catchError((_) {}));
    _life ??= AppLifecycleListener(onStateChange: (_) => _onLifecycle());
    _startTimers();
    // Bij een start zonder scherm komt er geen overgang naar de achtergrond.
    if (_background) family?.setForeground(false);
    notifyListeners();
  }

  /// Staat Babywatch nu in beeld? Zonder scherm (de engine blijft op de
  /// achtergrond draaien, of startte zonder scherm na een herstart) niet.
  static bool get inView {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
  }

  AppLifecycleListener? _life;
  bool _background = false;

  /// Op de achtergrond doet de app zo weinig mogelijk: nieuwe data van het
  /// horloge of de andere telefoon komt toch binnen via [_watchChanges], en
  /// huilen via de camera-verbinding. Alleen de widget loopt elke minuut mee
  /// (de tellers tonen minuten), en eens per kwartier een controle.
  void _startTimers() {
    _tick?.cancel();
    _sync?.cancel();
    _background = !inView;
    if (_background) {
      _tick = Timer.periodic(const Duration(minutes: 1), (_) => _redraw());
      _sync = Timer.periodic(const Duration(minutes: 15), (_) {
        unawaited(backgroundSync?.run());
        refresh();
        checkWatch().catchError((_) {});
      });
    } else {
      _tick = Timer.periodic(const Duration(seconds: 20), (_) {
        _redraw();
        checkCrying().catchError((_) {});
      });
      _sync = Timer.periodic(const Duration(minutes: 1), (_) {
        // De andere telefoon heeft zijn verbinding misschien dicht.
        unawaited(backgroundSync?.run());
        refresh();
        checkWatch().catchError((_) {});
      });
    }
  }

  /// Android laat de app op de achtergrond niets doen (batterij op
  /// "Beperkt"): dan synct hij alleen als hij open is. Het hoofdscherm toont
  /// dan een melding met een knop naar de instelling.
  bool backgroundRestricted = false;

  Future<void> checkBackgroundRestricted() async {
    final r = await BatterySettings.restricted();
    if (r != backgroundRestricted) {
      backgroundRestricted = r;
      notifyListeners();
    }
  }

  /// Delen via atomic.place, en wanneer de rechtstreekse verbinding open is.
  /// Allebei `null` zonder gezin.
  FamilyVault? vault;
  BackgroundSync? backgroundSync;
  bool _peerNeeded = false;

  void _startSharing(FamilyStore f, String drive) {
    final v = vault = FamilyVault(f, drive, AccountSession(() => settings.agentSecret),
        peerNeeded: () => _needsPeer, inView: () => inView);
    final sync = backgroundSync = BackgroundSync(v);
    v.onJoined = () => unawaited(sync.joined());
    // Opnieuw koppelen nodig: ook op het hoofdscherm tonen.
    v.addListener(notifyListeners);
    // Gaat de babyfoon uit, dan mag de verbinding weer dicht.
    _peerNeeded = _needsPeer;
    MonitorHub.of(this).addListener(() {
      if (_peerNeeded == _needsPeer) return;
      _peerNeeded = _needsPeer;
      unawaited(sync.run());
    });
    WearSync.onWake(() => unawaited(sync.wake()));
    if (settings.sharing) v.listen();
    sync.setInView(inView);
  }

  /// De babyfoon loopt over de rechtstreekse verbinding, en een horloge met
  /// een oudere versie kan de telefoon niet wekken.
  bool get _needsPeer {
    final hub = MonitorHub.of(this);
    return hub.own != null ||
        hub.listeners.isNotEmpty ||
        (settings.linkedWatch != null && !(watch.report?.wakes ?? false));
  }

  /// Delen via atomic.place aan of uit op deze telefoon.
  Future<void> setSharing(bool on) async {
    final v = vault;
    if (v == null) return;
    await (on ? v.join() : v.leave());
    settings.sharing = on;
    await settings.save();
    notifyListeners();
  }

  /// De apparaten van het gezin die zich meldden.
  List<FamilyDevice> get familyDeviceList => _devices.values.toList();

  /// "Anja en Joep" voor deze agents, voor in een zin.
  String parentNames(Iterable<String> agents) {
    final names = [
      for (final a in agents)
        switch (members.where((m) => hasAgent([m.agent], a)).firstOrNull?.name ?? '') {
          '' => 'een andere ouder',
          final name => name,
        },
    ];
    if (names.length < 2) return names.firstOrNull ?? '';
    return '${names.take(names.length - 1).join(', ')} en ${names.last}';
  }

  /// Weer in beeld: meteen alles bijwerken en terug naar het snelle ritme.
  void _onLifecycle() {
    if (_background == !inView) return;
    _startTimers();
    debugPrint('[babywatch] ${_background ? 'achtergrond: rustig aan' : 'in beeld: bijwerken'}');
    if (backgroundSync?.peerOpen ?? true) family?.setForeground(!_background);
    backgroundSync?.setInView(!_background);
    if (_background) return;
    unawaited(checkBackgroundRestricted());
    _redraw();
    unawaited(refresh());
    unawaited(checkWatch().catchError((_) {}));
    unawaited(checkCrying().catchError((_) {}));
    _cryWatch?.wake();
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
        dir: dir,
        secret: settings.agentSecret!,
        drive: model.drive()!,
        peers: _configPeers()));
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
    _startSharing(f, model.drive()!);
    _redraw();
    await refresh();
    unawaited(WearSync.keepSyncing().catchError((_) {}));
    unawaited(_watchChanges(f));
    unawaited(_migrate(f));
    unawaited(registerDevice().catchError((_) {}));
  }

  /// Ingelogd met een Atomic-account maar nog geen gezin gekozen: de
  /// identiteit van dat account, voor een nieuw gezin of een uitnodiging.
  String? accountSecret;

  /// Het adres van dat account, om te laten zien als wie je bent ingelogd.
  String? accountAddress;

  /// De privé drive van dat account, als het die meegaf. De sleutel zelf
  /// noemt hem niet, en zonder weet een vers apparaat niet waar te zoeken.
  String? accountDrive;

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
      drive: accountDrive,
      cancelled: () => _searchCancelled,
      // De keuzes blijven staan tijdens het zoeken: rustig een minuut
      // wachten tot een ander apparaat via relay en discovery opduikt.
      quiet: const Duration(minutes: 1),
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
    if (!inView) f.setForeground(false);
    _startSharing(f, _model!.drive()!);
    accountSecret = null;
    accountDrive = null;
    settings.browsing = false;
    settings
      ..agentSecret = f.secret ?? settings.agentSecret
      ..atomicConfigJson = config;
    await settings.save();
    await refresh();
    await sendToWatch();
    unawaited(WearSync.keepSyncing());
    unawaited(_watchChanges(f));
    unawaited(registerDevice().catchError((_) {}));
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
    // Het horloge meldt zijn node-ID: onthoud het, dan belt deze telefoon
    // het horloge ook zelf en zien we hier echt wanneer de sync lukte.
    final id = watch.report?.nodeId;
    final f = family;
    if (id != null && f != null && !f.node.peers.known.any((p) => _sameNode(p.nodeId, id))) {
      try {
        f.node.peers.add(id, 'Horloge');
      } catch (_) {}
    }
    // Het horloge hoort bij deze ouder: ook in de ledenlijst.
    if (id != null) unawaited(_registerNode(id, DeviceKind.watch).catchError((_) {}));
    if (settings.hasAtomic && watch.installed.isNotEmpty) {
      // Nieuw horloge, of iets veranderd dat het horloge moet weten (camera,
      // HA, adres van deze telefoon): de koppeling opnieuw sturen.
      final payload = await _watchPayload();
      if (!watch.installed.contains(settings.linkedWatch) ||
          (payload != null && _sig(payload) != settings.linkedWatchSig)) {
        await sendToWatch();
      }
    }
    notifyListeners();
  }

  static bool _sameNode(String a, String b) =>
      a.replaceFirst('did:ad:node:', '').toLowerCase() == b.replaceFirst('did:ad:node:', '').toLowerCase();

  /// Hoe de sync met het gekoppelde horloge er echt voor staat: live
  /// verbonden, of wanneer de laatste sync lukte. Uit wat deze telefoon zelf
  /// ziet en wat het horloge meldt. Null als er geen horloge gekoppeld is.
  WatchSync? get watchSync {
    if (settings.linkedWatch == null) return null;
    final report = watch.report;
    final id = report?.nodeId;
    final f = family;
    final peer = id == null
        ? null
        : f?.node.peers.known.where((p) => _sameNode(p.nodeId, id)).firstOrNull;
    final liveHere = id != null && (f?.node.peers.liveIds.any((l) => _sameNode(l, id)) ?? false);
    final times = [
      peer?.lastSynced?.millisecondsSinceEpoch ?? 0,
      report?.lastSyncedAt ?? 0,
      if (liveHere) DateTime.now().millisecondsSinceEpoch,
    ];
    final last = times.reduce((a, b) => a > b ? a : b);
    return WatchSync(
      live: liveHere,
      lastSynced: last > 0 ? DateTime.fromMillisecondsSinceEpoch(last) : null,
      reported: report != null,
      error: liveHere || (report?.live ?? false) ? null : report?.error.isNotEmpty == true ? report!.error : null,
    );
  }

  /// Node-ID's die in de gezinsconfig staan (bijvoorbeeld van de telefoon
  /// die de uitnodiging maakte).
  List<String> _configPeers() {
    final cfg = settings.atomicConfigJson;
    if (cfg == null) return const [];
    try {
      return ((jsonDecode(cfg) as Map<String, dynamic>)['peers'] as List? ?? []).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  /// De drive van het gezin waar dit apparaat in zit.
  String? get familyDrive {
    final cfg = settings.atomicConfigJson;
    if (cfg == null) return null;
    try {
      return (jsonDecode(cfg) as Map<String, dynamic>)['drive'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Korte, leesbare code van het gezin: op elk apparaat in hetzelfde gezin
  /// dezelfde. Zo zie je meteen of twee apparaten in hetzelfde gezin zitten.
  String? get familyCode {
    final d = familyDrive;
    if (d == null) return null;
    final chars = d.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    if (chars.length < 6) return chars.toUpperCase();
    final tail = chars.substring(chars.length - 6).toUpperCase();
    return '${tail.substring(0, 3)}-${tail.substring(3)}';
  }

  /// Andere apparaten in dit gezin die dit apparaat kent (telefoons,
  /// tablets, horloges), en hoeveel er nu live verbonden zijn.
  (int known, int live) get familyDevices {
    final peers = family?.node.peers;
    if (peers == null) return (0, 0);
    final known = peers.known;
    final live = peers.liveIds;
    final ids = {...known.map((p) => p.nodeId), ...live};
    return (ids.length, live.length);
  }

  /// Wie er in het gezin zitten, met hun apparaten.
  List<FamilyMember> members = const [];

  /// Apparaten in het gezin per node-ID, uit het log.
  Map<String, FamilyDevice> _devices = const {};
  String _membersSig = '';

  /// Leest leden (rechten op de drive) en apparaten (log) opnieuw.
  Future<void> loadMembers() async {
    final f = family;
    final drive = _model?.drive();
    if (f == null || drive == null) return;
    final devices = <String, FamilyDevice>{};
    for (final e in await f.node.log.recent(drive, limit: 300)) {
      final d = FamilyDevice.fromFields(e);
      if (d != null) devices[d.key] = d;
    }
    final writers = <String>[];
    final readers = <String>[];
    try {
      for (final a in await f.node.sharing.rights(drive)) {
        (a.role == ShareRole.write ? writers : readers).add(a.agent);
      }
    } catch (_) {}
    final list = familyMembers(
      writers: writers,
      readers: readers,
      devices: devices.values,
      publicAgent: Sharing.publicAgent,
    );
    final sig = [
      for (final m in list) '${m.agent}:${m.name}:${m.devices.map((d) => '${d.key}/${d.kind.name}/${d.seenAt}').join(',')}'
    ].join('|');
    _devices = devices;
    if (sig == _membersSig) return;
    _membersSig = sig;
    members = list;
    notifyListeners();
  }

  /// Wie elk event logde, wanneer en waarop, per entry-id.
  Map<String, EntryOrigin> _origins = const {};

  void _readOrigins(String entriesJson) {
    final out = <String, EntryOrigin>{};
    try {
      for (final e in jsonDecode(entriesJson) as List<dynamic>) {
        if (e is! Map<String, dynamic>) continue;
        final id = e['id'];
        if (id is String) out[id] = EntryOrigin.fromFields(e);
      }
    } catch (_) {}
    _origins = out;
  }

  EntryOrigin? originOf(String eventId) => _origins[eventId];

  /// Voornaam van wie [eventId] logde, voor subtiel in de lijst. Alleen als
  /// er meer dan één ouder is; anders zegt het niets.
  String? loggedByName(String eventId) {
    final agent = _origins[eventId]?.agent;
    if (agent == null || members.length < 2) return null;
    final name = members.where((m) => m.agent == agent).firstOrNull?.name ?? '';
    if (name.isEmpty) return null;
    return name.split(' ').first;
  }

  /// "Gelogd door Joep op de telefoon, vandaag 14:27", voor de details.
  String? originText(String eventId) {
    final o = _origins[eventId];
    if (o == null) return null;
    final me = family?.nodeId;
    return describeOrigin(o,
        members: members,
        isMe: isMe,
        isThisDevice: (id) => me != null && shortDeviceId(me) == id,
        now: DateTime.now());
  }

  /// Telefoon of tablet, naar de schermmaat.
  static DeviceKind get _ownKind {
    final views = PlatformDispatcher.instance.views;
    if (views.isEmpty) return DeviceKind.phone;
    final v = views.first;
    final side = v.physicalSize.shortestSide / v.devicePixelRatio;
    return side >= 600 ? DeviceKind.tablet : DeviceKind.phone;
  }

  /// Meldt dit apparaat in de ledenlijst van het gezin.
  Future<void> registerDevice() async {
    final id = family?.nodeId;
    if (id == null) return;
    await _registerNode(id, _ownKind);
  }

  /// Zet een apparaat van deze ouder in het log; hooguit eens per 6 uur
  /// opnieuw, of meteen als naam of soort veranderde.
  Future<void> _registerNode(String nodeId, DeviceKind kind) async {
    final f = family;
    final drive = _model?.drive();
    final agent = f?.agent;
    if (f == null || drive == null || agent == null) return;
    if (_devices.isEmpty) await loadMembers();
    var owner = '';
    try {
      owner = (await f.node.identity.profile()).name;
    } catch (_) {}
    final old = _devices[normalizeNode(nodeId)];
    final now = nowMs();
    if (old != null &&
        old.agent == agent &&
        old.kind == kind &&
        (owner.isEmpty || old.owner == owner) &&
        now - old.seenAt < const Duration(hours: 6).inMilliseconds) {
      return;
    }
    final d = FamilyDevice(
      nodeId: nodeId,
      agent: agent,
      owner: owner.isNotEmpty ? owner : old?.owner ?? '',
      kind: kind,
      seenAt: now,
    );
    if (old?.id != null) {
      await f.node.log.put(old!.id!, d.toFields());
    } else {
      await f.node.log.append(drive, d.toFields(), page: FamilyDevice.page, key: d.key);
    }
    await loadMembers();
  }

  /// Is [nodeId] dit apparaat?
  bool isThisDevice(String nodeId) {
    final me = family?.nodeId;
    return me != null && _sameNode(me, nodeId);
  }

  /// Is [agent] de ouder op dit apparaat?
  bool isMe(String agent) => family?.agent == agent;

  /// Hoe dit apparaat [nodeId] ziet: live, en wanneer de laatste sync lukte.
  ({bool live, DateTime? lastSynced}) deviceStatus(String nodeId) {
    final peers = family?.node.peers;
    if (peers == null) return (live: false, lastSynced: null);
    final live = peers.liveIds.any((l) => _sameNode(l, nodeId));
    final known = peers.known.where((p) => _sameNode(p.nodeId, nodeId)).firstOrNull;
    return (live: live, lastSynced: known?.lastSynced);
  }

  /// Het horloge krijgt dezelfde agent en synct met deze telefoon.
  Future<bool> sendToWatch() async {
    unawaited(WearSync.camera(settings, mainSource).catchError((_) {}));
    final payload = await _watchPayload();
    if (payload == null) return false;
    final ok = await WearSync.send(payload);
    if (ok && watch.installed.isNotEmpty) {
      settings
        ..linkedWatch = watch.installed.first
        ..linkedWatchSig = _sig(payload);
      await settings.save();
      notifyListeners();
    }
    return ok;
  }

  /// Wat het horloge krijgt, of null als dit toestel nog geen gezin heeft.
  Future<Map<String, Object?>?> _watchPayload() async {
    final id = nodeId;
    final cfg = settings.atomicConfigJson;
    if (id == null || cfg == null || !settings.hasAtomic) return null;
    final watchConfig = jsonDecode(cfg) as Map<String, dynamic>;
    watchConfig['peers'] = [id];
    return WearSync.args(settings, jsonEncode(watchConfig), mainSource);
  }

  static String _sig(Map<String, Object?> payload) =>
      sha1.convert(utf8.encode(jsonEncode(payload))).toString();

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
      backgroundSync?.changed();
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

  /// Leest de events opnieuw uit de lokale store. Loopt er al een lezing,
  /// dan volgt er daarna precies één: wijzigingen die snel na elkaar
  /// binnenkomen stapelen zo geen lezingen op elkaar.
  Future<void> refresh() {
    if (_refreshing != null) {
      _refreshAgain = true;
      return _refreshing!;
    }
    final run = _refreshLoop().whenComplete(() => _refreshing = null);
    return _refreshing = run;
  }

  Future<void>? _refreshing;
  bool _refreshAgain = false;

  /// Lezingen na elkaar die te lang duurden; na een geslaagde weer 0.
  int _slowReads = 0;
  int _lastHealthLog = 0;

  /// Herstart het proces omdat de opslag niet meer reageert. Onthoudt het
  /// moment, zodat de app na de herstart kan zeggen wat er gebeurde.
  Future<void> _restartStuck() async {
    final last = settings.stuckRestartAt ?? 0;
    // Niet in een lus: hooguit eens per tien minuten.
    if (nowMs() - last < const Duration(minutes: 10).inMilliseconds) return;
    debugPrint('[babywatch] opslag reageert niet ($_slowReads time-outs): proces opnieuw starten');
    settings.stuckRestartAt = nowMs();
    await settings.save();
    final visible = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    await WearSync.restartProcess(reopen: visible);
  }

  /// Na een herstart door vastgelopen opslag: een paar minuten uitleggen.
  String? _restartNote() {
    final at = settings.stuckRestartAt;
    if (at == null || nowMs() - at > const Duration(minutes: 3).inMilliseconds) return null;
    return 'Babywatch liep vast en is net opnieuw gestart. Alles is bewaard.';
  }

  void _explainRestart() => error ??= _restartNote();

  Future<void> _refreshLoop() async {
    do {
      _refreshAgain = false;
      await _refreshOnce();
    } while (_refreshAgain);
  }

  Future<void> _refreshOnce() async {
    final m = _model;
    final f = family;
    final subject = m?.baby();
    if (m != null && f != null && subject != null) {
      final watch = Stopwatch()..start();
      try {
        final entries = await f
            .recentEntries(subject)
            .timeout(const Duration(seconds: 20));
        // Eens per tien minuten een teken van leven in logcat, om te zien
        // tot wanneer de opslag nog reageerde.
        if (nowMs() - _lastHealthLog > 600000) {
          _lastHealthLog = nowMs();
          debugPrint('[babywatch] opslag ok: entries in ${watch.elapsedMilliseconds} ms');
        }
        if (watch.elapsedMilliseconds > 2000) {
          debugPrint('[babywatch] entries lezen duurde ${watch.elapsedMilliseconds} ms');
        }
        m.setEntries(entriesJson: entries);
        _nudgeWatchIfChanged(entries);
        _readOrigins(entries);
        unawaited(loadBaby());
        unawaited(loadCameras().catchError((_) {}));
        unawaited(loadMembers().catchError((_) {}));
        _slowReads = 0;
        error = _restartNote();
      } on TimeoutException {
        _slowReads++;
        debugPrint('[babywatch] entries lezen: time-out na ${watch.elapsedMilliseconds} ms ($_slowReads keer)');
        error = 'De gegevens op deze telefoon laden traag. Je ziet de laatste stand; '
            'tikken worden wel bewaard. Tik om opnieuw te proberen.';
        // Drie keer achter elkaar niets (ruim een minuut): de opslag zit vast,
        // en dat gaat binnen dit proces niet meer over. Opnieuw starten.
        if (_slowReads >= 3) unawaited(_restartStuck());
      } catch (e) {
        debugPrint('[babywatch] entries lezen mislukt: $e');
        error = 'Gegevens laden mislukt: ${readableError(e)}. Tik om opnieuw te proberen.';
      }
    }
    _redraw();
  }

  /// Vingerafdruk van de laatst gelezen entries, om het horloge alleen een
  /// seintje te geven als er echt iets veranderd is.
  int? _entriesSig;

  /// Het horloge houdt Iroh niet open (batterij) en synct pas na een seintje.
  /// Komt de wijziging van het horloge zelf, dan negeert het horloge het
  /// seintje (het heeft net gesynct).
  void _nudgeWatchIfChanged(String entries) {
    final sig = entries.hashCode;
    final before = _entriesSig;
    _entriesSig = sig;
    if (before == null || before == sig) return;
    unawaited(WearSync.nudge());
  }

  /// Eén tik op een slimme knop. Geeft een melding terug als de andere ouder
  /// hetzelfde net al meldde en er dus niets veranderde.
  Future<String?> press(Button button) async {
    // Een tik op de widget bij een koude start: wacht tot de kern er is.
    if (_model == null && phase != StartPhase.failed) {
      await _ready.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    }
    final m = _model;
    if (m == null || busy) return null;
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
      if (f != null && plan.create == null && plan.updateId == null) return _alreadyReported();
      final baby = m.baby();
      if (f != null && baby != null) {
        if (plan.create case final fields?) {
          final id = await f
              .appendEntry(baby, fields, plan.page, deviceKind: _ownKind.name)
              .timeout(const Duration(seconds: 10));
          m.created(localId: plan.localId, subject: id);
        }
        if ((plan.updateId, plan.update) case (final id?, final fields?)) {
          await f.putEntry(id, fields).timeout(const Duration(seconds: 10));
        }
      }
      error = null;
    } catch (e) {
      error = 'Niet opgeslagen: ${readableError(e)}';
      if (localId != null) m.forget(localId: localId);
      unawaited(refresh());
    } finally {
      busy = false;
      _redraw();
    }
    return null;
  }

  String _alreadyReported() {
    final sleeps = dashboard?.events.where((e) => e.kind == 'sleep') ?? const <EventDto>[];
    final last = sleeps.firstOrNull;
    if (last == null) return 'Dit was al gemeld.';
    final end = last.endMs;
    final t = DateTime.fromMillisecondsSinceEpoch(end ?? last.startMs);
    final at = '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
    return end == null
        ? 'Was om $at al slapend gemeld. Toch wakker? Tik nog een keer.'
        : 'Was om $at al wakker gemeld. Slaapt je baby weer? Tik nog een keer.';
  }

  /// Nieuwe tijden voor een entry. `endMs` alleen bij slaap; zonder eind
  /// loopt de slaap nog.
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
      error = 'Niet opgeslagen: ${readableError(e)}';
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
      error = 'Niet verwijderd: ${readableError(e)}';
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
      error = 'Niet teruggezet: ${readableError(e)}';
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
    unawaited(_cryWatch?.stop());
    backgroundSync?.dispose();
    _tick?.cancel();
    _sync?.cancel();
    super.dispose();
  }
}

/// Meedoen met een ander gezin vraagt een herstart van de app.
/// Een fout in gewone taal, zonder Dart-namen of tijden met microseconden.
String readableError(Object e) {
  if (e is TimeoutException) return 'het duurde te lang';
  final t = '$e'
      .replaceFirst(RegExp(r'^(Exception|StateError|Bad state|StoreException[^:]*): ?'), '')
      .trim();
  return t.isEmpty ? 'onbekende fout' : t;
}

class RestartNeeded implements Exception {
  const RestartNeeded();
  @override
  String toString() => 'Start Babywatch opnieuw om mee te doen met het nieuwe gezin.';
}

/// De echte syncstatus van het horloge.
class WatchSync {
  const WatchSync({required this.live, required this.lastSynced, required this.reported, this.error});

  /// Waarom het horloge de telefoon niet bereikt, zoals het horloge het meldt.
  final String? error;

  /// Nu live verbonden met deze telefoon.
  final bool live;

  /// Laatste geslaagde sync, volgens telefoon of horloge.
  final DateTime? lastSynced;

  /// Het horloge heeft zelf al iets gemeld (nieuwe horloge-app).
  final bool reported;

  /// Live, of minder dan een kwartier geleden gesynct.
  bool get ok =>
      live || (lastSynced != null && DateTime.now().difference(lastSynced!) < const Duration(minutes: 15));

  /// Korte status voor op het scherm.
  String get label {
    if (live) return 'Live verbonden';
    final t = lastSynced;
    final why = error == null ? '' : ' ($error)';
    if (t != null) return 'Niet verbonden, laatst gesynct ${ago(t)}$why';
    if (reported) return 'Nog nooit gesynct$why';
    return 'Nog geen syncstatus van het horloge';
  }

  static String ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'zojuist';
    if (d.inHours < 1) return '${d.inMinutes} min geleden';
    if (d.inDays < 1) return '${d.inHours} uur geleden';
    return '${d.inDays} dagen geleden';
  }
}
