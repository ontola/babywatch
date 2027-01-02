import 'dart:async';

import 'package:flutter/foundation.dart';

import '../settings/wear_sync.dart';
import '../state.dart';
import 'baby_monitor.dart';
import 'monitor_listener.dart';
import 'monitor_platform.dart';
import 'monitor_protocol.dart';
import 'sound_detector.dart';

/// De babyfoons van het gezin, op dit toestel: of deze telefoon zelf de
/// babyfoon is, en naar welke babyfoons hij luistert. Eén per [BabyState].
class MonitorHub extends ChangeNotifier {
  MonitorHub._(this.state) {
    // Babyfoons die aan- of uitgaan op andere telefoons op tijd zien. Op de
    // achtergrond niet: een wijziging die binnenkomt leest de lijst al
    // opnieuw (via BabyState.loadCameras).
    Timer.periodic(const Duration(seconds: 20), (_) {
      if (BabyState.inView) unawaited(load());
    });
    // "Alarm stoppen" in de melding: alle verbindingen weten het.
    MonitorPlatform.onAlarmStopped(() {
      for (final l in listeners.values) {
        unawaited(l.dismissAlarm());
      }
    });
  }

  static final _hubs = Expando<MonitorHub>();

  static MonitorHub of(BabyState state) => _hubs[state] ??= MonitorHub._(state);

  final BabyState state;

  static const _page = 'babyfoons';

  /// De babyfoons van het gezin, ook de gestopte.
  List<MonitorSpec> monitors = const [];

  /// Deze telefoon als babyfoon, als hij aan staat.
  BabyMonitor? own;

  final listeners = <String, MonitorListener>{};

  String? get _drive => state.familyDrive;

  List<MonitorSpec> get active => [
        for (final m in monitors)
          if (m.active && m.node != state.nodeId) m
      ];

  Future<void> load() async {
    final f = state.family;
    final drive = _drive;
    if (f == null || drive == null) return;
    try {
      final byKey = <String, MonitorSpec>{};
      for (final e in await f.node.log.recent(drive, limit: 100)) {
        final m = MonitorSpec.fromFields(e);
        if (m != null && (byKey[m.key]?.at ?? -1) <= m.at) byKey[m.key] = m;
      }
      monitors = byKey.values.toList()..sort((a, b) => b.at.compareTo(a.at));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _put(MonitorSpec spec) async {
    final f = state.family;
    final drive = _drive;
    if (f == null || drive == null) return;
    final existing = monitors.where((m) => m.key == spec.key && m.id != null).firstOrNull;
    if (existing != null) {
      await f.node.log.put(existing.id!, spec.toFields());
    } else {
      await f.node.log.append(drive, spec.toFields(), page: _page, key: spec.key);
    }
    await load();
  }

  /// Deze telefoon wordt de babyfoon.
  Future<String?> startOwn(String name) async {
    final f = state.family;
    final node = state.nodeId;
    if (f == null || node == null) return 'Begin of open eerst een gezin.';
    // Net gestopt: de microfoon moet eerst helemaal uit zijn.
    await _stopping;
    if (own != null) return null;
    final m = BabyMonitor(f.node, name: name);
    own = m;
    m.addListener(notifyListeners);
    await m.start();
    unawaited(_put(MonitorSpec(node: node, name: name, active: true, at: nowMs()))
        .catchError((_) {}));
    notifyListeners();
    return null;
  }

  Future<void> stopOwn() async {
    final m = own;
    if (m == null) return;
    own = null;
    notifyListeners(); // De kaart is meteen weg.
    final stop = _stopping = m.stop().catchError((_) {});
    final node = state.nodeId;
    if (node != null) {
      unawaited(_put(MonitorSpec(node: node, name: m.name, active: false, at: nowMs()))
          .catchError((_) {}));
    }
    await stop;
    m.dispose();
  }

  Future<void>? _stopping;

  /// Verbinding met [spec], gemaakt als die er nog niet is.
  MonitorListener listenTo(MonitorSpec spec) {
    final existing = listeners[spec.node];
    if (existing != null) return existing;
    final f = state.family!;
    final l = MonitorListener(f.node, spec, onState: (s) {
      // Melding op de telefoon en trillen op het horloge, zoals bij de camera.
      if (s == SoundState.crying) unawaited(WearSync.cry(true));
      if (s == SoundState.quiet) unawaited(WearSync.cry(false));
    });
    l.addListener(notifyListeners);
    // Bewust uitgezet: de lijst opnieuw lezen, dan verdwijnt de kaart.
    l.onBye(() => Timer(const Duration(seconds: 3), () => unawaited(load())));
    listeners[spec.node] = l;
    l.start();
    notifyListeners();
    return l;
  }

  Future<void> stopListening(String node) async {
    final l = listeners.remove(node);
    if (l == null) return;
    notifyListeners();
    await l.stop();
    l.dispose();
  }

  /// Eén babyfoon uit de lijst halen (bv. een geleende telefoon).
  Future<void> forget(MonitorSpec spec) async {
    await stopListening(spec.node);
    final id = spec.id;
    final f = state.family;
    if (id != null && f != null) {
      await f.node.log.remove(id);
      await load();
    }
  }
}
