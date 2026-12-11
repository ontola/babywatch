import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'growth_log.dart';
import 'who.dart';

/// Groei: metingen van gewicht, lengte en hoofdomtrek, met de
/// WHO-groeicurves (percentiel 3, 15, 50, 85 en 97) erachter. Bereikbaar via
/// Analyse; niet op het hoofdscherm.
/// Groei (gewicht, lengte, hoofdomtrek) als blok in de analysepagina:
/// geen eigen scherm, je meet hooguit een paar keer per maand.
class GrowthSection extends StatefulWidget {
  const GrowthSection({super.key, required this.state});

  final BabyState state;

  @override
  State<GrowthSection> createState() => _GrowthSectionState();
}

Color measureColor(GrowthMeasure m) => switch (m) {
      GrowthMeasure.weight => BabyColors.feed,
      GrowthMeasure.length => BabyColors.sleep,
      GrowthMeasure.head => BabyColors.diaper,
    };

const _dayMs = 24 * 60 * 60 * 1000;

class _GrowthSectionState extends State<GrowthSection> {
  late final GrowthStore store = GrowthStore(widget.state);
  GrowthMeasure _measure = GrowthMeasure.weight;

  @override
  void dispose() {
    store.dispose();
    super.dispose();
  }

  int? get _birthMs => widget.state.baby?.birthMs?.toInt() ?? widget.state.settings.birthMs;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: Listenable.merge([store, widget.state]),
        builder: (context, _) {
          final birth = _birthMs;
          final sex = store.sex;
          final title = Theme.of(context).textTheme.titleMedium;
          final list = store.measurements.reversed.toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: Text('Groei', style: title)),
                TextButton.icon(
                  onPressed: () => _edit(null),
                  style: TextButton.styleFrom(foregroundColor: measureColor(_measure)),
                  icon: const Icon(Icons.add),
                  label: const Text('Meting'),
                ),
              ]),
              const SizedBox(height: 8),
              if (store.error != null) ...[
                _Note(store.error!, warn: true),
                const SizedBox(height: 12),
              ],
              if (birth == null) ...[
                _Ask(
                  text: 'Vul de geboortedatum in, dan staan de metingen op de juiste leeftijd in de curves.',
                  children: [
                    _Choice('Geboortedatum kiezen', onTap: _pickBirth),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (sex == null) ...[
                _Ask(
                  text: 'Jongen of meisje? De WHO-groeicurves verschillen per geslacht.',
                  children: [
                    _Choice('Meisje', onTap: () => store.setSex(BabySex.female)),
                    _Choice('Jongen', onTap: () => store.setSex(BabySex.male)),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              SegmentedButton<GrowthMeasure>(
                segments: [
                  for (final m in GrowthMeasure.values)
                    ButtonSegment(value: m, label: Text(m.label)),
                ],
                selected: {_measure},
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  side: BorderSide.none,
                  backgroundColor: BabyColors.card,
                  selectedBackgroundColor: const Color(0xFF2A2E36),
                  selectedForegroundColor: measureColor(_measure),
                  foregroundColor: BabyColors.muted,
                ),
                onSelectionChanged: (v) => setState(() => _measure = v.first),
              ),
              const SizedBox(height: 16),
              _Summary(store.measurements, _measure, birth, sex),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                  child: AspectRatio(
                    aspectRatio: 1.15,
                    child: GrowthChart(
                      measure: _measure,
                      sex: sex,
                      birthMs: birth,
                      measurements: store.measurements,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                sex == null
                    ? 'Kies jongen of meisje om de WHO-curves te zien.'
                    : 'Lijnen: WHO-groeistandaard, percentiel 3, 15, 50, 85 en 97. '
                        'Het consultatiebureau gebruikt Nederlandse (TNO) curves; die liggen iets hoger.',
                style: const TextStyle(color: BabyColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 24),
              Text('Metingen', style: title),
              const SizedBox(height: 4),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    store.loaded
                        ? 'Nog geen metingen. Voeg er een toe na het wegen of meten, bijvoorbeeld bij het consultatiebureau.'
                        : 'Metingen laden...',
                    style: const TextStyle(color: BabyColors.muted),
                  ),
                ),
              for (final m in list)
                _MeasurementTile(
                  m,
                  birthMs: birth,
                  sex: sex,
                  onTap: () => _edit(m),
                  onDismissed: () => _removed(m),
                ),
            ],
          );
        },
      );
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year - 6),
      lastDate: now,
      helpText: 'Geboortedatum',
    );
    if (d == null) return;
    final ms = d.millisecondsSinceEpoch;
    widget.state.settings.birthMs = ms;
    await widget.state.settings.save();
    await widget.state.setBaby(birthMs: ms);
    if (mounted) setState(() {});
  }

  void _removed(Measurement m) {
    store.remove(m);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text('Meting van ${_date(m.atMs)} verwijderd'),
      action: SnackBarAction(label: 'Ongedaan maken', onPressed: () => store.restore(m)),
    ));
  }

  Future<void> _edit(Measurement? m) async {
    final result = await showModalBottomSheet<Measurement>(
      context: context,
      isScrollControlled: true,
      backgroundColor: BabyColors.card,
      builder: (_) => _MeasurementForm(initial: m, birthMs: _birthMs),
    );
    if (result != null) await store.save(result);
  }
}

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  const months = ['jan', 'feb', 'mrt', 'apr', 'mei', 'jun', 'jul', 'aug', 'sep', 'okt', 'nov', 'dec'];
  final now = DateTime.now();
  final year = d.year == now.year ? '' : ' ${d.year}';
  return '${d.day} ${months[d.month - 1]}$year';
}

/// Leeftijd zoals ouders hem zeggen: dagen, weken, dan maanden, dan jaren.
String ageLabel(int days) {
  if (days < 14) return days == 1 ? '1 dag' : '$days dagen';
  if (days < 7 * 13) return '${days ~/ 7} weken';
  final months = (days / 30.4375).floor();
  if (months < 24) return '$months maanden';
  final years = months ~/ 12, rest = months % 12;
  return rest == 0 ? '$years jaar' : '$years jaar en $rest mnd';
}

double _ageDays(int atMs, int birthMs) => (atMs - birthMs) / _dayMs;

String _percentileLabel(double p) {
  if (p < 1) return 'onder P1';
  if (p > 99) return 'boven P99';
  return 'P${p.round()}';
}

/// De laatste meting van deze maat, met leeftijd en percentiel.
class _Summary extends StatelessWidget {
  const _Summary(this.all, this.measure, this.birthMs, this.sex);
  final List<Measurement> all;
  final GrowthMeasure measure;
  final int? birthMs;
  final BabySex? sex;

  @override
  Widget build(BuildContext context) {
    final with_ = [for (final m in all) if (m.value(measure) != null) m];
    if (with_.isEmpty) return const SizedBox.shrink();
    final last = with_.last;
    final v = last.value(measure)!;
    final color = measureColor(measure);
    final parts = <String>[_date(last.atMs)];
    final b = birthMs;
    if (b != null && last.atMs >= b) {
      final days = _ageDays(last.atMs, b);
      parts.add(ageLabel(days.floor()));
      if (sex != null && days <= 1856) {
        parts.add(_percentileLabel(WhoStandard(measure, sex!).percentile(days, v)));
      }
    }
    String? change;
    if (with_.length >= 2) {
      final prev = with_[with_.length - 2];
      final dv = v - prev.value(measure)!;
      final dd = (last.atMs - prev.atMs) / _dayMs;
      if (dd >= 1) {
        final sign = dv >= 0 ? '+' : '';
        change = measure == GrowthMeasure.weight
            ? '$sign${(dv * 1000).round()} g in ${dd.round()} dagen'
            : '$sign${formatNumber(dv, 1)} cm in ${dd.round()} dagen';
      }
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${formatNumber(v, measure == GrowthMeasure.weight ? 2 : 1)} ${measure.unit}',
          style: TextStyle(color: color, fontSize: 30, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              [parts.join(' · '), ?change].join('\n'),
              style: const TextStyle(color: BabyColors.muted, fontSize: 13),
            ),
          ),
        ),
      ],
    );
  }
}

class _MeasurementTile extends StatelessWidget {
  const _MeasurementTile(this.m,
      {required this.birthMs, required this.sex, required this.onTap, required this.onDismissed});
  final Measurement m;
  final int? birthMs;
  final BabySex? sex;
  final VoidCallback onTap;
  final VoidCallback onDismissed;

  @override
  Widget build(BuildContext context) {
    final b = birthMs;
    final days = b == null || m.atMs < b ? null : _ageDays(m.atMs, b);
    final spans = <InlineSpan>[];
    for (final measure in GrowthMeasure.values) {
      final v = m.value(measure);
      if (v == null) continue;
      if (spans.isNotEmpty) spans.add(const TextSpan(text: '   '));
      spans.add(TextSpan(
        text: '${formatNumber(v, measure == GrowthMeasure.weight ? 2 : 1)} ${measure.unit}',
        style: TextStyle(color: measureColor(measure)),
      ));
      if (days != null && sex != null && days <= 1856) {
        spans.add(TextSpan(
          text: ' ${_percentileLabel(WhoStandard(measure, sex!).percentile(days, v))}',
          style: const TextStyle(color: BabyColors.muted, fontSize: 12),
        ));
      }
    }
    return Dismissible(
      key: ValueKey(m.id),
      onDismissed: (_) => onDismissed(),
      background: const _DeleteBackground(Alignment.centerLeft),
      secondaryBackground: const _DeleteBackground(Alignment.centerRight),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: onTap,
        title: Text.rich(TextSpan(children: spans)),
        subtitle: Text(
          [_date(m.atMs), if (days != null) ageLabel(days.floor()), if (m.note case final n? when n.isNotEmpty) n]
              .join(' · '),
          style: const TextStyle(color: BabyColors.muted, fontSize: 13),
        ),
      ),
    );
  }
}

class _DeleteBackground extends StatelessWidget {
  const _DeleteBackground(this.alignment);
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.red.withValues(alpha: 0.25),
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: const Icon(Icons.delete_outline, color: Colors.redAccent),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.warn = false});
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warn ? BabyColors.feedBg : BabyColors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text, style: TextStyle(color: warn ? BabyColors.feed : BabyColors.muted)),
    );
  }
}

class _Ask extends StatelessWidget {
  const _Ask({required this.text, required this.children});
  final String text;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(color: BabyColors.card, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          const SizedBox(height: 4),
          Wrap(spacing: 8, children: children),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice(this.label, {required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(onPressed: onTap, child: Text(label));
}

// ── Invoer ──

class _MeasurementForm extends StatefulWidget {
  const _MeasurementForm({this.initial, this.birthMs});
  final Measurement? initial;
  final int? birthMs;

  @override
  State<_MeasurementForm> createState() => _MeasurementFormState();
}

class _MeasurementFormState extends State<_MeasurementForm> {
  late DateTime _at;
  late final TextEditingController _weight, _length, _head, _note;
  String? _error;

  @override
  void initState() {
    super.initState();
    final m = widget.initial;
    _at = m == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(m.atMs);
    String fmt(double? v, int digits) => v == null ? '' : formatNumber(v, digits);
    _weight = TextEditingController(text: fmt(m?.value(GrowthMeasure.weight), 3));
    _length = TextEditingController(text: fmt(m?.value(GrowthMeasure.length), 1));
    _head = TextEditingController(text: fmt(m?.value(GrowthMeasure.head), 1));
    _note = TextEditingController(text: m?.note ?? '');
  }

  @override
  void dispose() {
    for (final c in [_weight, _length, _head, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Een getal met komma of punt; `null` als het veld leeg is.
  static double? _parse(String s) {
    final t = s.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  void _save() {
    final w = _parse(_weight.text), l = _parse(_length.text), h = _parse(_head.text);
    String? bad;
    if (_weight.text.trim().isNotEmpty && w == null) bad = 'Gewicht is geen getal.';
    if (_length.text.trim().isNotEmpty && l == null) bad = 'Lengte is geen getal.';
    if (_head.text.trim().isNotEmpty && h == null) bad = 'Hoofdomtrek is geen getal.';
    // Gewicht in gram ingetikt (3450): omrekenen naar kg.
    final kg = w != null && w > 100 ? w / 1000 : w;
    if (bad == null && kg == null && l == null && h == null) bad = 'Vul minstens één maat in.';
    if (bad == null && kg != null && (kg < 0.3 || kg > 40)) bad = 'Gewicht lijkt niet te kloppen (in kg).';
    if (bad == null && l != null && (l < 20 || l > 130)) bad = 'Lengte lijkt niet te kloppen (in cm).';
    if (bad == null && h != null && (h < 20 || h > 60)) bad = 'Hoofdomtrek lijkt niet te kloppen (in cm).';
    if (bad != null) {
      setState(() => _error = bad);
      return;
    }
    final i = widget.initial;
    Navigator.of(context).pop(Measurement(
      id: i?.id ?? '',
      atMs: _at.millisecondsSinceEpoch,
      weightG: kg == null ? null : (kg * 1000).round(),
      lengthMm: l == null ? null : (l * 10).round(),
      headMm: h == null ? null : (h * 10).round(),
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      extra: i?.extra ?? const {},
    ));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final b = widget.birthMs;
    final d = await showDatePicker(
      context: context,
      initialDate: _at.isAfter(now) ? now : _at,
      firstDate: b == null ? DateTime(now.year - 6) : DateTime.fromMillisecondsSinceEpoch(b),
      lastDate: now,
      helpText: 'Datum van de meting',
    );
    if (d == null) return;
    // Middag van die dag (vandaag: nu), zodat tijdzones de dag niet verschuiven.
    final today = DateUtils.isSameDay(d, now);
    setState(() => _at = today ? now : DateTime(d.year, d.month, d.day, 12));
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label, String unit, Color color, {String? hint}) =>
        TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            suffixText: unit,
            labelStyle: TextStyle(color: color),
            floatingLabelStyle: TextStyle(color: color),
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: color, width: 2)),
          ),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Text(widget.initial == null ? 'Nieuwe meting' : 'Meting aanpassen',
                style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            TextButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event, size: 18),
              label: Text(_date(_at.millisecondsSinceEpoch)),
            ),
          ]),
          field(_weight, 'Gewicht', 'kg', BabyColors.feed, hint: 'bijv. 4,25'),
          field(_length, 'Lengte', 'cm', BabyColors.sleep, hint: 'bijv. 54,5'),
          field(_head, 'Hoofdomtrek', 'cm', BabyColors.diaper, hint: 'bijv. 37'),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Notitie (optioneel)', hintText: 'bijv. consultatiebureau'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: BabyColors.feed)),
          ],
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Opslaan')),
        ],
      ),
    );
  }
}

// ── De grafiek ──

/// De WHO-percentielcurves voor één maat met de metingen van de baby
/// erover. De x-as loopt van de geboorte tot iets na de laatste meting
/// (minstens 6 maanden, hoogstens 5 jaar).
class GrowthChart extends StatelessWidget {
  const GrowthChart({
    super.key,
    required this.measure,
    required this.sex,
    required this.birthMs,
    required this.measurements,
  });

  final GrowthMeasure measure;
  final BabySex? sex;
  final int? birthMs;
  final List<Measurement> measurements;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _ChartPainter(
        measure: measure,
        standard: sex == null ? null : WhoStandard(measure, sex!),
        points: [
          if (birthMs case final b?)
            for (final m in measurements)
              if (m.value(measure) case final v? when m.atMs >= b) (_ageDays(m.atMs, b), v),
        ],
        color: measureColor(measure),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({required this.measure, required this.standard, required this.points, required this.color});

  final GrowthMeasure measure;
  final WhoStandard? standard;
  final List<(double, double)> points;
  final Color color;

  static const _monthDays = 30.4375;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 40.0, right = 34.0, top = 8.0, bottom = 24.0;
    final w = size.width - left - right, h = size.height - top - bottom;
    if (w <= 0 || h <= 0) return;

    // Bereik van de x-as in maanden.
    final lastDays = points.isEmpty ? 0.0 : points.map((p) => p.$1).reduce(math.max);
    final lastMonths = lastDays / _monthDays;
    final maxMonths = [6, 12, 24, 36, 60].firstWhere((m) => m >= lastMonths + 1, orElse: () => 60);
    final maxDays = maxMonths * _monthDays;

    // Bereik van de y-as: de curves en de metingen.
    var lo = double.infinity, hi = -double.infinity;
    final s = standard;
    if (s != null) {
      for (var d = 0.0; d <= maxDays; d += maxDays / 40) {
        lo = math.min(lo, s.percentileValue(d, 3));
        hi = math.max(hi, s.percentileValue(d, 97));
      }
    }
    for (final p in points) {
      lo = math.min(lo, p.$2);
      hi = math.max(hi, p.$2);
    }
    if (!lo.isFinite) {
      (lo, hi) = switch (measure) {
        GrowthMeasure.weight => (2.0, 10.0),
        GrowthMeasure.length => (45.0, 75.0),
        GrowthMeasure.head => (32.0, 46.0),
      };
    }
    final pad = (hi - lo) * 0.06;
    lo -= pad;
    hi += pad;
    final step = _niceStep((hi - lo) / 6);
    lo = (lo / step).floor() * step;
    hi = (hi / step).ceil() * step;

    double x(double days) => left + days / maxDays * w;
    double y(double v) => top + (1 - (v - lo) / (hi - lo)) * h;

    final grid = Paint()
      ..color = const Color(0x14FFFFFF)
      ..strokeWidth = 1;
    const labelStyle = TextStyle(color: BabyColors.muted, fontSize: 11);

    // Horizontale lijnen met waarden.
    for (var v = lo; v <= hi + step / 2; v += step) {
      canvas.drawLine(Offset(left, y(v)), Offset(left + w, y(v)), grid);
      _text(canvas, formatNumber(v, step < 1 ? 1 : 0), Offset(left - 6, y(v)), labelStyle, align: 1);
    }
    // Verticale lijnen per maand(en), met leeftijd.
    final monthStep = maxMonths <= 6 ? 1 : maxMonths <= 12 ? 2 : maxMonths <= 24 ? 3 : 6;
    for (var m = 0; m <= maxMonths; m += monthStep) {
      final px = x(m * _monthDays);
      canvas.drawLine(Offset(px, top), Offset(px, top + h), grid);
      final label = m == 0 ? '0' : m % 12 == 0 ? '${m ~/ 12} jr' : '$m';
      _text(canvas, label, Offset(px, top + h + 12), labelStyle, align: 0.5);
    }

    // De percentielcurves.
    if (s != null) {
      for (final p in whoPercentiles) {
        final path = Path();
        const n = 80;
        for (var i = 0; i <= n; i++) {
          final d = maxDays * i / n;
          final v = s.percentileValue(d, p);
          i == 0 ? path.moveTo(x(d), y(v)) : path.lineTo(x(d), y(v));
        }
        final mid = p == 50;
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = mid ? 2 : 1.2
            ..color = BabyColors.muted.withValues(alpha: mid ? 0.6 : (p == 3 || p == 97 ? 0.3 : 0.42)),
        );
        _text(canvas, 'P$p', Offset(left + w + 4, y(s.percentileValue(maxDays, p))),
            labelStyle.copyWith(fontSize: 10), align: 0);
      }
    }

    // De metingen van de baby.
    if (points.isNotEmpty) {
      final sorted = [...points]..sort((a, b) => a.$1.compareTo(b.$1));
      final line = Path();
      for (var i = 0; i < sorted.length; i++) {
        final o = Offset(x(sorted[i].$1), y(sorted[i].$2));
        i == 0 ? line.moveTo(o.dx, o.dy) : line.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      );
      for (final p in sorted) {
        canvas.drawCircle(Offset(x(p.$1), y(p.$2)), 4.5, Paint()..color = color);
        canvas.drawCircle(Offset(x(p.$1), y(p.$2)), 2, Paint()..color = BabyColors.card);
      }
    }
  }

  static double _niceStep(double raw) {
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    for (final f in [1, 2, 5, 10]) {
      if (f * mag >= raw) return f * mag;
    }
    return 10 * mag;
  }

  /// Tekst met [align] 0 (links), 0,5 (midden) of 1 (rechts) van [at],
  /// verticaal gecentreerd.
  static void _text(Canvas canvas, String text, Offset at, TextStyle style, {double align = 0}) {
    final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(canvas, Offset(at.dx - tp.width * align, at.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.measure != measure || old.standard?.sex != standard?.sex || old.points != points || old.color != color;
}
