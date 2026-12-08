import 'dart:async';
import 'dart:convert';

import 'package:atomic_store/atomic_store.dart';
import 'package:flutter/foundation.dart';

import '../state.dart';
import 'who.dart';

/// Eén meting: gewicht, lengte en/of hoofdomtrek op een moment. Opgeslagen
/// als entry in het groeilog van het gezin, met de veldnamen uit de
/// `babytracking`-ontologie (`weight-g`, `length-mm`,
/// `head-circumference-mm`), in hele grammen en millimeters.
@immutable
class Measurement {
  const Measurement({
    this.id = '',
    required this.atMs,
    this.weightG,
    this.lengthMm,
    this.headMm,
    this.note,
    this.extra = const {},
  });

  final String id;
  final int atMs;
  final int? weightG;
  final int? lengthMm;
  final int? headMm;
  final String? note;

  /// Wat Atomic en het apparaat erbij zetten (`a`, `c`, `d`, `dev`): blijft
  /// staan bij aanpassen en terugzetten.
  final Map<String, Object?> extra;

  static const kind = 'measurement';

  bool get isEmpty => weightG == null && lengthMm == null && headMm == null;

  /// De waarde in kg of cm, of `null` als die niet gemeten is.
  double? value(GrowthMeasure m) => switch (m) {
        GrowthMeasure.weight => weightG == null ? null : weightG! / 1000,
        GrowthMeasure.length => lengthMm == null ? null : lengthMm! / 10,
        GrowthMeasure.head => headMm == null ? null : headMm! / 10,
      };

  /// Wat een chatweergave (zoals de Atomic-browser) als tekst toont.
  String get text => [
        if (value(GrowthMeasure.weight) case final v?) 'Gewicht ${formatNumber(v, 2)} kg',
        if (value(GrowthMeasure.length) case final v?) 'Lengte ${formatNumber(v, 1)} cm',
        if (value(GrowthMeasure.head) case final v?) 'Hoofdomtrek ${formatNumber(v, 1)} cm',
      ].join(', ');

  Map<String, Object?> toFields() => {
        ...extra,
        't': text,
        'kind': kind,
        'start': atMs,
        'weight-g': ?weightG,
        'length-mm': ?lengthMm,
        'head-circumference-mm': ?headMm,
        if (note != null && note!.isNotEmpty) 'note': note,
      };

  static Measurement? fromFields(Map<String, Object?> o) {
    if (o['kind'] != kind) return null;
    final at = o['start'];
    if (at is! num) return null;
    int? n(String k) => switch (o[k]) { num v => v.round(), _ => null };
    final m = Measurement(
      id: o['id'] as String? ?? '',
      atMs: at.toInt(),
      weightG: n('weight-g'),
      lengthMm: n('length-mm'),
      headMm: n('head-circumference-mm'),
      note: o['note'] as String?,
      extra: {
        for (final k in const ['a', 'c', 'd', 'dev'])
          if (o[k] != null) k: o[k],
      },
    );
    return m.isEmpty ? null : m;
  }
}

/// Een getal met komma en hoogstens [digits] decimalen, zonder nullen achteraan.
String formatNumber(double v, int digits) {
  var s = v.toStringAsFixed(digits);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s.replaceAll('.', ',');
}

/// De groeimetingen van de baby en het geslacht (voor de juiste
/// WHO-curves). Staat in een eigen log in de gezinsdrive, zodat het net als
/// de rest peer-to-peer synct naar de andere ouder, maar los van het log met
/// voedingen en slaapjes (dat alleen de nieuwste paar honderd leest).
///
/// Zonder gezin (voorbeelddata) blijft alles in het geheugen.
class GrowthStore extends ChangeNotifier {
  GrowthStore(this.state) {
    state.addListener(_onState);
    unawaited(load());
  }

  final BabyState state;

  List<Measurement> measurements = const [];
  BabySex? sex;
  String? error;
  bool loaded = false;

  /// Naam van de resource die het log draagt, onder de gezinsdrive.
  static const logName = 'Babywatch-groei';
  static const _page = 'metingen';
  static const _babyPage = 'baby';
  static const _sexKey = 'geslacht';

  Timer? _debounce;
  bool _disposed = false;
  String? _log;
  Future<void>? _loading;
  bool _loadAgain = false;

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    state.removeListener(_onState);
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// BabyState meldt elke wijziging in de store (ook van de andere ouder):
  /// lees dan opnieuw, maar niet bij elke tik van de klok meteen.
  void _onState() {
    if (state.family == null) return;
    _debounce ??= Timer(const Duration(seconds: 2), () {
      _debounce = null;
      unawaited(load());
    });
  }

  /// Alle resources die het groeilog dragen. Normaal één; twee als beide
  /// ouders tegelijk de eerste meting deden voor ze gesynct waren. Dan lezen
  /// we beide en schrijven we in de eerste.
  Future<List<String>> _logs(String drive) async {
    final f = state.family!;
    final backend = f.node.store.backend;
    final out = <String>[];
    for (final s in await backend.childSubjects(drive)) {
      try {
        final r = await backend.getResource(s);
        final name = r.props[Props.name];
        if (name is StringValue && name.value == logName) out.add(s);
      } catch (_) {}
    }
    out.sort();
    return out;
  }

  Future<String> _ensureLog() async {
    final known = _log;
    if (known != null) return known;
    final f = state.family!;
    final drive = state.familyDrive;
    if (drive == null) throw 'Geen gezinsdrive.';
    final found = await _logs(drive);
    if (found.isNotEmpty) return _log = found.first;
    return _log = await f.node.store.backend.createResource({
      Props.name: StringValue(logName),
      Props.parent: LinkValue(drive),
      'https://atomicdata.dev/properties/description': MarkdownValue(
          'Groeimetingen (gewicht, lengte, hoofdomtrek) van de baby, door Babywatch.'),
    });
  }

  /// Leest de metingen opnieuw. Loopt er al een lezing, dan volgt er
  /// daarna precies één.
  Future<void> load() {
    if (_loading != null) {
      _loadAgain = true;
      return _loading!;
    }
    return _loading = _load().whenComplete(() {
      _loading = null;
      if (_loadAgain && !_disposed) {
        _loadAgain = false;
        unawaited(load());
      }
    });
  }

  Future<void> _load() async {
    final f = state.family;
    final drive = state.familyDrive;
    if (f == null || drive == null) {
      loaded = true;
      _notify();
      return;
    }
    try {
      final logs = await _logs(drive);
      if (logs.isNotEmpty) _log ??= logs.first;
      final byId = <String, Measurement>{};
      BabySex? sex;
      var sexAt = -1;
      for (final log in logs) {
        for (final e in await f.node.log.recent(log, limit: 5000)) {
          final m = Measurement.fromFields(e);
          if (m != null) byId[m.id] = m;
          if (e['kind'] == 'baby') {
            final c = (e['c'] as num?)?.toInt() ?? 0;
            final s = switch (e['sex']) {
              'female' => BabySex.female,
              'male' => BabySex.male,
              _ => null,
            };
            if (s != null && c >= sexAt) {
              sex = s;
              sexAt = c;
            }
          }
        }
      }
      measurements = byId.values.toList()..sort((a, b) => a.atMs.compareTo(b.atMs));
      this.sex = sex ?? this.sex;
      error = null;
    } catch (e) {
      error = 'Metingen lezen lukte niet: $e';
    }
    loaded = true;
    _notify();
  }

  int _localIds = 0;

  /// Een nieuwe meting, of een aangepaste als [m] een id heeft. Het scherm
  /// toont hem meteen; opslaan gebeurt erachteraan.
  Future<void> save(Measurement m) async {
    final f = state.family;
    final local = m.id.isEmpty
        ? Measurement(
            id: 'local-${_localIds++}',
            atMs: m.atMs,
            weightG: m.weightG,
            lengthMm: m.lengthMm,
            headMm: m.headMm,
            note: m.note)
        : m;
    measurements = [
      for (final x in measurements)
        if (x.id != local.id) x,
      local,
    ]..sort((a, b) => a.atMs.compareTo(b.atMs));
    _notify();
    if (f == null) return;
    try {
      if (m.id.isEmpty || m.id.startsWith('local-')) {
        final log = await _ensureLog();
        await f.appendEntry(log, _json(m.toFields()), _page, deviceKind: 'phone');
      } else {
        await f.putEntry(m.id, _json(m.toFields()));
      }
      await load();
    } catch (e) {
      error = 'Opslaan lukte niet: $e';
      _notify();
    }
  }

  /// Haalt een meting weg; [restore] zet hem terug (ongedaan maken).
  Future<void> remove(Measurement m) async {
    measurements = [for (final x in measurements) if (x.id != m.id) x];
    _notify();
    final f = state.family;
    if (f == null || m.id.startsWith('local-')) return;
    try {
      await f.removeEntry(m.id);
    } catch (e) {
      error = 'Verwijderen lukte niet: $e';
      _notify();
    }
  }

  Future<void> restore(Measurement m) async {
    final f = state.family;
    if (f == null || m.id.startsWith('local-')) {
      await save(m);
      return;
    }
    measurements = [...measurements, m]..sort((a, b) => a.atMs.compareTo(b.atMs));
    _notify();
    try {
      await f.putEntry(m.id, _json(m.toFields()));
      await load();
    } catch (e) {
      error = 'Terugzetten lukte niet: $e';
      _notify();
    }
  }

  Future<void> setSex(BabySex s) async {
    sex = s;
    _notify();
    final f = state.family;
    if (f == null) return;
    try {
      final log = await _ensureLog();
      await f.appendEntry(
          log,
          _json({
            't': s == BabySex.female ? 'Meisje' : 'Jongen',
            'kind': 'baby',
            'sex': s.name,
            // Nieuwste wint, ook als een ander apparaat het later aanpast.
            'c': nowMs(),
          }),
          _babyPage,
          key: _sexKey);
    } catch (e) {
      error = 'Opslaan lukte niet: $e';
      _notify();
    }
  }
}

String _json(Map<String, Object?> fields) => jsonEncode(fields);
