import 'dart:async';

import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
import 'package:babywatch/monitor/baby_monitor.dart';
import 'package:babywatch/monitor/monitor_listener.dart';
import 'package:babywatch/monitor/monitor_protocol.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Zoals flutter_rust_bridge een stream uit Rust maakt: opzeggen is pas klaar
/// als er nog een element binnenkomt.
Stream<T> _likeRust<T>(Stream<T> source) async* {
  await for (final x in source) {
    yield x;
  }
}

class _Stream implements AppStream {
  final sent = <List<int>>[];
  bool closedNow = false;
  @override
  Stream<Uint8List> messages() => _likeRust(StreamController<Uint8List>().stream);
  @override
  Stream<Uint8List> datagrams() => _likeRust(StreamController<Uint8List>().stream);
  @override
  Future<String> closed() => Completer<String>().future;
  @override
  Future<void> sendMessage({required List<int> data}) async => sent.add(data);
  @override
  void close() => closedNow = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Apps implements AppStreams {
  final incoming = StreamController<AppStream>();
  final dialed = _Stream();
  bool listening = false;
  @override
  Stream<AppStream> listen(String channel) {
    listening = true;
    return _likeRust(incoming.stream);
  }

  @override
  void unlisten(String channel) => listening = false;
  @override
  Future<AppStream> dial(String nodeId, String channel) async => dialed;
}

class _Node implements AtomicNode {
  @override
  final _Apps apps = _Apps();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(const MethodChannel('babywatch/monitor'), (c) async {
      calls.add(c.method);
      return true;
    });
    messenger.setMockStreamHandler(
      const EventChannel('babywatch/monitor/frames'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  test('de babyfoon is meteen uit en meldt zich af', () async {
    final node = _Node();
    final m = BabyMonitor(node, name: 'test');
    await m.start();
    final s = _Stream();
    node.apps.incoming.add(s);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(m.listenerCount, 1);

    await m.stop().timeout(const Duration(milliseconds: 200));
    expect(calls, contains('stopCapture'));
    expect(node.apps.listening, isFalse);
    expect(m.listenerCount, 0);
    expect(s.sent.any(isBye), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(s.closedNow, isTrue);
  });

  test('niet meer volgen hangt meteen op, ook als er geen geluid meer komt', () async {
    final node = _Node();
    final l = MonitorListener(node, const MonitorSpec(node: 'n', name: 'test', active: true, at: 0))..start();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await l.setListening(true);

    await l.stop().timeout(const Duration(milliseconds: 200));
    expect(calls, contains('stopPlayback'));
    expect(node.apps.dialed.closedNow, isTrue);
  });
}
