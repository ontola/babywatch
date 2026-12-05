import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import '../state.dart';
import 'theme.dart';

/// Tik op een entry: begin (en bij slaap ook eind) snel bijstellen. Tik op een
/// tijd, schuif met de knoppen of kies hem op de klok, en klaar.
Future<void> editTimes(BuildContext context, BabyState state, EventDto e) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => _EditTimes(state: state, event: e),
  );
}

class _EditTimes extends StatefulWidget {
  const _EditTimes({required this.state, required this.event});
  final BabyState state;
  final EventDto event;

  @override
  State<_EditTimes> createState() => _EditTimesState();
}

class _EditTimesState extends State<_EditTimes> {
  late DateTime _start = DateTime.fromMillisecondsSinceEpoch(widget.event.startMs.toInt());
  late DateTime? _end =
      widget.event.endMs == null ? null : DateTime.fromMillisecondsSinceEpoch(widget.event.endMs!.toInt());
  bool _editingEnd = false;
  String? _error;

  bool get _isSleep => widget.event.kind == 'sleep';

  String _t(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  void _shift(int minutes) {
    setState(() {
      _error = null;
      if (_editingEnd) {
        _end = (_end ?? DateTime.now()).add(Duration(minutes: minutes));
      } else {
        _start = _start.add(Duration(minutes: minutes));
      }
    });
  }

  Future<void> _pick() async {
    final current = _editingEnd ? (_end ?? DateTime.now()) : _start;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      initialEntryMode: TimePickerEntryMode.input,
    );
    if (t == null) return;
    var d = DateTime(current.year, current.month, current.day, t.hour, t.minute);
    // Een tijd "later dan nu" bedoelt bijna altijd gisteren.
    if (d.isAfter(DateTime.now().add(const Duration(minutes: 5)))) {
      d = d.subtract(const Duration(days: 1));
    }
    setState(() {
      _error = null;
      if (_editingEnd) {
        _end = d;
      } else {
        _start = d;
      }
    });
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

  Widget _timeButton(String label, DateTime? value, bool selected, VoidCallback onTap) {
    return Expanded(
      child: Material(
        color: selected ? BabyColors.sleep.withValues(alpha: 0.25) : Colors.white10,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(children: [
              Text(label, style: const TextStyle(color: BabyColors.muted)),
              const SizedBox(height: 4),
              Text(value == null ? 'nog bezig' : _t(value),
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = switch (widget.event.kind) {
      'feed' => 'Voeding',
      'sleep' => 'Slaapje',
      _ => 'Luier',
    };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Row(children: [
            _timeButton(_isSleep ? 'Begin' : 'Tijd', _start, !_editingEnd,
                () => setState(() => _editingEnd = false)),
            if (_isSleep) ...[
              const SizedBox(width: 12),
              _timeButton('Eind', _end, _editingEnd, () => setState(() => _editingEnd = true)),
            ],
          ]),
          const SizedBox(height: 12),
          Row(children: [
            for (final m in [-15, -5, -1, 1, 5, 15])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => _shift(m),
                    child: Text(m > 0 ? '+$m' : '$m'),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            TextButton.icon(onPressed: _pick, icon: const Icon(Icons.schedule), label: const Text('Kies tijd')),
            if (_editingEnd)
              TextButton(
                onPressed: () => setState(() => _end = DateTime.now()),
                child: const Text('Nu'),
              ),
            const Spacer(),
            FilledButton(onPressed: _save, child: const Text('Opslaan')),
          ]),
          if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        ]),
      ),
    );
  }
}
