import 'package:material_ui/material_ui.dart';

import '../camera/camera_wizard.dart';
import '../monitor/monitor_hub.dart';
import '../monitor/monitor_screen.dart';
import '../settings/settings_screen.dart';
import '../state.dart';
import 'theme.dart';

/// Onderaan het hoofdscherm: wat je nog kunt gebruiken maar nog niet doet,
/// elk als één actie in dezelfde stijl. Wat al werkt verdwijnt uit de lijst.
class ActionList extends StatelessWidget {
  const ActionList({super.key, required this.state, required this.watchLinked});

  final BabyState state;
  final bool watchLinked;

  List<Widget> _actions(BuildContext context) {
    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    final main = state.mainCamera;
    return [
      if (state.dashboard?.source == 'demo')
        ActionTile(
          icon: Icons.family_restroom,
          title: 'Gezin beginnen',
          body: 'Log echt bij en deel het met je partner en je horloge.',
          action: 'Beginnen',
          onTap: () => state.setBrowsing(false),
        ),
      if (state.cameras.isEmpty)
        ActionTile(
          icon: Icons.videocam_outlined,
          title: 'Camera toevoegen',
          body: 'Zie je baby hier en op je horloge.',
          action: 'Toevoegen',
          onTap: () => open(CameraWizard(state: state)),
        )
      else if (main != null && state.mainSource == null)
        ActionTile(
          icon: Icons.home_outlined,
          title: 'Meekijken met ${main.name}',
          body: 'Deze camera gaat via Home Assistant. Koppel HA op dit toestel.',
          action: 'Koppelen',
          onTap: () => open(CameraWizard(state: state, haOnly: true)),
        ),
      if (state.settings.hasAtomic) _monitorAction(open),
      if (!watchLinked) _watchAction(),
      if (state.settings.hasAtomic && state.baby != null && state.baby!.birthMs == null)
        ActionTile(
          icon: Icons.cake_outlined,
          title: 'Geboortedatum invullen',
          body: 'Dan passen de richtwaarden bij de leeftijd.',
          action: 'Invullen',
          onTap: () => open(SettingsScreen(state: state)),
        ),
    ];
  }

  Widget _monitorAction(void Function(Widget) open) {
    final hub = MonitorHub.of(state);
    return ListenableBuilder(listenable: hub, builder: (context, _) => _monitorTile(hub, open));
  }

  ActionTile _monitorTile(MonitorHub hub, void Function(Widget) open) {
    final active = hub.active;
    final own = hub.own;
    return ActionTile(
      icon: Icons.child_care,
      title: own != null
          ? 'Deze telefoon is de babyfoon'
          : active.isNotEmpty
              ? 'Babyfoon: ${active.first.name}'
              : 'Telefoon als babyfoon',
      body: own != null
          ? 'Tik om de babyfoon te openen of te stoppen.'
          : active.isNotEmpty
              ? 'Luister mee en zie of het stil is.'
              : 'Leg een oude telefoon bij het bedje en luister hier mee.',
      action: active.isNotEmpty && own == null ? 'Luisteren' : 'Openen',
      onTap: () => open(MonitorHubScreen(state: state)),
    );
  }

  ActionTile _watchAction() {
    final w = state.watch;
    const icon = Icons.watch_outlined;
    return switch (w) {
      _ when w.installed.isNotEmpty && state.settings.hasAtomic => ActionTile(
          icon: icon,
          title: 'Horloge koppelen',
          body: 'Babywatch staat op ${w.installed.first}.',
          action: 'Koppelen',
          onTap: state.sendToWatch,
        ),
      _ when w.installed.isNotEmpty => const ActionTile(
          icon: icon,
          title: 'Horloge gevonden',
          body: 'Begin eerst een gezin, dan koppelt het horloge vanzelf.',
        ),
      _ when w.watches.isNotEmpty => ActionTile(
          icon: icon,
          title: 'Ook op je horloge',
          body: 'Installeer Babywatch via de Play Store op ${w.watches.first}.',
          action: 'Opnieuw kijken',
          onTap: state.checkWatch,
        ),
      _ => const ActionTile(
          icon: icon,
          title: 'Ook op je horloge',
          body: 'Knoppen en camerabeeld op elk Wear OS-horloge (Wear OS 4 of nieuwer).',
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final actions = _actions(context);
    if (actions.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 24),
      Text('Meer uit Babywatch', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      for (final a in actions) Padding(padding: const EdgeInsets.only(bottom: 8), child: a),
    ]);
  }
}

/// Eén actie: rond icoon, titel, uitleg en (als er iets te doen is) een
/// knop. De hele tegel is tikbaar.
class ActionTile extends StatelessWidget {
  const ActionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const color = BabyColors.sleep;
    return Material(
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
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body, style: const TextStyle(fontSize: 13, color: BabyColors.muted)),
              ]),
            ),
            if (action != null && onTap != null) ...[
              const SizedBox(width: 8),
              FilledButton.tonal(onPressed: onTap, child: Text(action!)),
            ],
          ]),
        ),
      ),
    );
  }
}
