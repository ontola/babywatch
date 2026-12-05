import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/day_strip.dart';
import 'ha_connect.dart';

/// Hoeveel de baby de afgelopen 12 uur huilde, als rij stipjes onder het
/// camerabeeld: hoe langer het huilen in een kwartier, hoe voller de stip.
/// Komt uit de geschiedenis van de huilsensor in Home Assistant.
class CryTimeline extends StatefulWidget {
  const CryTimeline({super.key, required this.state});

  final BabyState state;

  static const color = Color(0xFFFF7A7A);

  @override
  State<CryTimeline> createState() => _CryTimelineState();
}

class _CryTimelineState extends State<CryTimeline> {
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

  @override
  Widget build(BuildContext context) {
    final periods = _periods;
    if (periods == null) return const SizedBox.shrink();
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
    final summary = episodes == 0
        ? 'Rustig'
        : '$episodes keer${minutes > 0 ? ', $minutes min' : ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Text('Huilen', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            Text(summary,
                style: const TextStyle(color: CryTimeline.color, fontSize: 13, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 14),
          DotStrip(values: values, color: CryTimeline.color, fromMs: from, toMs: now),
        ],
      ),
    );
  }
}
