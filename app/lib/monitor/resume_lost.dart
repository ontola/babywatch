import '../camera/keep_watching.dart';
import '../state.dart';
import 'monitor_hub.dart';
import 'monitor_platform.dart';

/// Zet elk soort weer aan; `false` zolang het nog niet kan (het gezin of de
/// camera's zijn nog niet geladen).
class LostTargets {
  const LostTargets({required this.lost, required this.forget, required this.start});

  factory LostTargets.of(BabyState state) => LostTargets(
        lost: MonitorPlatform.lost,
        forget: MonitorPlatform.forgetLost,
        start: (mode, id) => _start(state, mode, id),
      );

  final Future<Map<String, String>> Function() lost;
  final Future<void> Function() forget;
  final Future<bool> Function(String mode, String id) start;

  static Future<bool> _start(BabyState state, String mode, String id) async {
    switch (mode) {
      case 'camera':
        final spec = state.cameras.where((c) => c.key == id).firstOrNull;
        final source = spec == null ? null : state.sourceOf(spec);
        if (source == null) return false;
        await BackgroundAudio.start(source);
        return true;
      case 'monitor':
        return await MonitorHub.of(state).startOwn(id) == null;
      case 'listen':
        final hub = MonitorHub.of(state);
        if (state.family == null) return false;
        final spec = hub.monitors.where((m) => m.node == id).firstOrNull;
        if (spec == null) return false;
        await hub.listenTo(spec).setListening(true);
        return true;
    }
    return false;
  }
}

/// Zet weer aan wat stopte zonder dat iemand dat vroeg, en geeft de melding
/// daarover terug (`null`: er was niets). Probeert het [tries] keer: na een
/// koude start laadt de app eerst nog het gezin.
Future<String?> resumeLost(
  LostTargets t, {
  int tries = 20,
  Duration wait = const Duration(seconds: 1),
}) async {
  final todo = Map.of(await t.lost());
  if (todo.isEmpty) return null;
  final done = <String>{};
  for (var i = 0; i < tries && todo.isNotEmpty; i++) {
    if (i > 0) {
      await Future<void>.delayed(wait);
      // Intussen zelf aan- of uitgezet: dan niet nog eens.
      final still = await t.lost();
      todo.removeWhere((mode, _) => !still.containsKey(mode));
    }
    for (final MapEntry(key: mode, value: id) in Map.of(todo).entries) {
      try {
        if (!await t.start(mode, id)) continue;
        todo.remove(mode);
        done.add(mode);
      } catch (_) {
        // Volgende keer opnieuw.
      }
    }
  }
  if (todo.isNotEmpty) {
    await t.forget();
    return todo.containsKey('monitor')
        ? 'De babyfoon was gestopt en gaat niet vanzelf aan. Zet hem zelf weer aan.'
        : 'Meeluisteren was gestopt en gaat niet vanzelf aan. Zet het geluid zelf weer aan.';
  }
  if (done.isEmpty) return null;
  return done.contains('monitor') ? 'De babyfoon was gestopt en staat weer aan.' : 'Meeluisteren was gestopt en staat weer aan.';
}
