import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'wear_sync.dart';

/// Koppelen aan Atomic en Home Assistant. Eenmalig per toestel.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.state});

  final BabyState state;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final s = widget.state.settings;
  late final _config = TextEditingController(text: s.atomicConfigJson);
  late final _secret = TextEditingController(text: s.agentSecret);
  late final _haUrl = TextEditingController(text: s.haUrl);
  late final _haToken = TextEditingController(text: s.haToken);
  late final _entity = TextEditingController(text: s.cameraEntity);
  late DateTime? _birth =
      s.birthMs == null ? null : DateTime.fromMillisecondsSinceEpoch(s.birthMs!);

  String? _v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    s
      ..atomicConfigJson = _v(_config)
      ..agentSecret = _v(_secret)
      ..birthMs = _birth?.millisecondsSinceEpoch
      ..haUrl = _v(_haUrl)
      ..haToken = _v(_haToken)
      ..cameraEntity = _v(_entity);
    await s.save();
    await widget.state.connect();
    await WearSync.send(s);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Instellingen')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Atomic', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: _config,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Configuratie (uitvoer van babywatch setup)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _secret,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Agent-secret van deze ouder',
            border: OutlineInputBorder(),
          ),
        ),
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
        FilledButton(onPressed: _save, child: const Text('Opslaan en verbinden')),
      ]),
    );
  }
}
