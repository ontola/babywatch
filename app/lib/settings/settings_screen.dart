import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../state.dart';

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
  final _invite = TextEditingController();
  bool _working = false;
  String? _message;
  late final _haUrl = TextEditingController(text: s.haUrl);
  late final _haToken = TextEditingController(text: s.haToken);
  late final _entity = TextEditingController(text: s.cameraEntity);
  late DateTime? _birth =
      s.birthMs == null ? null : DateTime.fromMillisecondsSinceEpoch(s.birthMs!);

  String? _v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    s
      ..birthMs = _birth?.millisecondsSinceEpoch
      ..haUrl = _v(_haUrl)
      ..haToken = _v(_haToken)
      ..cameraEntity = _v(_entity);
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

  void _showInvite() {
    final invite = widget.state.inviteJson();
    if (invite == null) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Uitnodiging'),
        content: SizedBox(
          width: 280,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            QrImageView(data: invite, size: 260, backgroundColor: Colors.white),
            const SizedBox(height: 12),
            const Text(
                'Laat de andere ouder deze code scannen, of kopieer de tekst. '
                'Houd deze telefoon open tot het koppelen klaar is. 7 dagen geldig.'),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: invite)),
            child: const Text('Kopieer tekst'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Klaar'),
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
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            onPressed: _showInvite,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Andere ouder uitnodigen'),
          ),
          OutlinedButton.icon(
            onPressed: () => _run(
                () async {
                  if (!await widget.state.sendToWatch()) throw 'geen horloge gevonden';
                },
                'Horloge gekoppeld.'),
            icon: const Icon(Icons.watch),
            label: const Text('Horloge koppelen'),
          ),
        ]),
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
      const Text('Of: de andere ouder heeft je uitgenodigd'),
      const SizedBox(height: 8),
      TextField(
        controller: _invite,
        maxLines: 3,
        decoration: const InputDecoration(
          labelText: 'Uitnodiging (geplakte tekst)',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        onPressed: _working
            ? null
            : () => _run(
                () => widget.state.acceptInvite(_parent.text.trim(), _invite.text.trim()),
                'Uitnodiging aangenomen.'),
        child: const Text('Uitnodiging aannemen'),
      ),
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
            if (d != null) setState(() => _birth = d);
          },
        ),
        const SizedBox(height: 24),
        Text('Camera via Home Assistant', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: _haUrl,
          decoration: const InputDecoration(
            labelText: 'Home Assistant-adres',
            hintText: 'http://homeassistant.local:8123',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _haToken,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Long-lived access token',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _entity,
          decoration: const InputDecoration(
            labelText: 'Camera-entity',
            hintText: 'camera.kinderkamer_fluent',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _save, child: const Text('Opslaan')),
      ]),
    );
  }
}
