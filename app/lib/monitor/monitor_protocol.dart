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
  });

  final String name;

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
