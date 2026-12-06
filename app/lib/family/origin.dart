/// Wie een babyevent logde, wanneer en op welk apparaat. Atomic zet de ouder
/// (`a`, agent) en het tijdstip (`c`, ms) bij elke entry; het apparaat (`d`,
/// begin van het node-ID, en `dev`, het soort) zet Babywatch er zelf bij,
/// sinds december 2026. Oudere entries hebben dat niet.
library;

import 'members.dart';

class EntryOrigin {
  const EntryOrigin({this.agent, this.createdMs, this.device, this.deviceKind});

  final String? agent;
  final int? createdMs;

  /// Begin van het node-ID ([shortDeviceId]).
  final String? device;
  final DeviceKind? deviceKind;

  static EntryOrigin fromFields(Map<String, Object?> f) => EntryOrigin(
        agent: f['a'] as String?,
        createdMs: (f['c'] as num?)?.toInt(),
        device: f['d'] as String?,
        deviceKind: f['dev'] is String
            ? DeviceKind.values.where((k) => k.name == f['dev']).firstOrNull
            : null,
      );

  bool get isEmpty => agent == null && createdMs == null && device == null;
}

/// Leesbare regel voor de details van een entry, bijvoorbeeld
/// "Gelogd door Joep op het horloge, vandaag 14:27".
///
/// [members] levert de namen (Instellingen > Gezin), [isMe] en
/// [isThisDevice] maken er "jou" en "deze telefoon" van. [now] voor de dag.
String? describeOrigin(
  EntryOrigin o, {
  required List<FamilyMember> members,
  required bool Function(String agent) isMe,
  required bool Function(String shortId) isThisDevice,
  required DateTime now,
}) {
  if (o.isEmpty) return null;
  final parts = <String>[];

  // Wie.
  String? who;
  final agent = o.agent;
  if (agent != null) {
    if (isMe(agent)) {
      who = 'jou';
    } else {
      final name = members.where((m) => m.agent == agent).firstOrNull?.name ?? '';
      who = name.isNotEmpty ? name : 'de andere ouder';
    }
  }

  // Welk apparaat: het soort uit de entry, anders uit de ledenlijst.
  String? device;
  final id = o.device;
  if (id != null && isThisDevice(id)) {
    device = 'dit apparaat';
  } else {
    var kind = o.deviceKind;
    if (kind == null && id != null) {
      for (final m in members) {
        for (final d in m.devices) {
          if (shortDeviceId(d.nodeId) == id) kind = d.kind;
        }
      }
    }
    if (kind != null) {
      final article = kind == DeviceKind.watch ? 'het' : 'de';
      device = '$article ${kind.label.toLowerCase()}';
    }
  }

  if (who != null) parts.add('door $who');
  if (device != null) parts.add('op $device');
  final created = o.createdMs;
  if (created != null) {
    parts.add(_when(DateTime.fromMillisecondsSinceEpoch(created), now));
  }
  if (parts.isEmpty) return null;
  final head = parts.length > 1 && created != null
      ? '${parts.sublist(0, parts.length - 1).join(' ')}, ${parts.last}'
      : parts.join(' ');
  return 'Gelogd $head';
}

const _days = ['ma', 'di', 'wo', 'do', 'vr', 'za', 'zo'];
const _months = ['jan', 'feb', 'mrt', 'apr', 'mei', 'jun', 'jul', 'aug', 'sep', 'okt', 'nov', 'dec'];

String _when(DateTime d, DateTime now) {
  final t = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'vandaag $t';
  if (diff == 1) return 'gisteren $t';
  return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} $t';
}
