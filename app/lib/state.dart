import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'settings/settings.dart';
import 'src/rust/api/babywatch.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Houdt de verbinding met de Rust-kern vast en tikt elke 20 seconden, zodat
/// de tellers ("2:10") meelopen. Haalt elke minuut nieuwe events op, zodat je
/// ziet wat je partner logde.
class BabyState extends ChangeNotifier {
  BabyState(this.settings);

  final Settings settings;
  BabyClient? _client;
  Dashboard? dashboard;
  String? error;
  bool busy = false;
  Timer? _tick;
  Timer? _sync;

  bool get connected => dashboard?.source == 'atomic';

  Future<void> start() async {
    await connect();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => _redraw());
    _sync = Timer.periodic(const Duration(minutes: 1), (_) => refresh());
  }

  Future<void> connect() async {
    error = null;
    if (settings.hasAtomic) {
      try {
        _client = await BabyClient.connect(
          configJson: settings.atomicConfigJson!,
          agentSecret: settings.agentSecret!,
          birthMs: settings.birthMs,
        );
      } catch (e) {
        error = 'Atomic niet bereikbaar: $e';
        _client = BabyClient.demo(nowMs: nowMs());
      }
    } else {
      _client = BabyClient.demo(nowMs: nowMs());
    }
    _redraw();
  }

  void _redraw() {
    final c = _client;
    if (c == null) return;
    dashboard = c.dashboard(nowMs: nowMs());
    notifyListeners();
  }

  Future<void> refresh() async {
    try {
      await _client?.refresh();
      error = null;
    } catch (e) {
      error = '$e';
    }
    _redraw();
  }

  Future<void> press(Button button) async {
    final c = _client;
    if (c == null || busy) return;
    busy = true;
    notifyListeners();
    try {
      await c.press(button: button, nowMs: nowMs());
      error = null;
    } catch (e) {
      error = 'Niet opgeslagen: $e';
    } finally {
      busy = false;
      _redraw();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _sync?.cancel();
    super.dispose();
  }
}
