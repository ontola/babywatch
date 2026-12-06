import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'members.dart';

/// Wie er in het gezin zitten, met per ouder de apparaten en of die nu
/// live verbonden zijn of wanneer ze voor het laatst synchroniseerden.
class FamilyMembersView extends StatelessWidget {
  const FamilyMembersView({super.key, required this.state});

  final BabyState state;

  @override
  Widget build(BuildContext context) {
    final members = state.members;
    if (members.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('Nog geen leden binnen. Ze verschijnen zodra hun apparaten synchroniseren.',
            style: TextStyle(color: BabyColors.muted)),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final m in members) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: CircleAvatar(
            radius: 16,
            backgroundColor: BabyColors.card,
            child: Text(_initial(m.name), style: const TextStyle(color: BabyColors.sleep)),
          ),
          title: Text([
            m.name.isEmpty ? 'Ouder zonder naam' : m.name,
            if (state.isMe(m.agent)) '(jij)',
          ].join(' ')),
          subtitle: Text(
            m.devices.isEmpty
                ? 'Nog geen apparaat gemeld'
                : '${m.devices.length} ${m.devices.length == 1 ? 'apparaat' : 'apparaten'}',
            style: const TextStyle(color: BabyColors.muted),
          ),
        ),
        for (final d in m.devices) _DeviceRow(state: state, device: d),
      ],
    ]);
  }

  static String _initial(String name) => name.isEmpty ? '?' : name.characters.first.toUpperCase();
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.state, required this.device});

  final BabyState state;
  final FamilyDevice device;

  @override
  Widget build(BuildContext context) {
    final self = state.isThisDevice(device.nodeId);
    final s = state.deviceStatus(device.nodeId);
    final String status;
    final Color dot;
    if (self) {
      status = 'Dit apparaat';
      dot = BabyColors.diaper;
    } else if (s.live) {
      status = 'Live verbonden';
      dot = BabyColors.diaper;
    } else if (s.lastSynced != null) {
      status = 'Laatst gesynct ${WatchSync.ago(s.lastSynced!)}';
      dot = DateTime.now().difference(s.lastSynced!) < const Duration(minutes: 15)
          ? BabyColors.diaper
          : BabyColors.muted;
    } else {
      status = 'Laatst gemeld ${WatchSync.ago(DateTime.fromMillisecondsSinceEpoch(device.seenAt))}';
      dot = BabyColors.muted;
    }
    return Padding(
      padding: const EdgeInsets.only(left: 44, bottom: 6),
      child: Row(children: [
        Icon(_icon(device.kind), size: 18, color: BabyColors.muted),
        const SizedBox(width: 8),
        Text(device.kind.label),
        const SizedBox(width: 8),
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(status,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: BabyColors.muted, fontSize: 13)),
        ),
      ]),
    );
  }

  static IconData _icon(DeviceKind k) => switch (k) {
        DeviceKind.phone => Icons.smartphone,
        DeviceKind.tablet => Icons.tablet_android,
        DeviceKind.watch => Icons.watch_outlined,
      };
}
