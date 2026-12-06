import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../camera/camera_wizard.dart';
import '../state.dart';
import 'atomic_screen.dart';
import '../ui/theme.dart';

/// Gezin koppelen (peer-to-peer, zonder server) en Home Assistant instellen.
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

  Future<void> _openWizard() async {
    await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => CameraWizard(state: widget.state)));
    if (mounted) setState(() {});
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
          subtitle: const Text('Gedeeld met de andere ouder'),
          trailing: const Icon(Icons.edit_outlined),
          onTap: _renameBaby,
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            onPressed: _showInvite,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Andere ouder uitnodigen'),
          ),
        ]),
        const SizedBox(height: 8),
        _WatchTile(state: widget.state),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.hub_outlined),
          title: const Text('Atomic'),
          subtitle: const Text('Account, dit apparaat en gekoppelde apparaten'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => AtomicScreen(state: widget.state))),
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
      appBar: AppBar(title: const Text('Instellingen')),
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
        if (s.hasCamera)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.videocam_outlined),
            title: Text(s.cameraEntity!),
            subtitle: Text(s.cryEntity == null
                ? 'Via Home Assistant'
                : 'Via Home Assistant, met huildetectie'),
            trailing: TextButton(onPressed: _openWizard, child: const Text('Opnieuw koppelen')),
          )
        else
          FilledButton.tonalIcon(
            onPressed: _openWizard,
            icon: const Icon(Icons.videocam_outlined),
            label: const Text('Camera koppelen'),
          ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _save, child: const Text('Opslaan')),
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

  static String _ago(int ms) {
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return 'zojuist';
    if (d.inHours < 1) return '${d.inMinutes} min geleden';
    if (d.inDays < 1) return '${d.inHours} uur geleden';
    return '${d.inDays} dagen geleden';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final w = st.watch;
    final linked = st.settings.linkedWatch;
    final nearby = linked != null && w.watches.contains(linked);
    // Het horloge is ook een Iroh-apparaat ("Horloge"): daar komt de laatste sync vandaan.
    final peer = st.family?.node.peers.known.where((p) => p.name.toLowerCase().contains('horloge')).firstOrNull;
    final synced = peer?.lastSynced?.millisecondsSinceEpoch;

    final String title;
    final String subtitle;
    Widget? trailing;
    if (linked != null) {
      title = linked;
      final parts = <String>[
        if (peer?.live == true) 'Live verbonden' else if (nearby) 'In de buurt' else 'Niet in de buurt',
        if (synced != null) 'laatst gesynct ${_ago(synced)}',
      ];
      subtitle = parts.join(' · ');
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
      subtitle = 'Werkt met een Galaxy Watch';
    }
    final online = peer?.live == true || nearby;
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
                color: online ? BabyColors.diaper : BabyColors.muted,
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
