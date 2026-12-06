/// Wie er in het gezin zitten en met welke apparaten. Elk apparaat schrijft
/// zichzelf als entry in het log onder de gezinsdrive (pagina "apparaten"),
/// met zijn node-ID, de agent en naam van de ouder, en het soort apparaat.
/// Zo ziet elk apparaat het hele gezin, ook apparaten die het zelf nooit
/// rechtstreeks sprak.
library;

/// Soort apparaat, zoals het in de lijst staat.
enum DeviceKind {
  phone('Telefoon'),
  tablet('Tablet'),
  watch('Horloge');

  const DeviceKind(this.label);
  final String label;

  static DeviceKind parse(Object? v) =>
      DeviceKind.values.where((k) => k.name == v).firstOrNull ?? DeviceKind.phone;
}

/// Eén apparaat in het gezin, uit het log.
class FamilyDevice {
  const FamilyDevice({
    this.id,
    required this.nodeId,
    required this.agent,
    required this.owner,
    required this.kind,
    required this.seenAt,
  });

  static const entryKind = 'device';
  static const page = 'apparaten';

  /// Id van de entry in het log, als hij er al in staat.
  final String? id;
  final String nodeId;

  /// Agent (ouder) van wie dit apparaat is.
  final String agent;

  /// Naam van die ouder, zoals het apparaat hem kende.
  final String owner;
  final DeviceKind kind;

  /// Laatste keer dat het apparaat zich meldde.
  final int seenAt;

  /// Vaste sleutel: het node-ID, zodat elk apparaat één entry heeft.
  String get key => normalizeNode(nodeId);

  Map<String, Object?> toFields() => {
        't': '${kind.label} van $owner',
        'kind': entryKind,
        'node': nodeId,
        'agent': agent,
        'owner': owner,
        'dev': kind.name,
        'seen': seenAt,
      };

  static FamilyDevice? fromFields(Map<String, Object?> f) {
    if (f['kind'] != entryKind) return null;
    final node = f['node'];
    final agent = f['agent'];
    if (node is! String || node.isEmpty || agent is! String) return null;
    return FamilyDevice(
      id: f['id'] as String?,
      nodeId: node,
      agent: agent,
      owner: f['owner'] as String? ?? '',
      kind: DeviceKind.parse(f['dev']),
      seenAt: (f['seen'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Een ouder in het gezin met zijn apparaten.
class FamilyMember {
  const FamilyMember({
    required this.agent,
    required this.name,
    required this.canWrite,
    required this.devices,
  });

  final String agent;

  /// Leeg als geen van zijn apparaten zich al meldde.
  final String name;
  final bool canWrite;
  final List<FamilyDevice> devices;
}

String normalizeNode(String id) => id.replaceFirst('did:ad:node:', '').toLowerCase();

/// Hoeveel tekens van het node-ID een babyevent bewaart (`d`), gelijk aan
/// `DEVICE_ID_LEN` in de Rust-core.
const deviceIdLength = 16;

/// Het begin van een node-ID zoals een babyevent het bewaart.
String shortDeviceId(String nodeId) {
  final n = normalizeNode(nodeId);
  return n.length <= deviceIdLength ? n : n.substring(0, deviceIdLength);
}

/// Voegt de rechten op de drive en de apparaat-entries samen tot leden.
/// [writers] en [readers] komen uit de rechten van de drive; een agent met
/// apparaten maar zonder eigen recht (bijvoorbeeld de maker, die het via de
/// drive zelf heeft) telt ook mee.
List<FamilyMember> familyMembers({
  required Iterable<String> writers,
  required Iterable<String> readers,
  required Iterable<FamilyDevice> devices,
  required String publicAgent,
}) {
  final byAgent = <String, List<FamilyDevice>>{};
  for (final d in devices) {
    byAgent.putIfAbsent(d.agent, () => []).add(d);
  }
  final agents = <String>{
    ...writers.where((a) => a != publicAgent),
    ...readers.where((a) => a != publicAgent),
    ...byAgent.keys,
  };
  final out = <FamilyMember>[];
  for (final a in agents) {
    final ds = [...?byAgent[a]]..sort((x, y) => x.kind.index.compareTo(y.kind.index));
    // De naam die het meest recent gemeld is.
    final named = ds.where((d) => d.owner.isNotEmpty).toList()
      ..sort((x, y) => y.seenAt.compareTo(x.seenAt));
    out.add(FamilyMember(
      agent: a,
      name: named.firstOrNull?.owner ?? '',
      canWrite: writers.contains(a) || byAgent.containsKey(a),
      devices: ds,
    ));
  }
  out.sort((x, y) => x.name.toLowerCase().compareTo(y.name.toLowerCase()));
  return out;
}
