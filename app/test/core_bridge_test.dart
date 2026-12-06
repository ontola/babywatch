// Draait de echte (pure) Rust-kern op de ontwikkelmachine. Bouw eerst:
//   (cd rust && cargo build)
// De opslag zelf (atomic_store_flutter) heeft zijn eigen tests.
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

  test('slimme knoppen in demo-modus', () {
    const min = 60000;
    final now = DateTime(2026, 12, 5, 10, 14).millisecondsSinceEpoch;
    final model = BabyModel.demo(nowMs: now);
    var d = model.dashboard(nowMs: now);
    expect(d.source, 'demo');
    expect(d.faces.map((f) => f.icon), ['bottle', 'moon', 'diaper']);
    expect(d.faces[0].elapsed, '2:10');
    expect(d.faces[1].elapsed, '0:45');
    expect(d.sleep.level, Level.asleep);
    expect(d.diaperAgoMinutes, 65);

    // Tik op de maan: hij is wakker.
    model.press(button: Button.sleep, nowMs: now + min, utcOffsetMinutes: 0);
    d = model.dashboard(nowMs: now + 11 * min);
    expect(d.faces[1].icon, 'sun');
    expect(d.faces[1].elapsed, '0:10');

    // Tik op de fles: net gegeten.
    model.press(button: Button.feed, nowMs: now + 11 * min, utcOffsetMinutes: 0);
    d = model.dashboard(nowMs: now + 11 * min);
    expect(d.faces[0].elapsed, '0:00');
    expect(d.feed.level, Level.calm);
  }, skip: available ? false : 'bouw eerst rust/ met cargo build');

  test('uitnodigingslink heen en terug', () {
    final node = 'a' * 64;
    final link = inviteLink(token: 'tok123', nodeId: node, drive: 'did:ad:drive');
    expect(link, startsWith('babywatch://join/'));
    expect(link.length, lessThan(1500));
    expect(isInviteLink(link: link), isTrue);
    final inv = parseInvite(link: link);
    expect(inv.token, 'tok123');
    expect(inv.nodeId, node);
    expect(inv.drive, 'did:ad:drive');
    expect(isInviteLink(link: 'https://example.com'), isFalse);
  }, skip: available ? false : 'bouw eerst rust/ met cargo build');
}
