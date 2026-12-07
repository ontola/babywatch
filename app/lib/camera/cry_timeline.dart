import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/day_strip.dart';

/// Haalt uit de geschiedenis van de huilsensor (via Home Assistant) hoeveel de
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

  @override
  void initState() {
    super.initState();
    _load();
    // Alleen als je kijkt: de engine draait ook op de achtergrond door.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (BabyState.inView) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final cam = widget.state.mainSource;
    if (cam == null) return;
    final from = DateTime.now().millisecondsSinceEpoch - TrackCard.slots * TrackCard.slotMs;
    final p = await cam.cryPeriods(from);
    if (p != null && mounted) setState(() => _periods = p);
  }

  CryRow? _row() {
    final periods = _periods;
    if (periods == null || widget.state.mainSource == null) return null;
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
    return CryRow(values);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _row());
}
