import 'dart:async';

import 'package:babywatch/atomic/background_sync.dart';
import 'package:flutter_test/flutter_test.dart';

class _Links implements SyncLinks {
  @override
  bool shared = true;
  @override
  bool needsPeer = false;
  bool open = true;
  bool offline = false;
  final passes = <bool>[];
  Completer<void>? hold;

  @override
  Future<void> pass({required bool changed}) async {
    passes.add(changed);
    await hold?.future;
    if (offline) throw StateError('offline');
  }

  @override
  Future<void> startPeer() async => open = true;
  @override
  Future<void> stopPeer() async => open = false;
}

void main() {
  late _Links links;
  late BackgroundSync sync;
  const tick = Duration(milliseconds: 20);
  Future<void> wait([int ticks = 3]) => Future<void>.delayed(tick * ticks);

  setUp(() {
    links = _Links();
    sync = BackgroundSync(links, settle: tick, retry: tick, awake: tick * 5);
  });
  tearDown(() => sync.dispose());

  test('op de achtergrond: eerst brengen, dan dicht; in beeld weer open', () async {
    links.hold = Completer();
    sync.setInView(false);
    await wait();
    expect(links.passes, [true]);
    expect(links.open, isTrue, reason: 'nog niet alles gebracht');
    links.hold!.complete();
    await wait();
    expect(links.open, isFalse);
    links.hold = null;
    sync.setInView(true);
    await wait();
    expect(links.open, isTrue);
    expect(links.passes, [true, false], reason: 'bij openen meteen ophalen');
  });

  test('zonder gedeelde opslag blijft alles zoals het was', () async {
    links.shared = false;
    sync.setInView(false);
    sync.changed();
    await wait();
    expect(links.passes, isEmpty);
    expect(links.open, isTrue);
  });

  test('babyfoon houdt de verbinding open, en laat hem daarna los', () async {
    links.needsPeer = true;
    sync.setInView(false);
    await wait();
    expect(links.open, isTrue);
    links.needsPeer = false;
    await sync.run();
    await wait();
    expect(links.open, isFalse);
    links.needsPeer = true;
    await sync.run();
    await wait();
    expect(links.open, isTrue);
  });

  test('een wijziging op de achtergrond gaat meteen mee, met de verbinding dicht', () async {
    sync.setInView(false);
    await wait();
    links.passes.clear();
    sync.changed();
    sync.changed();
    await wait();
    expect(links.passes, [true]);
    expect(links.open, isFalse);
  });

  test('horloge wekt: even open, daarna weer dicht', () async {
    sync.setInView(false);
    await wait();
    expect(links.open, isFalse);
    await sync.wake();
    expect(links.open, isTrue);
    await sync.run();
    await wait(1);
    expect(links.open, isTrue, reason: 'een ronde tussendoor sluit niet');
    await wait(8);
    expect(links.open, isFalse);
  });

  test('opslag stuk: niets kwijt, verbinding weer open, en dicht na herstel', () async {
    sync.setInView(false);
    await wait();
    expect(links.open, isFalse);
    links.offline = true;
    links.passes.clear();
    sync.changed();
    await wait(8);
    expect(links.passes, [true, true, true], reason: 'daarna alleen nog elk kwartier');
    expect(links.open, isTrue);
    expect(sync.lastError, isNotNull);
    links.offline = false;
    await sync.run();
    await wait();
    expect(links.passes.last, isTrue, reason: 'de wijziging is nog niet gebracht');
    expect(links.open, isFalse);
    expect(sync.lastError, isNull);
  });

  test('net toegelaten: alles brengen, ook zonder wijziging', () async {
    await sync.run();
    links.passes.clear();
    await sync.joined();
    expect(links.passes, [true]);
  });

  test('in beeld tijdens het afronden: niet meer dichtdoen', () async {
    links.hold = Completer();
    sync.setInView(false);
    await wait();
    sync.setInView(true);
    links.hold!.complete();
    await wait();
    expect(links.open, isTrue);
  });
}
