import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'camera_screen.dart';
import 'crop.dart';
import 'ha_camera.dart';
import 'ha_connect.dart';

/// Camera koppelen in vier stappen, zonder iets over te typen:
/// Home Assistant zoeken, inloggen in HA's eigen scherm, camera kiezen op
/// beeld, en de uitsnede op het bedje bevestigen.
class CameraWizard extends StatefulWidget {
  const CameraWizard({super.key, required this.state});
  final BabyState state;

  @override
  State<CameraWizard> createState() => _CameraWizardState();
}

enum _Step { search, login, pick }

class _CameraWizardState extends State<CameraWizard> {
  _Step _step = _Step.search;
  List<HaInstance>? _found;
  final _manual = TextEditingController();
  String? _base;
  String? _token;
  List<HaCameraEntity>? _cameras;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    setState(() {
      _found = null;
      _error = null;
    });
    final found = await discoverHomeAssistant();
    if (mounted) setState(() => _found = found);
  }

  Future<void> _guard(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useManual() => _guard(() async {
        final base = await checkAddress(_manual.text);
        if (base == null) throw HaConnectException('Geen Home Assistant gevonden op dat adres.');
        await _login(base);
      });

  Future<void> _login(String base) async {
    setState(() {
      _base = base;
      _step = _Step.login;
    });
    final token = await loginToHomeAssistant(base);
    final cameras = await listCameras(base, token);
    if (cameras.isEmpty) {
      throw HaConnectException('Ingelogd, maar Home Assistant heeft geen camera\'s. '
          'Voeg eerst de Reolink-integratie toe in HA.');
    }
    setState(() {
      _token = token;
      _cameras = cameras;
      _step = _Step.pick;
    });
  }

  Future<void> _pick(HaCameraEntity cam) async {
    final camera = HaCamera(baseUrl: _base!, token: _token!, entity: cam.entityId);
    final crop = await Navigator.of(context).push<CropRect>(MaterialPageRoute(
      builder: (_) => CropEditor(camera: camera, initial: CropRect.full),
    ));
    if (crop == null) return;
    final s = widget.state.settings
      ..haUrl = _base
      ..haToken = _token
      ..cameraEntity = cam.entityId
      ..cryEntity = cam.cryEntity
      ..crop = crop;
    await s.save();
    await widget.state.sendToWatch();
    widget.state.cameraChanged();
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_step) {
      _Step.search => 'Home Assistant zoeken',
      _Step.login => 'Inloggen',
      _Step.pick => 'Kies de camera',
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        _Steps(_step.index),
        const SizedBox(height: 16),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ),
        if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
        ...switch (_step) {
          _Step.search => _searchStep(),
          _Step.login => _loginStep(),
          _Step.pick => _pickStep(),
        },
      ]),
    );
  }

  List<Widget> _searchStep() {
    final found = _found;
    return [
      const Text('Babywatch toont de camera via je Home Assistant, alleen thuis. '
          'Kies je Home Assistant; je logt daarna in op het vertrouwde scherm van HA.'),
      const SizedBox(height: 16),
      if (found == null)
        const ListTile(leading: CircularProgressIndicator(), title: Text('Zoeken op je netwerk…'))
      else ...[
        for (final ha in found)
          Card(
            child: ListTile(
              leading: const Icon(Icons.home_outlined),
              title: Text(ha.name),
              subtitle: Text(ha.url),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy ? null : () => _guard(() => _login(ha.url)),
            ),
          ),
        if (found.isEmpty)
          const Text('Niets gevonden. Staat je telefoon op het thuiswifi?'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: _search, icon: const Icon(Icons.refresh), label: const Text('Opnieuw zoeken')),
        ),
      ],
      const SizedBox(height: 16),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Zelf een adres opgeven'),
        children: [
          TextField(
            controller: _manual,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'homeassistant.local of 192.168.1.10',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _useManual(),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(onPressed: _busy ? null : _useManual, child: const Text('Verbinden')),
          ),
        ],
      ),
    ];
  }

  List<Widget> _loginStep() => [
        Text('Log in bij Home Assistant ($_base). Babywatch krijgt daarna een eigen token, '
            'dat je in je HA-profiel altijd weer kunt intrekken.'),
        const SizedBox(height: 16),
        if (!_busy)
          FilledButton.icon(
            onPressed: () => _guard(() => _login(_base!)),
            icon: const Icon(Icons.login),
            label: const Text('Opnieuw inloggen'),
          ),
        TextButton(
          onPressed: () => setState(() => _step = _Step.search),
          child: const Text('Andere Home Assistant'),
        ),
      ];

  List<Widget> _pickStep() => [
        const Text('Tik op de camera boven het bedje. Daarna zoomt Babywatch in op de baby.'),
        const SizedBox(height: 16),
        for (final cam in _cameras ?? <HaCameraEntity>[])
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _pick(cam),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: _Thumb(HaCamera(baseUrl: _base!, token: _token!, entity: cam.entityId)),
                ),
                ListTile(
                  title: Text(cam.name),
                  subtitle: cam.cryEntity == null ? null : const Text('Met huildetectie'),
                  trailing: cam.cryEntity == null
                      ? null
                      : const Icon(Icons.hearing, color: BabyColors.sleep),
                ),
              ]),
            ),
          ),
      ];
}

class _Steps extends StatelessWidget {
  const _Steps(this.current);
  final int current;

  @override
  Widget build(BuildContext context) {
    const labels = ['Zoeken', 'Inloggen', 'Camera', 'Uitsnede'];
    return Row(children: [
      for (var i = 0; i < labels.length; i++)
        Expanded(
          child: Column(children: [
            Container(
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              color: i <= current ? BabyColors.sleep : Colors.white24,
            ),
            const SizedBox(height: 4),
            Text(labels[i], style: const TextStyle(fontSize: 12, color: BabyColors.muted)),
          ]),
        ),
    ]);
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb(this.camera);
  final HaCamera camera;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: camera.snapshot(),
      builder: (context, snap) {
        if (snap.hasData) return Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true);
        if (snap.hasError) {
          return const ColoredBox(color: Colors.black26, child: Icon(Icons.videocam_off_outlined));
        }
        return const ColoredBox(color: Colors.black26, child: Center(child: CircularProgressIndicator()));
      },
    );
  }
}
