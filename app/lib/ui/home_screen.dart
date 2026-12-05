import 'package:material_ui/material_ui.dart';

import '../camera/camera_screen.dart';
import '../settings/settings_screen.dart';
import '../src/rust/api/babywatch.dart';
import '../state.dart';
import 'edit_times.dart';
import 'need_meter.dart';
import 'smart_button.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});

  final BabyState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final d = state.dashboard;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Babywatch'),
            actions: [
              if (state.settings.hasCamera)
                IconButton(
                  tooltip: 'Camera',
                  icon: const Icon(Icons.videocam_outlined),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CameraScreen(state: state))),
                ),
              IconButton(
                tooltip: 'Instellingen',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SettingsScreen(state: state))),
              ),
            ],
          ),
          body: d == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: state.refresh,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (d.source == 'demo')
                        const _Banner(
                            'Voorbeelddata. Maak in Instellingen een gezin aan om echt te loggen.'),
                      if (state.error != null) _Banner(state.error!),
                      if (state.crying == true)
                        Card(
                          color: Colors.red.withValues(alpha: 0.2),
                          margin: const EdgeInsets.only(bottom: 16),
                          child: ListTile(
                            leading: const Icon(Icons.hearing, color: Colors.redAccent),
                            title: const Text('Baby huilt'),
                            subtitle: const Text('Volgens de huildetectie van de camera'),
                            trailing: const Icon(Icons.videocam_outlined),
                            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => CameraScreen(state: state))),
                          ),
                        ),
                      _WatchCard(state),
                      Row(children: [
                        for (final f in d.faces)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: SmartButton(
                                face: f,
                                busy: state.busy,
                                onPressed: () => state.press(f.button),
                              ),
                            ),
                          ),
                      ]),
                      const SizedBox(height: 20),
                      NeedMeter(
                        label: 'Voeding',
                        need: d.feed,
                        color: BabyColors.feed,
                      ),
                      const SizedBox(height: 12),
                      NeedMeter(
                        label: 'Slaapje',
                        need: d.sleep,
                        color: BabyColors.sleep,
                      ),
                      const SizedBox(height: 12),
                      _SleepTotals(d),
                      const SizedBox(height: 24),
                      Text('Vandaag',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      for (final e in d.events.where((e) => !state.hidden.contains(e.id)).take(20))
                        _EventTile(e, state),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

String hm(int minutes) => '${minutes ~/ 60}u${(minutes % 60).toString().padLeft(2, '0')}';

class _SleepTotals extends StatelessWidget {
  const _SleepTotals(this.d);
  final Dashboard d;

  @override
  Widget build(BuildContext context) {
    final diaper = d.diaperAgoMinutes;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _Stat('Slaap 6 uur', hm(d.slept6h())),
            _Stat('Slaap 24 uur', hm(d.sleptLast24HMinutes.toInt())),
            _Stat('Luier', diaper == null ? '--' : '${hm(diaper.toInt())} geleden'),
          ],
        ),
      ),
    );
  }
}

extension on Dashboard {
  int slept6h() => sleptLast6HMinutes.toInt();
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      Text(label, style: const TextStyle(fontSize: 12, color: BabyColors.muted)),
    ]);
  }
}

/// Eén regel in de tijdlijn. Wegswipen verwijdert hem meteen; een melding
/// biedt "Ongedaan maken" voor als het per ongeluk was.
class _EventTile extends StatelessWidget {
  const _EventTile(this.e, this.state);
  final EventDto e;
  final BabyState state;

  Future<void> _deleted(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await state.delete(e.id)) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Entry verwijderd'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Ongedaan maken',
          onPressed: () => state.restore(e.id),
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final start = DateTime.fromMillisecondsSinceEpoch(e.startMs.toInt());
    String t(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final (icon, color, label) = switch (e.kind) {
      'feed' => (Icons.local_drink_outlined, BabyColors.feed, 'Gegeten'),
      'sleep' => (Icons.bedtime_outlined, BabyColors.sleep, 'Slaap'),
      _ => (Icons.baby_changing_station_outlined, BabyColors.diaper, 'Luier'),
    };
    final end = e.endMs;
    final when = e.kind == 'sleep'
        ? end == null
            ? 'sinds ${t(start)}'
            : '${t(start)} tot ${t(DateTime.fromMillisecondsSinceEpoch(end.toInt()))}'
        : t(start);
    return Dismissible(
      key: ValueKey(e.id),
      onDismissed: (_) => _deleted(context),
      background: const _DeleteBackground(Alignment.centerLeft),
      secondaryBackground: const _DeleteBackground(Alignment.centerRight),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: () => editTimes(context, state, e),
        leading: Icon(icon, color: color),
        title: Text(label),
        trailing: Text(when, style: const TextStyle(color: BabyColors.muted)),
      ),
    );
  }
}

/// Wijst op de horloge-app: installeren, koppelen, of laten zien dat het
/// horloge gekoppeld is.
class _WatchCard extends StatelessWidget {
  const _WatchCard(this.state);
  final BabyState state;

  @override
  Widget build(BuildContext context) {
    final w = state.watch;
    final linked = state.settings.linkedWatch;
    final (String title, String body, Widget? action) = switch (w) {
      _ when linked != null && w.installed.contains(linked) =>
        ('Horloge gekoppeld', '$linked toont de knoppen en de camera op de watchface.', null),
      _ when w.installed.isNotEmpty && state.settings.hasAtomic => (
          'Horloge koppelen',
          'Babywatch staat op ${w.installed.first}. Koppel het om daar te loggen.',
          FilledButton.tonal(onPressed: state.sendToWatch, child: const Text('Koppelen')),
        ),
      _ when w.installed.isNotEmpty =>
        ('Horloge gevonden', 'Maak eerst een gezin aan in Instellingen, dan koppelt je horloge vanzelf.', null),
      _ when w.watches.isNotEmpty => (
          'Ook op je horloge',
          'Installeer Babywatch op ${w.watches.first} via de Play Store op je horloge. '
              'Je krijgt een watchface met de knoppen en het camerabeeld; hij koppelt vanzelf.',
          TextButton(onPressed: state.checkWatch, child: const Text('Opnieuw zoeken')),
        ),
      _ => (
          'Heb je een Galaxy Watch?',
          'Babywatch heeft een watchface met de drie knoppen en het camerabeeld.',
          null,
        ),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        leading: Icon(linked != null && w.installed.contains(linked) ? Icons.watch : Icons.watch_outlined,
            color: BabyColors.sleep),
        title: Text(title),
        subtitle: Text(body),
        trailing: action,
        isThreeLine: body.length > 60,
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
  const _Banner(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(text, style: const TextStyle(color: BabyColors.muted)),
    );
  }
}
