import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import '../state.dart';
import 'theme.dart';

/// Tik op een entry: meteen een draaiwiel met tijden. Eén veeg naar de juiste
/// minuut en Opslaan. Bij slaap wissel je bovenin tussen begin en eind.
Future<void> editTimes(BuildContext context, BabyState state, EventDto e, {bool end = false}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // Zo hoog als de inhoud, niet afgekapt op 9/16 van het scherm.
    isScrollControlled: true,
    builder: (_) => _EditTimes(state: state, event: e, startOnEnd: end),
  );
}

/// Hoe ver het wiel terug gaat.
const _rangeMinutes = 36 * 60;

class _EditTimes extends StatefulWidget {
  const _EditTimes({required this.state, required this.event, this.startOnEnd = false});
  final BabyState state;
  final EventDto event;

  /// Direct het eindtijdstip aanpassen (tik op de eindtijd in de lijst).
  final bool startOnEnd;

  @override
  State<_EditTimes> createState() => _EditTimesState();
}

class _EditTimesState extends State<_EditTimes> {
  /// Het wiel loopt van [_base] tot nu, per minuut.
  late final DateTime _base = _floorMinute(DateTime.now()).subtract(const Duration(minutes: _rangeMinutes));
  late DateTime _start = _floorMinute(DateTime.fromMillisecondsSinceEpoch(widget.event.startMs.toInt()));
  late DateTime? _end = widget.event.endMs == null
      ? (widget.startOnEnd ? _floorMinute(DateTime.now()) : null)
      : _floorMinute(DateTime.fromMillisecondsSinceEpoch(widget.event.endMs!.toInt()));
  late bool _editingEnd = widget.startOnEnd;
  String? _error;
  late FixedExtentScrollController _wheel =
      FixedExtentScrollController(initialItem: _indexOf(_editingEnd ? _end! : _start));

  bool get _isSleep => widget.event.kind == 'sleep';

  static DateTime _floorMinute(DateTime d) => DateTime(d.year, d.month, d.day, d.hour, d.minute);

  int _indexOf(DateTime d) => d.difference(_base).inMinutes.clamp(0, _rangeMinutes);
  DateTime _at(int i) => _base.add(Duration(minutes: i));

  String _t(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _day(DateTime d) {
    final today = DateTime.now();
    if (d.day == today.day && d.month == today.month) return '';
    return 'gisteren';
  }

  void _select(bool end) {
    if (_editingEnd == end) return;
    final target = end ? (_end ?? _floorMinute(DateTime.now())) : _start;
    setState(() {
      _editingEnd = end;
      if (end) _end = target;
      _wheel.dispose();
      _wheel = FixedExtentScrollController(initialItem: _indexOf(target));
    });
  }

  void _onWheel(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      if (_editingEnd) {
        _end = _at(i);
      } else {
        _start = _at(i);
      }
    });
  }

  void _jumpToNow() {
    _wheel.animateToItem(_rangeMinutes,
        duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
  }

  Future<void> _save() async {
    if (_isSleep && _end != null && _end!.isBefore(_start)) {
      setState(() => _error = 'Het eind ligt voor het begin.');
      return;
    }
    final ok = await widget.state.setTimes(
      widget.event.id,
      _start.millisecondsSinceEpoch,
      _isSleep ? _end?.millisecondsSinceEpoch : null,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = widget.state.error);
    }
  }

  @override
  void dispose() {
    _wheel.dispose();
    super.dispose();
  }

  Widget _tab(String label, DateTime? value, bool selected, VoidCallback onTap) {
    return Expanded(
      child: Material(
        color: selected ? BabyColors.sleep.withValues(alpha: 0.25) : Colors.white10,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(children: [
              Text(label, style: const TextStyle(color: BabyColors.muted, fontSize: 13)),
              Text(value == null ? 'nog bezig' : _t(value),
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (widget.event.kind) {
      'feed' => ('Eten', BabyColors.feed),
      'sleep' => ('Slapen', BabyColors.sleep),
      _ => ('Luier', BabyColors.diaper),
    };
    const itemExtent = 48.0;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: Theme.of(context).textTheme.titleLarge),
          // Wie, op welk apparaat en wanneer dit gelogd is.
          if (widget.state.originText(widget.event.id) case final origin?) ...[
            const SizedBox(height: 2),
            Text(origin, style: const TextStyle(color: BabyColors.muted, fontSize: 13)),
          ],
          const SizedBox(height: 12),
          if (_isSleep) ...[
            Row(children: [
              _tab('Begin', _start, !_editingEnd, () => _select(false)),
              const SizedBox(width: 12),
              _tab('Eind', _end, _editingEnd, () => _select(true)),
            ]),
            const SizedBox(height: 8),
          ],
          SizedBox(
            height: itemExtent * 5,
            child: Stack(children: [
              // Balk achter de gekozen tijd.
              Center(
                child: Container(
                  height: itemExtent,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              ListWheelScrollView.useDelegate(
                key: ValueKey(_editingEnd),
                controller: _wheel,
                itemExtent: itemExtent,
                physics: const FixedExtentScrollPhysics(),
                diameterRatio: 1.6,
                perspective: 0.004,
                overAndUnderCenterOpacity: 0.45,
                onSelectedItemChanged: _onWheel,
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: _rangeMinutes + 1,
                  builder: (context, i) {
                    final d = _at(i);
                    final day = _day(d);
                    return Center(
                      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic, children: [
                        Text(_t(d), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
                        if (day.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(day, style: const TextStyle(fontSize: 13, color: BabyColors.muted)),
                        ],
                      ]),
                    );
                  },
                ),
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Row(children: [
            TextButton(onPressed: _jumpToNow, child: const Text('Nu')),
            const Spacer(),
            FilledButton(onPressed: _save, child: const Text('Opslaan')),
          ]),
          if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        ]),
      ),
    );
  }
}
