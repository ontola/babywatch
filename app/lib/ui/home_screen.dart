import 'package:material_ui/material_ui.dart';

import '../camera/camera_card.dart';
import '../camera/cry_timeline.dart';
import '../monitor/monitor_screen.dart';
import '../settings/battery.dart';
import '../settings/settings_screen.dart';
import '../settings/welcome_screen.dart';
import '../src/rust/api/babywatch.dart';
import '../state.dart';
import 'actions.dart';
import 'baby_icons.dart';
import 'day_strip.dart';
import 'edit_times.dart';
import 'sleep_screen.dart';
import 'sleep_stats.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});

  final BabyState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (state.welcome) return WelcomeScreen(state: state);
        final d = state.dashboard;
        final linked = state.settings.linkedWatch;
        final watchLinked = linked != null && state.watch.installed.contains(linked);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Babywatch'),
            actions: [
              if (watchLinked)
                Builder(builder: (context) {
                  // Niet "gekoppeld", maar of de sync echt loopt.
                  final sync = state.watchSync;
                  final ok = sync?.ok ?? false;
                  final text = sync?.label ?? 'Gekoppeld';
                  return IconButton(
                    tooltip: '$linked: $text',
                    icon: Badge(
                      backgroundColor: Colors.transparent,
                      label: Icon(ok ? Icons.check_circle : Icons.sync_problem,
                          size: 12, color: ok ? BabyColors.diaper : BabyColors.feed),
                      child: const Icon(Icons.watch_outlined),
                    ),
                    onPressed: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(ok
                          ? '$linked: $text.'
                          : '$linked synct niet: ${text[0].toLowerCase()}${text.substring(1)}. '
                              'Open Babywatch op het horloge om opnieuw te verbinden.'),
                      behavior: SnackBarBehavior.floating,
                    )),
                  );
                }),
              IconButton(
                tooltip: 'Analyse',
                icon: const Icon(Icons.bar_chart_rounded),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SleepScreen(state: state))),
              ),
              IconButton(
                tooltip: 'Instellingen',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SettingsScreen(state: state))),
              ),
            ],
          ),
          body: state.phase == StartPhase.failed
              ? _StartFailed(state)
              : d == null
              ? const _Starting()
              : _HomeBody(state: state, d: d, watchLinked: watchLinked),
        );
      },
    );
  }
}

/// Het hoofdscherm. Op de telefoon (smal) één kolom met de camera bovenaan.
/// Op een breed scherm, zoals een tablet in landscape, staat de camera zo
/// groot als past links en scrollt de rest ernaast. Op een tablet in portrait
/// blijft het één kolom, maar met een groter beeld en niet overal volle breedte.
class _HomeBody extends StatelessWidget {
  const _HomeBody({required this.state, required this.d, required this.watchLinked});

  final BabyState state;
  final Dashboard d;
  final bool watchLinked;

  /// Breder dan dit en liggend: twee kolommen.
  static const _twoPaneWidth = 720.0;

  /// Minimale breedte van de rechterkolom met de knoppen en de log.
  static const _sideMin = 380.0;
  static const _sideMax = 560.0;

  List<Widget> _side(BuildContext context, {required bool withCamera, double cameraSize = 300}) => [
        if (d.source == 'demo')
          GestureDetector(
            onTap: () => state.setBrowsing(false),
            child: const _Banner('Voorbeelddata. Tik hier om in te loggen of een gezin te beginnen.'),
          ),
        if (state.error != null)
          GestureDetector(onTap: state.refresh, child: _Banner(state.error!, warn: true)),
        if (state.backgroundRestricted && state.settings.hasAtomic)
          GestureDetector(
            onTap: BatterySettings.open,
            child: const _Banner(
                'Sync loopt alleen als de app open is: de batterij staat op Beperkt. '
                'Tik hier, kies Batterij en zet hem op Onbeperkt.',
                warn: true),
          ),
        // Actieve babyfoon: live status en meeluisteren, boven de camera.
        MonitorHomeCards(state: state),
        if (withCamera) CameraCard(state: state, size: cameraSize),
        CryHistory(
          state: state,
          builder: (context, cry) => TrackCards(
            d: d,
            hidden: state.hidden,
            busy: state.busy,
            onPress: (b) async {
              final messenger = ScaffoldMessenger.of(context);
              final note = await state.press(b);
              if (note == null) return;
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(note)));
            },
            cry: cry,
          ),
        ),
        const SizedBox(height: 20),
        Text('Vandaag', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final e in state.visibleEvents.take(5)) _EventTile(e, state),
        if (state.visibleEvents.length > 5)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => LogScreen(state: state))),
              icon: const Icon(Icons.history),
              label: const Text('Toon alles'),
            ),
          ),
        ActionList(state: state, watchLinked: watchLinked),
      ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final h = c.maxHeight;
      final hasCamera = state.mainSource != null;
      if (w >= _twoPaneWidth && w > h && hasCamera) {
        // Camera links, zo groot als de hoogte toelaat; rechts minstens _sideMin.
        const pad = 16.0;
        final camera = (h - 2 * pad).clamp(200.0, w - _sideMin - 3 * pad);
        final side = (w - camera - 3 * pad).clamp(_sideMin, _sideMax);
        // Wat overblijft gaat naar de randen, zodat het geheel in het midden staat.
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(pad, pad, 0, pad),
            child: CameraCard(state: state, size: camera, margin: EdgeInsets.zero),
          ),
          SizedBox(
            width: side + 2 * pad,
            child: RefreshIndicator(
              onRefresh: state.refresh,
              child: ListView(
                padding: const EdgeInsets.all(pad),
                children: _side(context, withCamera: false),
              ),
            ),
          ),
          const Spacer(),
        ]);
      }
      // Eén kolom. Op de telefoon precies zoals altijd (camera 300 breed);
      // op een tablet een groter beeld en de inhoud niet breder dan 640.
      final tablet = w >= 600;
      final list = ListView(
        padding: tablet
            ? EdgeInsets.symmetric(horizontal: ((w - 640) / 2).clamp(16.0, double.infinity), vertical: 16)
            : const EdgeInsets.all(16),
        children: _side(context, withCamera: true, cameraSize: tablet ? 520 : 300),
      );
      return RefreshIndicator(onRefresh: state.refresh, child: list);
    });
  }
}

/// De hele log op een eigen pagina. ListView.builder bouwt alleen de regels
/// die in beeld komen, dus de lijst scrollt soepel hoe lang hij ook wordt.
/// Een kopje per dag, omdat de regels zelf alleen de tijd tonen.
class LogScreen extends StatelessWidget {
  const LogScreen({super.key, required this.state});

  final BabyState state;

  static const _days = ['maandag', 'dinsdag', 'woensdag', 'donderdag', 'vrijdag', 'zaterdag', 'zondag'];
  static const _months = ['jan', 'feb', 'mrt', 'apr', 'mei', 'jun', 'jul', 'aug', 'sep', 'okt', 'nov', 'dec'];

  static DateTime _day(EventDto e) {
    final d = DateTime.fromMillisecondsSinceEpoch(e.startMs.toInt());
    return DateTime(d.year, d.month, d.day);
  }

  static String _dayLabel(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Vandaag';
    if (diff == 1) return 'Gisteren';
    final name = _days[day.weekday - 1];
    return '${name[0].toUpperCase()}${name.substring(1)} ${day.day} ${_months[day.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Log')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final events = state.visibleEvents;
          if (events.isEmpty) {
            return const Center(
                child: Text('Nog niets gelogd', style: TextStyle(color: BabyColors.muted)));
          }
          return RefreshIndicator(
            onRefresh: state.refresh,
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: events.length,
              itemBuilder: (context, i) {
                final e = events[i];
                final day = _day(e);
                final first = i == 0 || _day(events[i - 1]) != day;
                final tile = _EventTile(e, state);
                if (!first) return tile;
                return Column(
                  key: ValueKey('day-${e.id}'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 8 : 20, bottom: 4),
                      child: Text(_dayLabel(day),
                          style: Theme.of(context).textTheme.titleMedium),
                    ),
                    tile,
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Laadscherm tijdens het opstarten, zodat er nooit een leeg scherm staat.
class _Starting extends StatelessWidget {
  const _Starting();

  @override
  Widget build(BuildContext context) => const Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Babywatch start op...', style: TextStyle(color: BabyColors.muted)),
        ]),
      );
}

/// Opstarten mislukt: zeg wat er mis ging en laat het opnieuw proberen.
class _StartFailed extends StatelessWidget {
  const _StartFailed(this.state);

  final BabyState state;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 48, color: BabyColors.feed),
            const SizedBox(height: 16),
            const Text('Babywatch kon niet starten', style: TextStyle(fontSize: 18)),
            const SizedBox(height: 8),
            Text(state.startError ?? '', textAlign: TextAlign.center,
                style: const TextStyle(color: BabyColors.muted)),
            const SizedBox(height: 24),
            FilledButton(onPressed: state.start, child: const Text('Opnieuw proberen')),
          ]),
        ),
      );
}

String hm(int minutes) => '${minutes ~/ 60}u${(minutes % 60).toString().padLeft(2, '0')}';

/// Eén regel in de tijdlijn. Wegswipen verwijdert hem meteen; de knop
/// "Ongedaan maken" rechtsonder zet hem even terug.
class _EventTile extends StatelessWidget {
  const _EventTile(this.e, this.state);
  final EventDto e;
  final BabyState state;

  Future<void> _deleted(BuildContext context) async {
    final overlay = Overlay.of(context);
    if (!await state.delete(e.id)) return;
    _UndoButton.show(overlay, () => state.restore(e.id));
  }

  @override
  Widget build(BuildContext context) {
    final start = DateTime.fromMillisecondsSinceEpoch(e.startMs.toInt());
    String t(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final (icon, color, label) = switch (e.kind) {
      'feed' => (BabyGlyph.bottle, BabyColors.feed, 'Eten'),
      'sleep' => (BabyGlyph.moon, BabyColors.sleep, 'Slapen'),
      _ => (BabyGlyph.diaper, BabyColors.diaper, 'Luier'),
    };
    final end = e.endMs;
    // Elke tijd is een eigen tikvlak: bij slaap meteen begin of eind wijzigen.
    Widget chip(String text, {bool isEnd = false}) => _TimeChip(
          text,
          onTap: () => editTimes(context, state, e, end: isEnd),
        );
    const sep = Padding(
      padding: EdgeInsets.symmetric(horizontal: 4),
      child: Text('tot', style: TextStyle(color: BabyColors.muted)),
    );
    final Widget when = e.kind == 'sleep'
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            chip(t(start)),
            sep,
            end == null
                ? chip('nu', isEnd: true)
                : chip(t(DateTime.fromMillisecondsSinceEpoch(end.toInt())), isEnd: true),
          ])
        : chip(t(start));
    return Dismissible(
      key: ValueKey(e.id),
      onDismissed: (_) => _deleted(context),
      background: const _DeleteBackground(Alignment.centerLeft),
      secondaryBackground: const _DeleteBackground(Alignment.centerRight),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: () => editTimes(context, state, e),
        leading: BabyIcon(icon, color: color),
        title: Text.rich(TextSpan(text: label, children: [
          if (e.kind == 'sleep')
            TextSpan(
              text: '  ${shortDuration(((end?.toInt() ?? nowMs()) - e.startMs.toInt()) ~/ 60000)}',
              style: const TextStyle(
                  color: BabyColors.sleep, fontFeatures: [FontFeature.tabularFigures()]),
            ),
          // Subtiel wie het logde; tik voor wanneer en op welk apparaat.
          if (state.loggedByName(e.id) case final who?)
            TextSpan(
              text: '  $who',
              style: const TextStyle(color: BabyColors.muted, fontSize: 12),
            ),
        ])),
        trailing: when,
      ),
    );
  }
}

/// Een tijd in de lijst die je los kunt aantikken: subtiel vlakje eromheen
/// en een tikvlak van minstens 48 pt hoog.
class _TimeChip extends StatelessWidget {
  const _TimeChip(this.text, {required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Groot tikvlak (48 hoog) zonder Center of minHeight: binnen de trailing
    // van een ListTile liep die layout vast en bleef het scherm leeg.
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Container(
          constraints: const BoxConstraints(minWidth: 52),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0x14FFFFFF),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Color(0xFFE6E8EC), fontFeatures: [FontFeature.tabularFigures()])),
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

class _Banner extends StatelessWidget {
  const _Banner(this.text, {this.warn = false});
  final String text;

  /// Een fout: met icoon en in de oranje kleur, zodat hij opvalt.
  final bool warn;

  @override
  Widget build(BuildContext context) {
    if (!warn) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text, style: const TextStyle(color: BabyColors.muted)),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.sync_problem, size: 18, color: BabyColors.feed),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(color: BabyColors.feed))),
      ]),
    );
  }
}

/// Duidelijke "Ongedaan maken"-knop rechtsonder, vier seconden zichtbaar.
class _UndoButton {
  static OverlayEntry? _current;

  static void show(OverlayState overlay, VoidCallback onUndo) {
    _current?.remove();
    late final OverlayEntry entry;
    void close() {
      if (_current == entry) _current = null;
      if (entry.mounted) entry.remove();
    }

    entry = OverlayEntry(
      builder: (context) => Positioned(
        right: 16,
        bottom: MediaQuery.of(context).viewPadding.bottom + 16,
        child: FloatingActionButton.extended(
          heroTag: null,
          backgroundColor: Colors.white,
          foregroundColor: BabyColors.surface,
          elevation: 6,
          onPressed: () {
            onUndo();
            close();
          },
          icon: const Icon(Icons.undo),
          label: const Text('Ongedaan maken', style: TextStyle(fontWeight: FontWeight.w600)),
        ),
      ),
    );
    _current = entry;
    overlay.insert(entry);
    Future.delayed(const Duration(seconds: 4), close);
  }
}
