import 'dart:typed_data';

import 'package:babywatch/monitor/monitor_protocol.dart';
import 'package:babywatch/monitor/sound_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('audio datagrams round-trip', () {
    final ulaw = Uint8List.fromList(List.generate(160, (i) => i));
    final (seq, back) = decodeAudio(encodeAudio(65535, ulaw))!;
    expect(seq, 65535);
    expect(back, ulaw);
    expect(decodeAudio([2, 0, 0, 1]), isNull);
  });

  test('heartbeats round-trip', () {
    const hb = Heartbeat(
        name: 'Babyfoon opa',
        level: -42.33,
        floor: -61,
        state: SoundState.crying,
        since: 1000,
        battery: 80,
        charging: true,
        listeners: 2);
    final back = Heartbeat.decode(hb.encode())!;
    expect(back.name, 'Babyfoon opa');
    expect(back.level, -42.3);
    expect(back.state, SoundState.crying);
    expect(back.battery, 80);
    expect(back.charging, true);
    expect(back.listeners, 2);
    expect(back.micError, isNull);
    expect(Heartbeat.decode(encodeListen(true)), isNull);
    expect(decodeListen(encodeListen(false)), false);
  });

  test('monitor entries', () {
    const m = MonitorSpec(node: 'abc', name: 'Babyfoon', active: true, at: 5);
    final back = MonitorSpec.fromFields({...m.toFields(), 'id': 'p#k'})!;
    expect(back.key, 'monitor-abc');
    expect(back.id, 'p#k');
    expect(back.active, true);
    expect(MonitorSpec.fromFields({'kind': 'camera'}), isNull);
  });
}
