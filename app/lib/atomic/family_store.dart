import 'dart:async';
import 'dart:convert';

import 'package:atomic_sync/atomic_sync.dart';
import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../family/members.dart' show shortDeviceId;
import '../src/rust/api/babywatch.dart';

/// De Atomic-kant van Babywatch op deze telefoon: één [AtomicNode] uit
/// atomic_sync_flutter (lokale store, agent, peer-to-peer sync via Iroh,
/// uitnodigingen). De babylogica zit in [BabyModel]; deze klasse slaat op wat
/// die zegt en leest terug wat de store heeft.
class FamilyStore {
  FamilyStore._(this.node);

  final AtomicNode node;
  StoreBackend get _backend => node.store.backend;

  static const _deviceName = 'Telefoon';

  /// Eén keer per proces, voor [open].
  static Future<void> init() => AtomicFlutter.init();

  /// De node per map die in dit proces al open is. Iroh is één endpoint per
  /// proces: wie na het zoeken naar een gezin toch een nieuw gezin begint,
  /// werkt verder op dezelfde node in plaats van een tweede te openen.
  static final Map<String, Future<AtomicNode>> _nodes = {};

  static Future<AtomicNode> _node(String dir,
      {String? secret, String agentName = 'Ouder', String? drive}) async {
    final open = _nodes[dir] ??= AtomicFlutter.open(
        path: dir, agentSecret: secret, agentName: agentName, drive: drive);
    try {
      return await open;
    } catch (_) {
      _nodes.remove(dir);
      rethrow;
    }
  }

  /// Een gezin dat al op deze telefoon staat. Iroh start op de achtergrond:
  /// zonder netwerk opent de app gewoon met wat er lokaal staat.
  static Future<FamilyStore> open(
      {required String dir,
      required String secret,
      required String drive,
      List<String> peers = const []}) async {
    final node = await _node(dir, secret: secret, drive: drive);
    final store = FamilyStore._(node).._named();
    await store._settleOn(drive, peers);
    return store;
  }

  /// Maakt de gezinsdrive de actieve drive van de store, niet alleen van deze
  /// handle. Alleen de actieve drive (en de privé drive van het account)
  /// wordt via pkarr aangekondigd en doorzocht: een apparaat dat met een
  /// Atomic-account inlogde, stond anders alleen in de drive van dat account
  /// en vond de andere apparaten van het gezin niet rechtstreeks.
  /// Bekende apparaten uit de gezinsconfig worden ook onthouden, zodat Iroh
  /// ze zelf belt.
  Future<void> _settleOn(String drive, Iterable<String> peers) async {
    try {
      await node.drives.switchTo(drive);
      unawaited(_keepOnly(drive));
    } catch (_) {
      node.store.drive = drive;
    }
    final me = nodeId;
    for (final id in peers) {
      if (id.isEmpty || id == me) continue;
      if (node.peers.known.any((p) => p.nodeId == id)) continue;
      try {
        node.peers.add(id);
      } catch (_) {}
    }
  }

  /// Alleen het gezin (en de lijst met drives van deze ouder) op dit toestel.
  /// Anders komen alle Atomic-drives van het account mee, met hun bestanden:
  /// dat was op één telefoon 2 GB. Kopieën die er al staan gaan alleen hier
  /// weg, niet op andere toestellen of servers.
  Future<void> _keepOnly(String drive) async {
    try {
      final gone = await node.drives.keepOnly([drive]);
      if (gone.drives > 0 || gone.skipped.isNotEmpty) {
        debugPrint('Andere drives van dit toestel gehaald: ${gone.drives}, '
            '${gone.resources} onderdelen, ${gone.files} bestanden '
            '(${gone.fileKib ~/ 1024} MB); ${gone.skipped.length} gebleven');
      }
    } catch (e) {
      debugPrint('Andere drives weghalen mislukt: $e');
    }
  }

  /// Drives op dit toestel die niet bij het gezin horen en in geen enkele
  /// lijst van deze ouder staan. Die kunnen de laatste kopie zijn, dus
  /// [_keepOnly] laat ze staan en de ouder kiest zelf.
  Future<List<DriveInfo>> otherDrives() => node.drives.unlisted();

  /// Haalt [subjects] van dit toestel, nergens anders.
  Future<DroppedDrives> dropDrives(List<String> subjects) => node.drives.dropLocal(subjects);

  void _named() {
    if (node.peers.deviceName.isEmpty) node.peers.deviceName = _deviceName;
  }

  /// Eerste telefoon van het gezin: een nieuwe agent, een eigen drive die
  /// alleen het gezin kan lezen, de ontologie en de baby. Geeft de store en
  /// de gezinsconfig (JSON) terug; de secret staat in [secret].
  /// Met [agentSecret] (een Atomic-account) is dat de ouder, anders een
  /// nieuwe agent.
  static Future<(FamilyStore, String)> createFamily(
      {required String dir,
      String? agentSecret,
      required String parentName,
      required String babyName,
      int? birthMs}) async {
    final node = await _node(dir, secret: agentSecret, agentName: parentName);
    final store = FamilyStore._(node).._named();
    final config = await store._setUp(babyName, birthMs);
    return (store, config);
  }

  /// De andere ouder: een eigen agent, de uitnodiging inwisselen bij de
  /// telefoon die hem maakte en de drive binnenhalen. Geeft de store en de
  /// gezinsconfig (JSON) terug.
  static Future<(FamilyStore, String)> acceptInvite(
      {required String dir,
      String? agentSecret,
      required String parentName,
      required String link}) async {
    final invite = parseInvite(link: link);
    final node = await _node(dir, secret: agentSecret, agentName: parentName);
    final store = FamilyStore._(node).._named();
    await node.sharing.acceptInvite(
        Sharing.inviteUrl(null, invite.token, nodes: [invite.nodeId]));
    await store._settleOn(invite.drive, [invite.nodeId]);
    return (store, await store.discoverConfig(invite.drive));
  }

  /// Een nieuw apparaat van een ouder die al in een gezin zit: met alleen de
  /// sleutel. atomic_sync_flutter zoekt de andere apparaten van deze ouder
  /// via de privé drive en synct die; daarin staat welke drives deze ouder
  /// heeft (en, van oudere versies, een verwijzing naar het gezin). Lukt
  /// alleen als er een ander apparaat van deze ouder online is.
  ///
  /// Geeft op na [quiet] als er geen enkel ander apparaat opduikt, en na
  /// [timeout] als er wel een is maar het gezin niet binnenkomt. Stopt met
  /// [SearchCancelled] zodra [cancelled] true geeft.
  /// [drive] is de privé drive die het account los meegaf: een sleutel van
  /// atomic.place draagt die zelf niet.
  static Future<(FamilyStore, String)> restoreFamily(
      {required String dir,
      required String secret,
      String? drive,
      bool Function()? cancelled,
      Duration quiet = const Duration(seconds: 20),
      Duration timeout = const Duration(minutes: 2)}) async {
    final node = await _node(dir, secret: secret, drive: drive);
    final store = FamilyStore._(node).._named();
    // Een vers apparaat begint in de privé drive van de sleutel, of die van
    // het account. Zonder beide zoeken we alleen in de drives van de agent.
    final home = node.store.drive ?? drive;
    final started = DateTime.now();
    final until = started.add(timeout);
    var sawDevice = false;
    while (DateTime.now().isBefore(until)) {
      if (cancelled?.call() ?? false) throw const SearchCancelled();
      sawDevice |= node.peers.known.isNotEmpty || node.peers.liveIds.isNotEmpty;
      if (!sawDevice && DateTime.now().difference(started) > quiet) break;
      for (final drive in await store._familyCandidates(home)) {
        try {
          await node.peers.syncNow();
        } catch (_) {}
        try {
          final config = await store.discoverConfig(drive);
          await node.drives.switchTo(drive);
          node.store.drive = drive;
          unawaited(store._keepOnly(drive));
          return (store, config);
        } catch (_) {
          // Nog niet compleet binnen, of geen Babywatch-drive.
        }
      }
      await store.nextChange(const Duration(seconds: 2));
    }
    if (cancelled?.call() ?? false) throw const SearchCancelled();
    throw sawDevice
        ? 'Je andere apparaten zijn bereikbaar, maar het gezin kwam niet binnen. '
            'Open Babywatch daar en probeer het opnieuw.'
        : 'Geen ander apparaat van je gevonden. Open Babywatch op een telefoon '
            'waar je al in het gezin zit en probeer het opnieuw.';
  }

  /// Drives die het gezin kunnen zijn: de verwijzing die oudere versies in
  /// de privé drive zetten eerst, dan de drives van deze ouder.
  Future<List<String>> _familyCandidates(String? home) async {
    var drives = const <String>[];
    try {
      drives = [for (final d in await node.drives.list()) d.subject];
    } catch (_) {}
    final out = <String>[];
    // Een geplakte sleutel van atomic.place noemt zijn privé drive niet: dan
    // kan de verwijzing in elke drive van deze ouder staan.
    for (final parent in home != null ? [home] : drives) {
      for (final r in await childrenJson(parent)) {
        final o = jsonDecode(r) as Map<String, dynamic>;
        final url = o[_bookmarkUrl];
        if (o[Props.name] == _familyPointer && url is String) out.add(url);
      }
    }
    for (final d in drives) {
      if (d != home && !out.contains(d)) out.add(d);
    }
    return out;
  }

  static const _familyPointer = 'Babywatch-gezin';
  static const _bookmarkUrl = 'https://atomicdata.dev/property/url';

  /// De agent-secret van deze ouder, voor de veilige opslag en het horloge.
  String? get secret => node.identity.secret;

  /// Subject van de agent van deze ouder.
  String? get agent => node.identity.subject;

  /// Het Iroh node-ID van deze telefoon, voor het horloge en uitnodigingen.
  String? get nodeId => node.peers.nodeId;

  int get livePeerCount => node.peers.liveIds.length;

  /// Uitnodigingslink voor de andere ouder: schrijfrechten op de drive, een
  /// week geldig, en het node-ID van deze telefoon om hem in te wisselen.
  String? inviteLink(String drive) {
    final id = nodeId;
    if (id == null) return null;
    final token = node.sharing.inviteToken(drive,
        role: ShareRole.write,
        expiresAt: DateTime.now().add(const Duration(days: 7)));
    return babywatchInviteLink(token: token, nodeId: id, drive: drive);
  }

  // ── Lezen en schrijven ──

  /// De kinderen van [parent] als JSON-AD met `@id`, voor [BabyModel].
  Future<List<String>> childrenJson(String parent, {int limit = 1000}) async {
    final subjects = await _backend.childSubjects(parent, limit: limit);
    final out = <String>[];
    for (final s in subjects) {
      final json = await resourceJson(s);
      if (json != null) out.add(json);
    }
    return out;
  }

  /// Eén resource als JSON-AD met `@id`, of `null` als hij er (nog) niet is.
  Future<String?> resourceJson(String subject) async {
    try {
      final snap = await _backend.getResource(subject);
      return jsonEncode(toJsonAd(snap.subject, snap.props));
    } on StoreException catch (e) {
      if (e.kind == StoreErrorKind.notFound) return null;
      rethrow;
    }
  }

  /// Maakt een resource en geeft het subject terug.
  Future<String> create(List<PropDto> props) =>
      _backend.createResource(toValues(props));

  Future<void> update(String subject, List<PropDto> props) =>
      _backend.saveChanges(subject, toValues(props), const []);

  // ── Het log van de baby: elk event is een entry, niet een resource ──

  /// De nieuwste entries van het log van [baby] als JSON-lijst, voor
  /// [BabyModel.setEntries].
  Future<String> recentEntries(String baby, {int limit = 300}) async =>
      jsonEncode(await node.log.recent(baby, limit: limit));

  /// Voegt een entry toe op dagpagina [page] en geeft het id terug. Atomic
  /// zet er de ouder (`a`) en het tijdstip (`c`) bij; [deviceKind] en het
  /// begin van het node-ID van deze telefoon (`dev`, `d`) zetten we zelf, zodat
  /// je later ziet waarop het gelogd is.
  Future<String> appendEntry(String baby, String fieldsJson, String page,
      {String? key, String? deviceKind}) {
    final fields = _fields(fieldsJson);
    final id = nodeId;
    if (id != null && id.isNotEmpty) fields['d'] ??= shortDeviceId(id);
    if (deviceKind != null) fields['dev'] ??= deviceKind;
    return node.log.append(baby, fields, page: page, key: key);
  }

  /// Vervangt de velden van entry [id]; zet ook een verwijderde terug.
  Future<void> putEntry(String id, String fieldsJson) =>
      node.log.put(id, _fields(fieldsJson));

  Future<void> removeEntry(String id) => node.log.remove(id);

  static Map<String, Object?> _fields(String json) =>
      (jsonDecode(json) as Map<String, dynamic>).cast<String, Object?>();

  /// Zet events van vóór het log (elk een eigen resource onder [baby]) om
  /// naar entries en vernietigt de oude resources. Twee telefoons die dit
  /// tegelijk doen maken dezelfde entries. Geeft het aantal omgezette events.
  Future<int> migrateLegacyEvents(BabyModel model, String baby) async {
    final old = model.legacyEvents(
        resources: await childrenJson(baby),
        utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes);
    for (final e in old) {
      await node.log.append(baby, _fields(e.fieldsJson), page: e.page, key: e.key);
      await _backend.destroyResource(e.subject);
    }
    return old.length;
  }

  /// Wacht op de volgende wijziging in de store: eigen tikken, maar ook
  /// commits die live van de andere telefoon of het horloge binnenkomen.
  /// `false` na [timeout] zonder wijziging.
  /// Hoeveel wijzigingen per resource sinds de laatste melding. Een app die
  /// zichzelf (of een ander apparaat) in een lus laat schrijven, valt zo
  /// direct op in logcat.
  final Map<String, int> _changeCounts = {};
  int _changeWindowStart = 0;

  void _countChange(String subject) {
    _changeCounts[subject] = (_changeCounts[subject] ?? 0) + 1;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_changeWindowStart == 0) _changeWindowStart = now;
    if (now - _changeWindowStart < 60000) return;
    final total = _changeCounts.values.fold(0, (a, b) => a + b);
    if (total > 30) {
      final top = _changeCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      debugPrint('[babywatch] $total wijzigingen in een minuut: '
          '${top.take(5).map((e) => '${e.key} x${e.value}').join(', ')}');
      final hot = top.first.key;
      unawaited(resourceJson(hot).then((j) {
        final t = j ?? 'null';
        for (var i = 0; i < t.length && i < 4000; i += 900) {
          debugPrint('[babywatch] $hot: ${t.substring(i, (i + 900).clamp(0, t.length))}');
        }
      }).catchError((Object e) => debugPrint('[babywatch] $hot lezen: $e')));
    }
    _changeCounts.clear();
    _changeWindowStart = now;
  }

  Future<bool> nextChange(Duration timeout) async {
    final e = await _backend.waitForStoreEvent(timeout);
    if (e.kind != ResourceEventKind.timeout) _countChange(e.subject);
    return e.kind != ResourceEventKind.timeout;
  }

  /// Synct nu met alle bekende en verbonden apparaten.
  /// De app komt in beeld of gaat weg. In beeld: meteen opnieuw zoeken (de
  /// wachttijd na een mislukte poging telt niet) en alles ophalen, zodat je
  /// binnen een paar seconden de laatste stand ziet, ook als Android de app
  /// op de achtergrond niets laat doen.
  void setForeground(bool inView) {
    try {
      node.peers.setForeground(inView);
      if (inView) {
        node.peers.searchAgain();
        // Even wachten tot de server en de andere toestellen er weer zijn.
        for (final d in const [Duration(seconds: 2), Duration(seconds: 6)]) {
          Future.delayed(d, syncNow);
        }
      }
    } catch (_) {}
  }

  /// Verbindt op de achtergrond met gezinsleden die nu niet verbonden zijn.
  /// Geeft terug of iedereen er dan is.
  /// Daar zoekt de library zelf niet, dus zonder dit mist de andere ouder na
  /// een herstart door Android alles tot iemand de app opent.
  Future<bool> reconnectMissing() async {
    try {
      if (node.peers.known.every((p) => p.live)) return true;
      debugPrint('[babywatch] achtergrond: verbinden met het gezin');
      await syncNow();
      return node.peers.known.every((p) => p.live);
    } catch (_) {
      return false;
    }
  }

  Future<void> syncNow() async {
    try {
      await node.peers.syncNow();
    } catch (_) {}
  }

  // ── Gezin ──

  /// Leest de config (ontologie en baby) uit een gesynchroniseerde drive.
  Future<String> discoverConfig(String drive) async {
    final top = await childrenJson(drive);
    final all = [...top];
    for (final r in top) {
      final o = jsonDecode(r) as Map<String, dynamic>;
      if (_links(o[Props.isA]).contains(_ontologyClass)) {
        all.addAll(await childrenJson(o['@id'] as String));
      }
    }
    return discoverConfig_(drive, all);
  }

  static const _ontologyClass = 'https://atomicdata.dev/class/ontology';
  static const _property = 'https://atomicdata.dev/classes/Property';
  static const _class = 'https://atomicdata.dev/classes/Class';
  static const _shortname = 'https://atomicdata.dev/properties/shortname';
  static const _description = 'https://atomicdata.dev/properties/description';
  static const _datatype = 'https://atomicdata.dev/properties/datatype';
  static const _requires = 'https://atomicdata.dev/properties/requires';
  static const _recommends = 'https://atomicdata.dev/properties/recommends';
  static const _properties = 'https://atomicdata.dev/properties/properties';
  static const _classes = 'https://atomicdata.dev/properties/classes';
  static const _read = 'https://atomicdata.dev/properties/read';

  Future<String> _setUp(String babyName, int? birthMs) async {
    final me = agent;
    if (me == null) throw StateError('Geen agent op deze telefoon.');
    final drive = (await node.store.createDrive('Babywatch $babyName')).subject;
    // Alleen deze ouder mag lezen, niet iedereen (de standaard).
    await _backend.saveChanges(
        drive,
        {
          _read: ArrayValue([LinkValue(me)])
        },
        const []);
    await node.drives.switchTo(drive);
    node.store.drive = drive;
    unawaited(_keepOnly(drive));

    final plan = ontologyPlan();
    final ontology = await _backend.createResource({
      Props.isA: ArrayValue([LinkValue(_ontologyClass)]),
      Props.parent: LinkValue(drive),
      _shortname: StringValue(plan.shortname),
      _description: MarkdownValue(plan.description),
    });
    final properties = <String, String>{};
    for (final p in plan.properties) {
      properties[p.shortname] = await _backend.createResource({
        Props.isA: ArrayValue([LinkValue(_property)]),
        Props.parent: LinkValue(ontology),
        _shortname: StringValue(p.shortname),
        _datatype: LinkValue(p.datatype),
        _description: MarkdownValue(p.description),
      });
    }
    ArrayValue resolve(List<String> names) => ArrayValue([
          for (final n in names)
            if ((properties[n] ?? builtinProperty(shortname: n)) case final s?)
              LinkValue(s)
        ]);
    final classes = <String, String>{};
    for (final c in plan.classes) {
      classes[c.shortname] = await _backend.createResource({
        Props.isA: ArrayValue([LinkValue(_class)]),
        Props.parent: LinkValue(ontology),
        _shortname: StringValue(c.shortname),
        _description: MarkdownValue(c.description),
        _requires: resolve(c.requires),
        _recommends: resolve(c.recommends),
      });
    }
    // Koppel alles aan de ontologie, zodat hij in de Atomic-browser leesbaar is.
    await _backend.saveChanges(
        ontology,
        {
          _properties:
              ArrayValue([for (final s in properties.values) LinkValue(s)]),
          _classes: ArrayValue([for (final s in classes.values) LinkValue(s)]),
        },
        const []);

    final baby = await _backend.createResource({
      Props.isA: ArrayValue([LinkValue(classes['baby']!)]),
      Props.parent: LinkValue(drive),
      Props.name: StringValue(babyName),
      if (birthMs != null && properties['birth-date'] != null)
        properties['birth-date']!: TimestampValue(birthMs),
    });
    return jsonEncode({
      'drive': drive,
      'baby': baby,
      'ontology': {
        'ontology': ontology,
        'properties': properties,
        'classes': classes,
      },
      'peers': <String>[],
    });
  }
}

/// Het zoeken naar een gezin is gestopt omdat de ouder iets anders koos.
class SearchCancelled implements Exception {
  const SearchCancelled();
}

// De Rust-functies onder een naam die niet botst met de methodes hierboven.
String discoverConfig_(String drive, List<String> resources) =>
    discoverConfig(drive: drive, resources: resources);
String babywatchInviteLink(
        {required String token,
        required String nodeId,
        required String drive}) =>
    inviteLink(token: token, nodeId: nodeId, drive: drive);

List<String> _links(Object? v) => switch (v) {
      List<dynamic> l => [for (final e in l) if (e is String) e],
      String s => [s],
      _ => const [],
    };

/// Een resource als JSON-AD-object: getallen, booleans, strings, en links
/// als subjects.
Map<String, Object?> toJsonAd(String subject, Map<String, Value> props) => {
      '@id': subject,
      for (final e in props.entries) e.key: ?_json(e.value),
    };

Object? _json(Value v) => switch (v) {
      StringValue(:final value) => value,
      MarkdownValue(:final value) => value,
      SlugValue(:final value) => value,
      DateValue(:final value) => value,
      UriValue(:final value) => value,
      LinkValue(:final subject) => subject,
      IntegerValue(:final value) => value,
      FloatValue(:final value) => value,
      TimestampValue(:final millis) => millis,
      BooleanValue(:final value) => value,
      ArrayValue(:final links) => links,
      JsonValue(:final json) => _decode(json),
      _ => null,
    };

Object? _decode(String json) {
  try {
    return jsonDecode(json);
  } catch (_) {
    return null;
  }
}

/// Wat [BabyModel] wil opslaan, als waarden voor de store.
Map<String, Value> toValues(List<PropDto> props) => {
      for (final p in props) p.property: _value(p),
    };

Value _value(PropDto p) {
  final v = jsonDecode(p.json);
  return switch (p.kind) {
    ValueKind.timestamp => TimestampValue((v as num).toInt()),
    ValueKind.integer => IntegerValue((v as num).toInt()),
    ValueKind.float => FloatValue((v as num).toDouble()),
    ValueKind.boolean => BooleanValue(v as bool),
    ValueKind.str => StringValue(v as String),
    ValueKind.markdown => MarkdownValue(v as String),
    ValueKind.url => LinkValue(v as String),
    ValueKind.urlArray =>
      ArrayValue([for (final s in v as List<dynamic>) LinkValue(s as String)]),
  };
}
