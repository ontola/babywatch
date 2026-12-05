import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/day_strip.dart';
import 'ha_connect.dart';

/// Haalt uit de geschiedenis van de huilsensor in Home Assistant hoeveel de
/// baby de afgelopen 12 uur huilde, per kwartier: hoe langer het huilen, hoe
/// voller de stip. [builder] krijgt null zolang er (nog) niets is.
class CryHistory extends StatefulWidget {
  const CryHistory({super.key, required this.state, required this.builder});

  final BabyState state;
  final Widget Function(BuildContext context, CryRow? cry) builder;

  @override
  State<CryHistory> createState() => _CryHistoryState();
}

class _CryHistoryState extends State<CryHistory> {
  List<(int, int)>? _periods;
  Timer? _timer;

  String? get _entity {
    final s = widget.state.settings;
    if (s.cryEntity != null && s.cryEntity!.isNotEmpty) return s.cryEntity;
    final cam = s.cameraEntity;
    if (cam == null) return null;
    final prefix = cam
        .replaceFirst('camera.', '')
        .replaceFirst(RegExp(r'_(fluent|clear|snapshots_fluent|snapshots_clear|sub|main|ext)$'), '');
    return 'binary_sensor.${prefix}_baby_crying';
  }

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final s = widget.state.settings;
    final e = _entity;
    if (!s.hasCamera || e == null) return;
    final from = DateTime.now().millisecondsSinceEpoch - TrackCard.slots * TrackCard.slotMs;
    final p = await onPeriods(s.haUrl!, s.haToken!, e, from);
    if (p != null && mounted) setState(() => _periods = p);
  }

  CryRow? _row() {
    final periods = _periods;
    if (periods == null || !widget.state.settings.hasCamera) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    const slots = TrackCard.slots;
    const slotMs = TrackCard.slotMs;
    final from = now - slots * slotMs;
    // Seconden huilen per kwartier; 3 minuten of meer is een volle stip.
    final secs = List<double>.filled(slots, 0);
    for (final (a, b) in periods) {
      for (var i = 0; i < slots; i++) {
        final s0 = from + i * slotMs;
        final s1 = s0 + slotMs;
        final overlap = (b < s1 ? b : s1) - (a > s0 ? a : s0);
        if (overlap > 0) secs[i] += overlap / 1000;
      }
    }
    final values = [for (final s in secs) s <= 0 ? 0.0 : (0.35 + s / 180).clamp(0.0, 1.0)];
    final episodes = periods.where((p) => p.$2 > from).length;
    final minutes = (secs.fold<double>(0, (a, b) => a + b) / 60).round();
    final summary = episodes == 0 ? 'rustig' : '$episodes keer${minutes > 0 ? ', $minutes min' : ''}';
    return CryRow(values, summary);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _row());
}
