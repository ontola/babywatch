import 'package:babywatch/family/members.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('apparaten heen en terug', () {
    const d = FamilyDevice(
        nodeId: 'did:ad:node:ABC', agent: 'did:ad:agent:joep', owner: 'Joep', kind: DeviceKind.tablet, seenAt: 5);
    final back = FamilyDevice.fromFields({...d.toFields(), 'id': 'p#k'})!;
    expect(back.kind, DeviceKind.tablet);
    expect(back.owner, 'Joep');
    expect(back.id, 'p#k');
    expect(back.key, 'abc');
    expect(FamilyDevice.fromFields({'kind': 'camera'}), isNull);
  });

  test('leden uit rechten en apparaten', () {
    final m = familyMembers(
      writers: ['did:ad:agent:anja'],
      readers: ['did:ad:agent:anja', 'public'],
      publicAgent: 'public',
      devices: const [
        FamilyDevice(nodeId: 'a', agent: 'did:ad:agent:joep', owner: 'Joep', kind: DeviceKind.watch, seenAt: 1),
        FamilyDevice(nodeId: 'b', agent: 'did:ad:agent:joep', owner: 'Joep', kind: DeviceKind.phone, seenAt: 2),
      ],
    );
    expect(m.map((x) => x.name), ['', 'Joep']);
    final joep = m.last;
    expect(joep.devices.map((d) => d.kind), [DeviceKind.phone, DeviceKind.watch]);
    expect(m.first.agent, 'did:ad:agent:anja');
  });
}
