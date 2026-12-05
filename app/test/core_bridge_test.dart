// Draait de echte Rust-kern op de ontwikkelmachine. Bouw eerst:
//   (cd rust && cargo build)
import 'dart:io';

import 'package:babywatch/src/rust/api/babywatch.dart';
import 'package:babywatch/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const lib = 'rust/target/debug/libbabywatch_bridge.so';
  final available = File(lib).existsSync();

  setUpAll(() async {
    if (available) {
      await RustLib.init(externalLibrary: ExternalLibrary.open(lib));
    }
  });

  test('slimme knoppen in demo-modus', () async {
    const min = 60000;
    final now = DateTime(2026, 12, 5, 10, 14).millisecondsSinceEpoch;
    final client = BabyClient.demo(nowMs: now);
    var d = client.dashboard(nowMs: now);
    expect(d.source, 'demo');
    expect(d.faces.map((f) => f.icon), ['bottle', 'moon', 'diaper']);
    expect(d.faces[0].elapsed, '2:10');
    expect(d.faces[1].elapsed, '0:45');
    expect(d.sleep.level, Level.asleep);
    expect(d.diaperAgoMinutes, 65);

    // Tik op de maan: hij is wakker.
    await client.press(button: Button.sleep, nowMs: now + min);
    d = client.dashboard(nowMs: now + 11 * min);
    expect(d.faces[1].icon, 'sun');
    expect(d.faces[1].elapsed, '0:10');

    // Tik op de fles: net gegeten.
    await client.press(button: Button.feed, nowMs: now + 11 * min);
    d = client.dashboard(nowMs: now + 11 * min);
    expect(d.faces[0].elapsed, '0:00');
    expect(d.feed.level, Level.calm);
  }, skip: available ? false : 'bouw eerst rust/ met cargo build');

  test('gezin aanmaken: lokale store, zonder server', () async {
    final dir = await Directory.systemTemp.createTemp('babywatch');
    final client = await BabyClient.createFamily(
      dataDir: '${dir.path}/atomic',
      parentName: 'Joep',
      babyName: 'Baby',
      birthMs: null,
    );
    expect(client.takeNewSecret(), isNotEmpty);
    expect(client.takeNewSecret(), isNull);
    expect(client.nodeId(), isNotEmpty);
    final link = client.inviteLink();
    expect(link, startsWith('babywatch://join/'));
    expect(link.length, lessThan(1500));
    expect(isInviteLink(link: link), isTrue);

    final now = DateTime.now().millisecondsSinceEpoch;
    await client.press(button: Button.feed, nowMs: now);
    await client.refresh();
    final d = client.dashboard(nowMs: now);
    expect(d.source, 'atomic');
    expect(d.events.length, 1);
    expect(d.events.first.kind, 'feed');
    expect(d.events.first.id, startsWith('atomic:'));
  }, timeout: const Timeout(Duration(minutes: 1)),
      skip: available ? false : 'bouw eerst rust/ met cargo build');
}
