import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import '../state.dart';
import 'close_screen.dart';
import 'theme.dart';

/// Tik op een entry: meteen een draaiwiel met tijden. Eén veeg naar de juiste
/// minuut en Opslaan, of tik op de gekozen tijd om hem in te typen. Bij slaap
/// wissel je bovenin tussen begin en eind, en kan het eind weer open
/// ("Slaapt nog") als de slaap per ongeluk gestopt was.
Future<void> editTimes(BuildContext context, BabyState state, EventDto e, {bool end = false}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // Zo hoog als de inhoud, niet afgekapt op 9/16 van het scherm.
    isScrollControlled: true,
    builder: (_) => _EditTimes(state: state, event: e, startOnEnd: end),
  );
}

/// Hoe ver het wiel terug gaat, vanaf nu of (bij een ouder event) het begin.
const _rangeMinutes = 36 * 60;

const _itemExtent = 48.0;

/// Hoeveel van de getypte cijfers het uur zijn: twee als dat een uur kan zijn
/// ("0715", "12"), anders één ("715", "245").
int _hourDigits(String digits) =>
    digits.length < 2 || int.parse(digits.substring(0, 2)) > 23 ? 1 : 2;

/// Ingetypte cijfers als tijd: "7" en "07" zijn 7:00, "715" en "0715" zijn
/// 7:15. `null` als het (nog) geen tijd is.
({int hour, int minute})? parseTypedTime(String text) {
  final digits = text.replaceAll(RegExp('[^0-9]'), '');
  if (digits.isEmpty) return null;
  final h = _hourDigits(digits);
  final rest = digits.substring(h);
  if (rest.isNotEmpty && rest.length != 2) return null;
  final minute = rest.isEmpty ? 0 : int.parse(rest);
  if (minute > 59) return null;
  return (hour: int.parse(digits.substring(0, h)), minute: minute);
}

/// Op welke dag een ingetypte tijd valt: nooit in de toekomst, en het dichtst
/// bij de tijd die er stond ([near]). Een eindtijd is de eerste keer na het
/// begin ([after]) dat het zo laat was.
DateTime resolveTypedTime(int hour, int minute,
    {required DateTime near, required DateTime now, DateTime? after}) {
  DateTime on(DateTime day, int offset) =>
      DateTime(day.year, day.month, day.day + offset, hour, minute);
  if (after != null) {
    for (var i = 0; i <= 1; i++) {
      final d = on(after, i);
      if (!d.isBefore(after) && !d.isAfter(now)) return d;
    }
  }
  final options = [for (var i = -1; i <= 1; i++) on(near, i)].where((d) => !d.isAfter(now));
  if (options.isEmpty) return on(now, -1);
  return options
      .reduce((a, b) => a.difference(near).abs() <= b.difference(near).abs() ? a : b);
}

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
  final DateTime _now = _floorMinute(DateTime.now());

  /// Het wiel loopt van [_base] tot [_now], per minuut.
  late final DateTime _base =
      (_start.isBefore(_now) ? _start : _now).subtract(const Duration(minutes: _rangeMinutes));
  late final int _last = _now.difference(_base).inMinutes;
  late DateTime _start = _floorMinute(DateTime.fromMillisecondsSinceEpoch(widget.event.startMs.toInt()));

  /// `null`: de slaap loopt nog.
  late DateTime? _end = widget.event.endMs == null
      ? null
      : _floorMinute(DateTime.fromMillisecondsSinceEpoch(widget.event.endMs!.toInt()));
  late bool _editingEnd = widget.startOnEnd;
  String? _error;
  late FixedExtentScrollController _wheel =
      FixedExtentScrollController(initialItem: _indexOf(_editingEnd ? _end ?? _now : _start));

  /// De gekozen tijd wordt ingetypt in plaats van gedraaid.
  bool _typing = false;
  final _typed = TextEditingController();

  bool get _isSleep => widget.event.kind == 'sleep';

  static DateTime _floorMinute(DateTime d) => DateTime(d.year, d.month, d.day, d.hour, d.minute);

  int _indexOf(DateTime d) => d.difference(_base).inMinutes.clamp(0, _last);
  DateTime _at(int i) => _base.add(Duration(minutes: i));

  String _t(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _day(DateTime d) {
    final days = DateTime.utc(_now.year, _now.month, _now.day)
        .difference(DateTime.utc(d.year, d.month, d.day))
        .inDays;
    if (days <= 0) return '';
    if (days == 1) return 'gisteren';
    const names = ['ma', 'di', 'wo', 'do', 'vr', 'za', 'zo'];
    return '${names[d.weekday - 1]} ${d.day}-${d.month}';
  }

  /// Slaapjes die na deze begonnen. Alleen de laatste slaap kan nog bezig zijn.
  late final List<EventDto> _laterSleeps = [
    for (final e in widget.state.visibleEvents)
      if (e.kind == 'sleep' && e.id != widget.event.id && e.startMs > widget.event.startMs) e,
  ];

  void _select(bool end) {
    final wasTyping = _typing;
    if (wasTyping && !_applyTyped()) return;
    if (_editingEnd == end) {
      // Nog een tik op dezelfde tijd: intypen.
      if (!wasTyping) _startTyping();
      return;
    }
    final target = end ? (_end ?? _now) : _start;
    setState(() {
      _editingEnd = end;
      _wheel.dispose();
      _wheel = FixedExtentScrollController(initialItem: _indexOf(target));
    });
  }

  void _onWheel(int i) {
    HapticFeedback.selectionClick();
    _typing = false;
    _set(_at(i));
  }

  void _set(DateTime? d) {
    setState(() {
      _error = null;
      if (_editingEnd) {
        _end = d;
      } else {
        _start = d!;
      }
    });
  }

  void _startTyping() {
    _typed.clear();
    setState(() {
      _error = null;
      _typing = true;
    });
  }

  /// Neemt de ingetypte tijd over. `false` als het geen tijd is.
  bool _applyTyped() {
    if (_typed.text.isEmpty) {
      setState(() => _typing = false);
      return true;
    }
    final t = parseTypedTime(_typed.text);
    if (t == null) {
      setState(() => _error = 'Dat is geen tijd. Typ bijvoorbeeld 0715.');
      return false;
    }
    final d = resolveTypedTime(t.hour, t.minute,
        near: _editingEnd ? _end ?? _now : _start, now: _now, after: _editingEnd ? _start : null);
    _typing = false;
    _wheel.jumpToItem(_indexOf(d));
    _set(d);
    return true;
  }

  void _onTyped(String text) {
    if (_error != null) setState(() => _error = null);
    // Uur en twee cijfers minuten is een hele tijd: meteen overnemen.
    if (RegExp(r':\d\d$').hasMatch(text)) _applyTyped();
  }

  /// Een tik op een draaiend wiel zet het alleen stil.
  final _sinceMove = Stopwatch();
  bool _stopsFling = false;

  /// Tik op het wiel: op de gekozen tijd om hem in te typen, op een andere
  /// tijd om daarheen te draaien.
  void _onWheelTap(TapUpDetails d) {
    if (_typing) {
      _applyTyped();
      return;
    }
    if (_stopsFling) return;
    final rows = ((d.localPosition.dy - _itemExtent * 2.5) / _itemExtent).round();
    if (rows == 0) return _startTyping();
    _wheel.animateToItem((_wheel.selectedItem + rows).clamp(0, _last),
        duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
  }

  void _stillAsleep() {
    _typing = false;
    _set(null);
  }

  void _jumpToNow() {
    _typing = false;
    // Staat het wiel al op nu, dan meldt het zelf niets.
    if (_wheel.selectedItem == _last) return _set(_now);
    _wheel.animateToItem(_last,
        duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
  }

  bool _saving = false;

  Future<void> _save() async {
    if (_typing && !_applyTyped()) return;
    if (_isSleep && _end != null && _end!.isBefore(_start)) {
      setState(() => _error = 'Het eind ligt voor het begin.');
      return;
    }
    if (_saving) return;
    setState(() => _saving = true);
    final bool ok;
    try {
      ok = await widget.state.setTimes(
        widget.event.id,
        _start.millisecondsSinceEpoch,
        _isSleep ? _end?.millisecondsSinceEpoch : null,
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    if (ok) {
      closeScreen<void>(context);
    } else {
      setState(() => _error = widget.state.error);
    }
  }

  @override
  void dispose() {
    _wheel.dispose();
    _typed.dispose();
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
              Text(value == null ? 'slaapt nog' : _t(value),
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _timeField(Color color) {
    return Container(
      height: _itemExtent,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.18), BabyColors.card),
        borderRadius: BorderRadius.circular(12),
      ),
      child: TextField(
        controller: _typed,
        autofocus: true,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        textAlign: TextAlign.center,
        inputFormatters: [_TimeFormatter()],
        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
        decoration: InputDecoration.collapsed(
          hintText: _t(_editingEnd ? _end ?? _now : _start),
          hintStyle: const TextStyle(color: BabyColors.muted),
        ),
        onChanged: _onTyped,
        onSubmitted: (_) => _applyTyped(),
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
    final asleep = _editingEnd && _end == null;
    return SafeArea(
      child: SingleChildScrollView(
        // Boven het toetsenbord blijven bij het intypen.
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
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
            // Bij het typen lager, zodat alles boven het toetsenbord past.
            height: _itemExtent * (_typing ? 3 : 5),
            child: Stack(children: [
              // Balk achter de gekozen tijd.
              Center(
                child: Container(
                  height: _itemExtent,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              // Tijdens het typen, of als de slaap nog loopt, telt het wiel niet.
              Opacity(
                opacity: _typing ? 0.15 : (asleep ? 0.35 : 1),
                child: GestureDetector(
                  onTapDown: (_) =>
                      _stopsFling = _sinceMove.isRunning && _sinceMove.elapsedMilliseconds < 60,
                  onTapUp: _onWheelTap,
                  child: NotificationListener<ScrollUpdateNotification>(
                    onNotification: (_) {
                      _sinceMove
                        ..reset()
                        ..start();
                      return false;
                    },
                    child: ListWheelScrollView.useDelegate(
                      key: ValueKey(_editingEnd),
                      controller: _wheel,
                      itemExtent: _itemExtent,
                      physics: const FixedExtentScrollPhysics(),
                      diameterRatio: 1.6,
                      perspective: 0.004,
                      overAndUnderCenterOpacity: 0.45,
                      onSelectedItemChanged: _onWheel,
                      childDelegate: ListWheelChildBuilderDelegate(
                        childCount: _last + 1,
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
                  ),
                ),
              ),
              if (_typing)
                Center(child: _timeField(color))
              else
                const Positioned(
                  right: 14,
                  top: _itemExtent * 2,
                  height: _itemExtent,
                  child: IgnorePointer(
                    child: Icon(Icons.keyboard_outlined, size: 20, color: BabyColors.muted),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          Row(children: [
            TextButton(onPressed: _jumpToNow, child: const Text('Nu')),
            if (_isSleep && _editingEnd && _laterSleeps.isEmpty) ...[
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _stillAsleep,
                style: FilledButton.styleFrom(
                  backgroundColor: asleep ? BabyColors.sleep : BabyColors.sleepBg,
                  foregroundColor: asleep ? BabyColors.surface : BabyColors.sleep,
                ),
                child: const Text('Slaapt nog'),
              ),
            ],
            const Spacer(),
            FilledButton(onPressed: _saving ? null : _save, child: const Text('Opslaan')),
          ]),
          // Per ongeluk gestopt en daarna opnieuw gestart: zeg hoe het goed komt.
          if (_editingEnd && _laterSleeps.length == 1 && _laterSleeps.single.endMs == null)
            const Text(
              'Slaapt de baby eigenlijk nog door? Veeg dan eerst de nieuwere slaap uit de lijst.',
              style: TextStyle(color: BabyColors.muted, fontSize: 13),
            ),
          if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        ]),
      ),
    );
  }
}

/// Alleen cijfers, met vanzelf een dubbele punt na het uur: "07:15", "7:15".
class _TimeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp('[^0-9]'), '');
    final h = _hourDigits(digits);
    var text = digits;
    if (digits.length > h) {
      final rest = digits.substring(h);
      text = '${digits.substring(0, h)}:${rest.length > 2 ? rest.substring(0, 2) : rest}';
    }
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
