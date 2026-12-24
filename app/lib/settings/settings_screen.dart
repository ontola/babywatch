import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../camera/camera_overview.dart';
import '../family/members_view.dart';
import '../feedback/feedback_screen.dart';
import '../feedback/reporter.dart';
import '../state.dart';
import '../ui/atomic_place_logo.dart';
import '../ui/theme.dart';
import '../src/rust/api/babywatch.dart' show isInviteLink;
import 'atomic_screen.dart';
import 'vault_screen.dart';
import 'join_screen.dart';
import 'settings.dart';

/// Gezin koppelen (peer-to-peer, zonder server) en Home Assistant instellen.
const _danger = Color(0xFFE5534B);

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});

  final BabyState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final s = widget.state.settings;
  final _parent = TextEditingController();
  final _baby = TextEditingController();
  bool _working = false;
  String? _message;
  late DateTime? _birth =
      s.birthMs == null ? null : DateTime.fromMillisecondsSinceEpoch(s.birthMs!);

  Future<void> _save() async {
    s.birthMs = _birth?.millisecondsSinceEpoch;
    await s.save();
    await widget.state.sendToWatch();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _run(Future<void> Function() job, String done) async {
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      s.birthMs = _birth?.millisecondsSinceEpoch;
      await job();
      _message = done;
    } catch (e) {
      _message = 'Mislukt: $e';
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onState);
    widget.state.loadBaby();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    super.dispose();
  }

  /// De baby komt uit de gedeelde drive; toon wat de andere ouder invulde.
  void _onState() {
    if (!mounted) return;
    final b = widget.state.baby?.birthMs;
    setState(() {
      if (b != null) _birth = DateTime.fromMillisecondsSinceEpoch(b);
    });
  }

  Future<void> _renameBaby() async {
    final c = TextEditingController(text: widget.state.baby?.name ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Naam van de baby'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuleren')),
          FilledButton(onPressed: () => Navigator.of(context).pop(c.text.trim()), child: const Text('Opslaan')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await widget.state.setBaby(name: name);
  }

  void _showInvite() {
    final link = widget.state.inviteLink();
    if (link == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Andere ouder uitnodigen'),
        content: SizedBox(
          width: 280,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Stuur de link, bijvoorbeeld via WhatsApp. Of laat deze code scannen '
                  'met de camera van de andere telefoon.'),
              const SizedBox(height: 12),
              QrImageView(data: link, size: 240, backgroundColor: Colors.white),
              const SizedBox(height: 12),
              const Text('Houd deze telefoon online tot het meedoen klaar is. 7 dagen geldig.',
                  style: TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Klaar'),
          ),
          FilledButton.icon(
            onPressed: () => SharePlus.instance.share(ShareParams(
              text: 'Doe mee met Babywatch: tik op de link op je telefoon.\n$link',
              subject: 'Uitnodiging voor Babywatch',
            )),
            icon: const Icon(Icons.share),
            label: const Text('Deel link'),
          ),
        ],
      ),
    );
  }

  /// In welk gezin dit apparaat zit en met hoeveel apparaten het synct.
  String _familyLine() {
    final st = widget.state;
    final code = st.familyCode;
    final (known, live) = st.familyDevices;
    final devices = known == 0
        ? 'nog geen andere apparaten'
        : '$known ${known == 1 ? 'ander apparaat' : 'andere apparaten'}, $live live';
    return [if (code != null) 'Gezin $code', devices].join(' · ');
  }

  /// Zit dit apparaat in het verkeerde gezin? Met een uitnodiging uit het
  /// goede gezin stap je over.
  Future<void> _joinOther() async {
    final link = await showDialog<String>(
      context: context,
      builder: (context) {
        final c = TextEditingController();
        return AlertDialog(
          title: const Text('Ander gezin openen'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Dit apparaat zit nu in gezin ${widget.state.familyCode ?? ''}. '
                'Maak op een apparaat in het goede gezin een uitnodiging '
                '(Instellingen, Andere ouder uitnodigen) en plak de link hier.'),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              decoration: const InputDecoration(labelText: 'Uitnodigingslink', border: OutlineInputBorder()),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuleren')),
            FilledButton(onPressed: () => Navigator.of(context).pop(c.text.trim()), child: const Text('Openen')),
          ],
        );
      },
    );
    if (link == null || link.isEmpty || !mounted) return;
    if (!isInviteLink(link: link)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Dit is geen Babywatch-uitnodiging.')));
      return;
    }
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => JoinScreen(state: widget.state, link: link)));
  }

  Future<void> _confirmWipe() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Alles wissen?'),
        content: const Text(
            'Het babylog, je sleutel, de camerakoppeling en alle instellingen '
            'verdwijnen van deze telefoon en de app sluit. Andere apparaten van '
            'het gezin houden hun eigen kopie. Je horloge wis je door de '
            'Babywatch-app daar te verwijderen.\n\nDit kan niet ongedaan worden gemaakt.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Annuleren')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Alles wissen'),
          ),
        ],
      ),
    );
    if (sure == true) await Settings.wipeEverything();
  }

  List<Widget> _family(BuildContext context) {
    final title = Text('Gezin', style: Theme.of(context).textTheme.titleMedium);
    if (s.hasAtomic) {
      return [
        title,
        const SizedBox(height: 4),
        const Text('Deze telefoon synct rechtstreeks met de andere apparaten van het gezin.'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.child_care),
          title: Text((widget.state.baby?.name ?? '').isEmpty
              ? 'Baby (nog niet binnen)'
              : widget.state.baby!.name),
          subtitle: Text(_familyLine()),
          trailing: const Icon(Icons.edit_outlined),
          onTap: _renameBaby,
        ),
        const SizedBox(height: 4),
        Text('Wie zitten erin', style: Theme.of(context).textTheme.titleSmall),
        FamilyMembersView(state: widget.state),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            onPressed: _showInvite,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Andere ouder uitnodigen'),
          ),
          TextButton.icon(
            onPressed: _joinOther,
            icon: const Icon(Icons.swap_horiz),
            label: const Text('Ander gezin openen'),
          ),
        ]),
        const SizedBox(height: 8),
        _WatchTile(state: widget.state),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const AtomicPlaceLogo(size: 28),
          title: const Text('Atomic Sync'),
          subtitle: const Text('Account, dit apparaat en gekoppelde apparaten'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => AtomicScreen(state: widget.state))),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.battery_saver_outlined),
          title: const Text('Delen via atomic.place'),
          subtitle: Text(s.sharing ? 'Aan' : 'Uit. Spaart batterij op de achtergrond'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => VaultScreen(state: widget.state)));
            if (mounted) setState(() {});
          },
        ),
      ];
    }
    return [
      title,
      const SizedBox(height: 8),
      TextField(
        controller: _parent,
        decoration: const InputDecoration(labelText: 'Jouw naam', border: OutlineInputBorder()),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _baby,
        decoration: const InputDecoration(labelText: 'Naam van de baby', border: OutlineInputBorder()),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: _working
            ? null
            : () => _run(
                () => widget.state.createFamily(_parent.text.trim(), _baby.text.trim()),
                'Gezin aangemaakt.'),
        child: const Text('Nieuw gezin aanmaken'),
      ),
      const SizedBox(height: 16),
      const Text('Uitgenodigd door de andere ouder? Tik dan op de link die je kreeg, '
          'of scan de code met je camera.',
          style: TextStyle(color: BabyColors.muted)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Instellingen'), actions: [
        if (Reporter.instance.available)
          TextButton.icon(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => FeedbackScreen(from: 'Instellingen'))),
            icon: const Icon(Icons.feedback_outlined),
            label: const Text('Feedback'),
          ),
        const SizedBox(width: 8),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ..._family(context),
        if (_working) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Geboortedatum'),
          subtitle: Text(_birth == null
              ? 'Gebruikt voor de richtwaarden zolang er weinig geschiedenis is'
              : '${_birth!.day}-${_birth!.month}-${_birth!.year}'),
          trailing: const Icon(Icons.cake_outlined),
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(
              context: context,
              firstDate: now.subtract(const Duration(days: 3 * 365)),
              lastDate: now,
              initialDate: _birth ?? now,
            );
            if (d == null) return;
            setState(() => _birth = d);
            if (s.hasAtomic) await widget.state.setBaby(birthMs: d.millisecondsSinceEpoch);
          },
        ),
        const SizedBox(height: 24),
        Text('Camera', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.videocam_outlined),
          title: Text(widget.state.cameras.isEmpty
              ? 'Nog geen camera'
              : widget.state.cameras.map((c) => c.name).join(', ')),
          subtitle: Text(widget.state.settings.haLink == null
              ? 'Gedeeld met het gezin'
              : 'Gedeeld met het gezin. Home Assistant op dit toestel gekoppeld.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => CameraOverview(state: widget.state))),
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _save, child: const Text('Opslaan')),
        const SizedBox(height: 32),
        Text('Privacy', style: Theme.of(context).textTheme.titleMedium),
        if (Reporter.instance.available) CrashReportsSwitch(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_forever_outlined, color: _danger),
          title: const Text('Alles wissen op deze telefoon'),
          subtitle: const Text('Babylog, sleutels, camera en instellingen'),
          onTap: _confirmWipe,
        ),
      ]),
    );
  }
}


/// Het horloge als één regel: model, of het verbonden is en wanneer het
/// laatst synchroniseerde. Alleen een knop als er echt iets te doen is.
class _WatchTile extends StatefulWidget {
  const _WatchTile({required this.state});
  final BabyState state;

  @override
  State<_WatchTile> createState() => _WatchTileState();
}

class _WatchTileState extends State<_WatchTile> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_changed);
    widget.state.checkWatch().catchError((_) {});
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _link() async {
    setState(() => _busy = true);
    final ok = await widget.state.sendToWatch().catchError((_) => false);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Horloge gekoppeld' : 'Geen horloge gevonden'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final w = st.watch;
    final linked = st.settings.linkedWatch;
    final nearby = linked != null && w.watches.contains(linked);
    // Wat echt waar is: live verbonden, of wanneer de laatste sync lukte.
    final sync = st.watchSync;

    final String title;
    final String subtitle;
    Widget? trailing;
    if (linked != null) {
      title = linked;
      subtitle = [
        sync?.label ?? 'Gekoppeld',
        if (!(sync?.live ?? false)) nearby ? 'in de buurt' : 'niet in de buurt',
      ].join(' · ');
      trailing = PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert),
        onSelected: (_) => _link(),
        itemBuilder: (_) => const [PopupMenuItem(value: 'relink', child: Text('Opnieuw koppelen'))],
      );
    } else if (w.installed.isNotEmpty) {
      title = w.installed.first;
      subtitle = 'Babywatch staat erop, nog niet gekoppeld';
      trailing = FilledButton.tonal(onPressed: _busy ? null : _link, child: const Text('Koppelen'));
    } else if (w.watches.isNotEmpty) {
      title = w.watches.first;
      subtitle = 'Installeer Babywatch via de Play Store op je horloge';
    } else {
      title = 'Geen horloge';
      subtitle = 'Werkt met elk Wear OS-horloge (Wear OS 5 of nieuwer)';
    }
    final online = sync?.ok ?? false;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Stack(clipBehavior: Clip.none, children: [
        const Icon(Icons.watch_outlined),
        if (linked != null)
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: online ? BabyColors.diaper : BabyColors.feed,
                shape: BoxShape.circle,
                border: Border.all(color: BabyColors.surface, width: 1.5),
              ),
            ),
          ),
      ]),
      title: Text(title),
      subtitle: Text(subtitle, style: const TextStyle(color: BabyColors.muted)),
      trailing: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : trailing,
    );
  }
}
