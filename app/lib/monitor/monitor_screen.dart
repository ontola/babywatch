import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state.dart';
import '../ui/day_strip.dart';
import '../ui/theme.dart';
import 'baby_monitor.dart';
import 'monitor_hub.dart';
import 'monitor_listener.dart';
import 'monitor_platform.dart';
import 'monitor_protocol.dart';
import 'sound_detector.dart';

String _clock(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
}

String _stateLine(SoundState s, int since) => switch (s) {
      SoundState.quiet => 'Stil sinds ${_clock(since)}',
      SoundState.noise => 'Geluid sinds ${_clock(since)}',
      SoundState.crying => 'Huilt sinds ${_clock(since)}',
    };

Color _stateColor(SoundState s) => switch (s) {
      SoundState.quiet => BabyColors.sleep,
      SoundState.noise => BabyColors.feed,
      SoundState.crying => const Color(0xFFFF6B6B),
    };

/// Overzicht: de babyfoons van het gezin, en deze telefoon als babyfoon.
class MonitorHubScreen extends StatefulWidget {
  const MonitorHubScreen({super.key, required this.state});
  final BabyState state;

  @override
  State<MonitorHubScreen> createState() => _MonitorHubScreenState();
}

class _MonitorHubScreenState extends State<MonitorHubScreen> {
  MonitorHub get hub => MonitorHub.of(widget.state);

  @override
  void initState() {
    super.initState();
    hub.load();
  }

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Future<void> _startOwn() async {
    final name = await showDialog<String>(context: context, builder: (_) => const _StartDialog());
    if (name == null || !mounted) return;
    if (!await MonitorPlatform.requestMic()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Babywatch mag de microfoon niet gebruiken. Zet het aan bij de app-instellingen.')));
      return;
    }
    final err = await hub.startOwn(name);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    _open(BabyMonitorScreen(hub: hub));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Babyfoon')),
      body: ListenableBuilder(
        listenable: hub,
        builder: (context, _) {
          final own = hub.own;
          final active = hub.active;
          final stopped = [for (final m in hub.monitors) if (!m.active) m];
          return RefreshIndicator(
            onRefresh: hub.load,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (own != null)
                _Card(
                  icon: Icons.mic,
                  title: 'Deze telefoon is de babyfoon',
                  body: '${own.detector.state.label}, ${own.listenerCount} verbonden',
                  action: 'Openen',
                  onTap: () => _open(BabyMonitorScreen(hub: hub)),
                ),
              for (final m in active) _monitorCard(m),
              if (active.isEmpty && own == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Leg een oude telefoon, of die van je partner of opa, bij het bedje en zet '
                    'daar Babywatch als babyfoon aan. Hier luister je dan mee en zie je of het '
                    'stil is. Die telefoon moet wel in jullie gezin zitten.',
                    style: TextStyle(color: BabyColors.muted),
                  ),
                ),
              if (own == null) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: MonitorPlatform.supported ? _startOwn : null,
                  icon: const Icon(Icons.mic_none),
                  label: const Text('Deze telefoon als babyfoon gebruiken'),
                ),
              ],
              if (stopped.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('Gestopt', style: Theme.of(context).textTheme.titleSmall),
                for (final m in stopped)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(m.name),
                    subtitle: Text('Gestopt om ${_clock(m.at)}'),
                    trailing: IconButton(
                      tooltip: 'Vergeten',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => hub.forget(m),
                    ),
                  ),
              ],
            ]),
          );
        },
      ),
    );
  }

  Widget _monitorCard(MonitorSpec m) {
    final l = hub.listeners[m.node];
    final hb = l?.last;
    final body = switch ((l, hb)) {
      (null, _) => 'Aan sinds ${_clock(m.at)}',
      (final l?, _) when l.link == LinkState.lost => 'Niet bereikbaar',
      (_, final hb?) => _stateLine(hb.state, hb.since),
      _ => 'Verbinden...',
    };
    return _Card(
      icon: l?.listening == true ? Icons.volume_up : Icons.child_care,
      title: m.name,
      body: body,
      action: l == null ? 'Volgen' : 'Openen',
      onTap: () {
        hub.listenTo(m);
        _open(MonitorListenScreen(hub: hub, spec: m));
      },
    );
  }
}

class _StartDialog extends StatefulWidget {
  const _StartDialog();

  @override
  State<_StartDialog> createState() => _StartDialogState();
}

class _StartDialogState extends State<_StartDialog> {
  final _name = TextEditingController(text: 'Babyfoon');

  @override
  void initState() {
    super.initState();
    // Standaard de naam van deze telefoon, zolang er nog niet getypt is.
    MonitorPlatform.deviceName().then((n) {
      if (n != null && mounted && _name.text == 'Babyfoon') _name.text = n;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Babyfoon aanzetten'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Naam')),
        const SizedBox(height: 16),
        const Text(
          'Leg de telefoon bij het bedje, aan de lader, op de wifi. Het scherm mag uit. '
          'Het geluid gaat alleen naar je gezin en wordt nergens bewaard.',
          style: TextStyle(color: BabyColors.muted, fontSize: 13),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuleren')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _name.text.trim().isEmpty ? 'Babyfoon' : _name.text.trim()),
          child: const Text('Aanzetten'),
        ),
      ],
    );
  }
}

/// Het scherm van de babyfoon zelf: donker, het niveau, wie er luistert.
class BabyMonitorScreen extends StatelessWidget {
  const BabyMonitorScreen({super.key, required this.hub});
  final MonitorHub hub;

  Future<void> _stop(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Babyfoon stoppen?'),
        content: const Text('Wie meeluistert krijgt dan een melding.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Doorgaan')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Stoppen')),
        ],
      ),
    );
    if (ok != true) return;
    await hub.stopOwn();
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, title: const Text('Babyfoon')),
      body: ListenableBuilder(
        listenable: hub,
        builder: (context, _) {
          final BabyMonitor? m = hub.own;
          if (m == null) {
            return const Center(child: Text('De babyfoon staat uit.', style: TextStyle(color: BabyColors.muted)));
          }
          final d = m.detector;
          final b = m.battery;
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Spacer(),
              Text(_stateLine(d.state, d.since == 0 ? nowMs() : d.since),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: _stateColor(d.state))),
              const SizedBox(height: 24),
              LevelMeter(level: m.level, floor: d.floor, color: _stateColor(d.state)),
              const SizedBox(height: 24),
              Text(
                switch ((m.listenerCount, m.audioListenerCount)) {
                  (0, _) => 'Nog niemand verbonden',
                  (final n, 0) => '$n verbonden, niemand luistert mee',
                  (final n, final a) => '$n verbonden, $a luistert mee',
                },
                textAlign: TextAlign.center,
                style: const TextStyle(color: BabyColors.muted),
              ),
              if (m.micError != null) ...[
                const SizedBox(height: 12),
                Text(m.micError!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF6B6B))),
              ],
              if (b != null && !b.charging) ...[
                const SizedBox(height: 12),
                Text('Leg de telefoon aan de lader (batterij ${b.level}%).',
                    textAlign: TextAlign.center, style: const TextStyle(color: BabyColors.feed)),
              ],
              const Spacer(),
              OutlinedButton(onPressed: () => _stop(context), child: const Text('Babyfoon stoppen')),
            ]),
          );
        },
      ),
    );
  }
}

/// Luisteren naar één babyfoon.
class MonitorListenScreen extends StatelessWidget {
  const MonitorListenScreen({super.key, required this.hub, required this.spec});
  final MonitorHub hub;
  final MonitorSpec spec;

  @override
  Widget build(BuildContext context) {
    final l = hub.listenTo(spec);
    return Scaffold(
      appBar: AppBar(title: Text(spec.name), actions: [
        TextButton(
          onPressed: () async {
            await hub.stopListening(spec.node);
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Niet meer volgen'),
        ),
      ]),
      body: ListenableBuilder(
        listenable: l,
        builder: (context, _) {
          final hb = l.last;
          final state = hb?.state ?? SoundState.quiet;
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (l.alarm)
                Material(
                  color: const Color(0xFF5A1A1A),
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Text('De babyfoon is niet bereikbaar',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('${spec.name} geeft al even geen teken. Ga even kijken.'),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: l.dismissAlarm, child: const Text('Alarm stoppen')),
                    ]),
                  ),
                ),
              const Spacer(),
              Text(
                switch (l.link) {
                  _ when hb == null && l.link != LinkState.lost => 'Verbinden...',
                  LinkState.lost => 'Niet bereikbaar',
                  _ => _stateLine(state, hb!.since),
                },
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                    color: l.link == LinkState.lost ? const Color(0xFFFF6B6B) : _stateColor(state)),
              ),
              const SizedBox(height: 24),
              LevelMeter(
                level: hb?.level ?? -96,
                floor: hb?.floor ?? -60,
                color: _stateColor(state),
              ),
              const SizedBox(height: 16),
              if (hb != null)
                Text(
                  [
                    if (hb.battery != null && hb.battery! >= 0)
                      'Batterij ${hb.battery}%${hb.charging == true ? ', laadt' : ', laadt niet'}',
                    if (hb.listeners > 1) '${hb.listeners} verbonden',
                  ].join(' · '),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: BabyColors.muted),
                ),
              if (hb?.micError != null)
                Text('Microfoon: ${hb!.micError}',
                    textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF6B6B))),
              if (l.error != null && l.link != LinkState.live)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(l.error!,
                      textAlign: TextAlign.center, style: const TextStyle(color: BabyColors.muted, fontSize: 12)),
                ),
              const Spacer(),
              SizedBox(
                height: 64,
                child: FilledButton.icon(
                  onPressed: () => l.setListening(!l.listening),
                  icon: Icon(l.listening ? Icons.volume_off : Icons.volume_up),
                  label: Text(l.listening ? 'Geluid uit' : 'Meeluisteren', style: const TextStyle(fontSize: 18)),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Je volgt deze babyfoon ook als je dit scherm sluit. Valt hij weg, dan gaat er een alarm.',
                textAlign: TextAlign.center,
                style: TextStyle(color: BabyColors.muted, fontSize: 12),
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// Geluidsniveau als balk, met een streepje op de ruisvloer.
class LevelMeter extends StatelessWidget {
  const LevelMeter({super.key, required this.level, required this.floor, required this.color});
  final double level;
  final double floor;
  final Color color;

  static double _pos(double db) => ((db + 90) / 80).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 20,
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        return Stack(children: [
          Container(
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: w * _pos(level),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
          ),
          Positioned(
            left: (w * _pos(floor)).clamp(0, w - 2),
            top: 0,
            bottom: 0,
            child: Container(width: 2, color: color.withValues(alpha: 0.5)),
          ),
        ]);
      }),
    );
  }
}

/// Kleine kaart in dezelfde stijl als de acties.
class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.title, required this.body, this.action, this.onTap});
  final IconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const color = BabyColors.sleep;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: color.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: color.withValues(alpha: 0.18)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(children: [
              Icon(icon, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(body, style: const TextStyle(fontSize: 13, color: BabyColors.muted)),
                ]),
              ),
              if (action != null && onTap != null) FilledButton.tonal(onPressed: onTap, child: Text(action!)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Bovenaan het hoofdscherm, boven de camera: elke actieve babyfoon van het
/// gezin met zijn live status, en meeluisteren in één tik. Verbindt vanzelf.
/// Is deze telefoon zelf de babyfoon, dan staat dat er ook.
class MonitorHomeCards extends StatelessWidget {
  const MonitorHomeCards({super.key, required this.state});
  final BabyState state;

  @override
  Widget build(BuildContext context) {
    final hub = MonitorHub.of(state);
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final own = hub.own;
        final active = hub.active;
        // Na deze frame: nieuwe babyfoons volgen, gestopte loslaten.
        // (listenTo en stopListening melden een wijziging; niet tijdens build.)
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (state.family == null) return;
          for (final m in active) {
            if (hub.listeners[m.node] == null) hub.listenTo(m);
          }
          for (final node in hub.listeners.keys.toList()) {
            if (!active.any((m) => m.node == node)) hub.stopListening(node);
          }
        });
        if (state.family == null) return const SizedBox.shrink();
        // Alleen babyfoons die echt aan staan; een gestopte verdwijnt.
        final visible = [
          for (final m in active)
            if (!(hub.listeners[m.node]?.absent ?? false)) m,
        ];
        // Nog geen babyfoon aan: dezelfde kaart, om deze telefoon aan te zetten.
        if (own == null && visible.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: BabyColors.sleep.withValues(alpha: 0.06),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: BabyColors.sleep.withValues(alpha: 0.18)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => startBabyfoon(context, hub),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Row(children: [
                    const Icon(Icons.mic_none, color: BabyColors.muted),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text('Babyfoon staat uit',
                          style: TextStyle(fontSize: 15, color: BabyColors.muted)),
                    ),
                    FilledButton.tonal(
                      onPressed: () => startBabyfoon(context, hub),
                      child: const Text('Deze telefoon'),
                    ),
                  ]),
                ),
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(children: [
            if (own != null) _OwnMonitorCard(hub: hub, m: own),
            if (visible.isNotEmpty) const _FullScreenHint(),
            for (final m in visible)
              _LiveMonitorCard(
                spec: m,
                listener: hub.listeners[m.node],
              ),
            if (own == null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => startBabyfoon(context, hub),
                  icon: const Icon(Icons.mic_none, size: 18),
                  label: const Text('Deze telefoon als babyfoon'),
                ),
              ),
          ]),
        );
      },
    );
  }
}

class _LiveMonitorCard extends StatelessWidget {
  const _LiveMonitorCard({required this.spec, required this.listener});
  final MonitorSpec spec;
  final MonitorListener? listener;

  @override
  Widget build(BuildContext context) {
    final l = listener;
    return ListenableBuilder(
      listenable: l ?? const _Never(),
      builder: (context, _) {
        final hb = l?.last;
        final sound = hb?.state ?? SoundState.quiet;
        final lost = l?.link == LinkState.lost;
        final color = lost ? const Color(0xFFFF6B6B) : _stateColor(sound);
        final line = switch (l?.link) {
          LinkState.lost => 'Niet bereikbaar',
          _ when hb == null => 'Verbinden...',
          _ => _stateLine(sound, hb.since),
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: color.withValues(alpha: lost ? 0.18 : 0.08),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: color.withValues(alpha: 0.3)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: l == null ? null : () => l.setListening(!l.listening),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(children: [
                  Icon(Icons.mic_none, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(spec.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: BabyColors.muted)),
                      const SizedBox(height: 2),
                      Text(line,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: color)),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 8,
                        child: LevelMeter(level: hb?.level ?? -96, floor: hb?.floor ?? -60, color: color),
                      ),
                      if (hb?.history case final h?) ...[
                        const SizedBox(height: 8),
                        SoundDots(history: h),
                      ],
                    ]),
                  ),
                  const SizedBox(width: 10),
                  if (l != null && l.alarm)
                    FilledButton(onPressed: l.dismissAlarm, child: const Text('Alarm uit'))
                  else
                    IconButton.filledTonal(
                      tooltip: l?.listening == true ? 'Geluid uit' : 'Meeluisteren',
                      iconSize: 28,
                      onPressed: l == null ? null : () => l.setListening(!l.listening),
                      icon: Icon(l?.listening == true ? Icons.volume_up : Icons.headphones),
                    ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Een Listenable die nooit iets meldt, voor een kaart zonder verbinding.
class _Never implements Listenable {
  const _Never();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

/// Deze telefoon wordt de babyfoon, zonder apart scherm: naam kiezen,
/// microfoon toestaan, aan. De status staat daarna bovenaan het hoofdscherm.
const _babyfoonNameKey = 'babyfoonName';
const _stopAskedKey = 'babyfoonStopAsked';

Future<void> startBabyfoon(BuildContext context, MonitorHub hub) async {
  if (hub.own != null) return;
  // De eerste keer een naam kiezen; daarna meteen aan met dezelfde naam.
  final prefs = await SharedPreferences.getInstance();
  var name = prefs.getString(_babyfoonNameKey);
  if (name == null) {
    if (!context.mounted) return;
    name = await showDialog<String>(context: context, builder: (_) => const _StartDialog());
    if (name == null) return;
    await prefs.setString(_babyfoonNameKey, name);
  }
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (!await MonitorPlatform.requestMic()) {
    messenger.showSnackBar(const SnackBar(
        content: Text('Babywatch mag de microfoon niet gebruiken. Zet het aan bij de app-instellingen.')));
    return;
  }
  final err = await hub.startOwn(name);
  messenger.showSnackBar(SnackBar(content: Text(err ?? 'De babyfoon staat aan.')));
}

/// Vraagt even of de babyfoon echt uit moet, en zet hem dan uit.
Future<void> stopBabyfoon(BuildContext context, MonitorHub hub) async {
  // Alleen de eerste keer vragen; daarna meteen stoppen.
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_stopAskedKey) == true) {
    await hub.stopOwn();
    return;
  }
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Babyfoon stoppen?'),
      content: const Text('Wie meeluistert krijgt dan een melding.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Doorgaan')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Stoppen')),
      ],
    ),
  );
  if (ok != true) return;
  await prefs.setBool(_stopAskedKey, true);
  await hub.stopOwn();
}

/// Deze telefoon als babyfoon, op het hoofdscherm: status, niveau, wie er
/// meeluistert, en stoppen.
class _OwnMonitorCard extends StatelessWidget {
  const _OwnMonitorCard({required this.hub, required this.m});
  final MonitorHub hub;
  final BabyMonitor m;

  @override
  Widget build(BuildContext context) {
    final d = m.detector;
    final color = _stateColor(d.state);
    final b = m.battery;
    final info = [
      switch ((m.listenerCount, m.audioListenerCount)) {
        (0, _) => 'Nog niemand verbonden',
        (final n, 0) => '$n verbonden',
        (final n, final a) => '$n verbonden, $a luistert mee',
      },
      if (b != null && !b.charging) 'leg hem aan de lader (${b.level}%)',
      if (m.micError != null) 'microfoon: ${m.micError}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: color.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: color.withValues(alpha: 0.3)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(children: [
            Icon(Icons.mic, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Deze telefoon is de babyfoon (${m.name})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: BabyColors.muted)),
                const SizedBox(height: 2),
                Text(_stateLine(d.state, d.since == 0 ? nowMs() : d.since),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: color)),
                const SizedBox(height: 8),
                SizedBox(height: 8, child: LevelMeter(level: m.level, floor: d.floor, color: color)),
                const SizedBox(height: 8),
                SoundDots(history: m.history),
                const SizedBox(height: 6),
                Text(info, style: const TextStyle(fontSize: 12, color: BabyColors.muted)),
              ]),
            ),
            const SizedBox(width: 10),
            OutlinedButton(onPressed: () => stopBabyfoon(context, hub), child: const Text('Stoppen')),
          ]),
        ),
      ),
    );
  }
}

/// De afgelopen 12 uur van de babyfoon als stipjes, net als bij de camera:
/// hoe langer het huilen in een kwartier, hoe voller de stip.
class SoundDots extends StatelessWidget {
  const SoundDots({super.key, required this.history});
  final SoundHistory history;

  @override
  Widget build(BuildContext context) {
    final now = nowMs();
    final end = (SoundHistory.slotOf(now) + 1) * SoundHistory.slotMs;
    return DotStrip(
      values: history.values(now),
      color: CryRow.color,
      fromMs: end - SoundHistory.slots * SoundHistory.slotMs,
      toMs: end,
    );
  }
}

/// Zonder toestemming kan het alarmscherm niet over alles heen komen
/// (Android 14+). Dan hier een knop om dat aan te zetten.
class _FullScreenHint extends StatefulWidget {
  const _FullScreenHint();

  @override
  State<_FullScreenHint> createState() => _FullScreenHintState();
}

class _FullScreenHintState extends State<_FullScreenHint> with WidgetsBindingObserver {
  bool _allowed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Terug uit de instellingen: opnieuw kijken.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final ok = await MonitorPlatform.fullScreenAllowed();
    if (mounted && ok != _allowed) setState(() => _allowed = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed) return const SizedBox.shrink();
    return _Card(
      icon: Icons.warning_amber,
      title: 'Alarmscherm staat uit',
      body: 'Valt de babyfoon weg, dan moet het alarm over alles heen komen. Zet dat aan.',
      action: 'Aanzetten',
      onTap: MonitorPlatform.openFullScreenSettings,
    );
  }
}
