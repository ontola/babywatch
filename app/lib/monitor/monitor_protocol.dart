import 'dart:convert';
import 'dart:typed_data';

import 'sound_detector.dart';

/// Het kanaal van de babyfoon op de app-streams van Atomic (Iroh).
///
/// - Datagram: `[1][volgnummer u16 BE][160 bytes µ-law]`, één per 20 ms,
///   alleen naar luisteraars die geluid willen.
/// - Berichten (JSON) van de luisteraar: `{"listen": true|false}`.
/// - Berichten van de babyfoon, elke seconde: een [Heartbeat].
const monitorChannel = 'babywatch/monitor/1';

const _audioVersion = 1;

Uint8List encodeAudio(int seq, Uint8List ulaw) {
  final out = Uint8List(3 + ulaw.length);
  out[0] = _audioVersion;
  out[1] = (seq >> 8) & 0xff;
  out[2] = seq & 0xff;
  out.setRange(3, out.length, ulaw);
  return out;
}

/// Volgnummer en geluid, of null voor een ander formaat.
(int, Uint8List)? decodeAudio(List<int> data) {
  if (data.length < 4 || data[0] != _audioVersion) return null;
  final bytes = data is Uint8List ? data : Uint8List.fromList(data);
  return ((bytes[1] << 8) | bytes[2], Uint8List.sublistView(bytes, 3));
}

/// Wat de babyfoon elke seconde meldt.
class Heartbeat {
  const Heartbeat({
    required this.name,
    required this.level,
    required this.floor,
    required this.state,
    required this.since,
    this.battery,
    this.charging,
    this.listeners = 0,
    this.micError,
    this.history,
  });

  final String name;

  /// Huilen en geluid per kwartier, de afgelopen 12 uur, voor de stipjes.
  final SoundHistory? history;

  /// Niveau van de laatste seconde en de ruisvloer, in dBFS.
  final double level;
  final double floor;
  final SoundState state;

  /// Sinds wanneer [state] geldt (ms sinds epoch, klok van de babyfoon).
  final int since;
  final int? battery;
  final bool? charging;
  final int listeners;

  /// Waarom de microfoon niet werkt, als hij niet werkt.
  final String? micError;

  List<int> encode() => utf8.encode(jsonEncode({
        't': 'hb',
        'name': name,
        'level': double.parse(level.toStringAsFixed(1)),
        'floor': double.parse(floor.toStringAsFixed(1)),
        'state': state.name,
        'since': since,
        'battery': ?battery,
        'charging': ?charging,
        'listeners': listeners,
        'mic': ?micError,
        'hist': ?history?.toJson(),
      }));

  static Heartbeat? decode(List<int> data) {
    try {
      final m = jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
      if (m['t'] != 'hb') return null;
      return Heartbeat(
        name: m['name'] as String? ?? 'Babyfoon',
        level: (m['level'] as num?)?.toDouble() ?? -96,
        floor: (m['floor'] as num?)?.toDouble() ?? -60,
        state: SoundState.parse(m['state'] as String?),
        since: (m['since'] as num?)?.toInt() ?? 0,
        battery: (m['battery'] as num?)?.toInt(),
        charging: m['charging'] as bool?,
        listeners: (m['listeners'] as num?)?.toInt() ?? 0,
        micError: m['mic'] as String?,
        history: SoundHistory.fromJson(m['hist']),
      );
    } catch (_) {
      return null;
    }
  }
}

List<int> encodeListen(bool on) => utf8.encode(jsonEncode({'listen': on}));

bool? decodeListen(List<int> data) {
  try {
    final m = jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
    return m['listen'] as bool?;
  } catch (_) {
    return null;
  }
}

/// Een babyfoon van het gezin: een log-entry onder de drive, net als de
/// camera's. Staat [active] uit, dan is hij gestopt.
class MonitorSpec {
  const MonitorSpec({
    this.id,
    required this.node,
    required this.name,
    required this.active,
    required this.at,
  });

  static const entryKind = 'monitor';

  final String? id;

  /// Iroh node-ID van de babyfoon: daar bellen de luisteraars naartoe.
  final String node;
  final String name;
  final bool active;

  /// Wanneer hij aan- of uitging.
  final int at;

  String get key => 'monitor-$node';

  Map<String, Object?> toFields() => {
        'kind': entryKind,
        'node': node,
        'name': name,
        'active': active,
        'at': at,
      };

  static MonitorSpec? fromFields(Map<String, Object?> f) {
    if (f['kind'] != entryKind) return null;
    final node = f['node'];
    if (node is! String || node.isEmpty) return null;
    return MonitorSpec(
      id: f['id'] as String?,
      node: node,
      name: (f['name'] as String?) ?? 'Babyfoon',
      active: f['active'] == true,
      at: (f['at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Hoe lang er per kwartier gehuild en geluid gemaakt is, bijgehouden door de
/// babyfoon en meegestuurd in de hartslag. Kwartieren tellen vanaf epoch.
class SoundHistory {
  SoundHistory();

  static const slotMs = 15 * 60 * 1000;
  static const slots = 48;

  /// kwartier -> (seconden huilen, seconden geluid)
  final Map<int, (double, double)> _bySlot = {};

  static int slotOf(int ms) => ms ~/ slotMs;

  void add(SoundState state, int fromMs, int toMs) {
    if (toMs <= fromMs || state == SoundState.quiet) return;
    // Een gat van meer dan een minuut (scherm uit, app gepauzeerd) niet meetellen.
    if (toMs - fromMs > 60000) return;
    final slot = slotOf(toMs);
    final secs = (toMs - fromMs) / 1000;
    final (c, n) = _bySlot[slot] ?? (0.0, 0.0);
    _bySlot[slot] = state == SoundState.crying ? (c + secs, n) : (c, n + secs);
    _bySlot.removeWhere((k, _) => k <= slot - slots);
  }

  /// Waarden voor [DotStrip], van oud naar nieuw, eindigend bij [nowMs].
  List<double> values(int nowMs) {
    final last = slotOf(nowMs);
    return [
      for (var i = last - slots + 1; i <= last; i++)
        switch (_bySlot[i]) {
          // 3 minuten huilen of meer is een volle stip; alleen geluid een lichte.
          (final c, _) when c > 0 => (0.35 + c / 180).clamp(0.0, 1.0),
          (_, final n) when n > 0 => (0.12 + n / 1200).clamp(0.0, 0.3),
          _ => 0.0,
        },
    ];
  }

  Map<String, Object> toJson() => {
        for (final MapEntry(:key, :value) in _bySlot.entries)
          '$key': [value.$1.round(), value.$2.round()],
      };

  static SoundHistory? fromJson(Object? j) {
    if (j is! Map) return null;
    final h = SoundHistory();
    for (final MapEntry(:key, :value) in j.entries) {
      final slot = int.tryParse('$key');
      if (slot == null || value is! List || value.length < 2) continue;
      h._bySlot[slot] = ((value[0] as num).toDouble(), (value[1] as num).toDouble());
    }
    return h;
  }
}

/// De babyfoon wordt bewust uitgezet: geen alarm bij wie meeluistert.
List<int> encodeBye() => utf8.encode(jsonEncode({'t': 'bye'}));

bool isBye(List<int> data) {
  try {
    return (jsonDecode(utf8.decode(data)) as Map<String, dynamic>)['t'] == 'bye';
  } catch (_) {
    return false;
  }
}
