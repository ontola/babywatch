import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/close_screen.dart';
import '../ui/theme.dart';
import 'crop_editor.dart';
import 'cameras.dart';
import 'crop.dart';
import 'discovery.dart';
import 'ha_camera.dart';
import 'ha_connect.dart';
import 'reolink.dart';

/// Camera toevoegen. Zoekt tegelijk naar Reolink-camera's en Home Assistant
/// op het thuisnetwerk.
///
/// - Reolink: één keer het beheerderswachtwoord van de camera; Babywatch
///   maakt daarmee een gastaccount dat alleen kan kijken en bewaart alleen
///   dat, in het gezin. Andere toestellen van het gezin kijken dan meteen mee.
/// - Home Assistant: inloggen op HA's eigen scherm, camera kiezen op beeld.
///   Het HA-token blijft op dit toestel.
///
/// Met [haOnly] koppelt hij alleen Home Assistant op dit toestel, voor een
/// HA-camera die het gezin al heeft.
class CameraWizard extends StatefulWidget {
  const CameraWizard({super.key, required this.state, this.haOnly = false});
  final BabyState state;
  final bool haOnly;

  @override
  State<CameraWizard> createState() => _CameraWizardState();
}

enum _Step { search, reolinkLogin, haLogin, pick }

class _CameraWizardState extends State<CameraWizard> {
  _Step _step = _Step.search;
  List<HaInstance>? _foundHa;
  List<NetworkCamera>? _foundCameras;
  final _manual = TextEditingController();
  final _adminUser = TextEditingController(text: 'admin');
  final _adminPassword = TextEditingController();
  NetworkCamera? _reolink;
  String? _base;
  String? _token;
  List<HaCameraEntity>? _cameras;
  String? _error;
  bool _busy = false;
  bool _showPassword = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _manual.dispose();
    _adminUser.dispose();
    _adminPassword.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _foundHa = null;
      _foundCameras = widget.haOnly ? const [] : null;
      _error = null;
    });
    await Future.wait([
      discoverHomeAssistant().then((f) {
        if (mounted) setState(() => _foundHa = f);
      }),
      if (!widget.haOnly)
        discoverCameras().then((f) {
          // Al gekoppelde camera's niet nog eens aanbieden.
          final known = {for (final c in widget.state.cameras) c.host};
          if (mounted) setState(() => _foundCameras = [for (final d in f) if (!known.contains(d.host)) d]);
        }),
    ]);
  }

  Future<void> _guard(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      _error = friendlyCameraError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Een adres intypen: Reolink of Home Assistant, wat er ook zit.
  Future<void> _useManual() => _guard(() async {
        final input = _manual.text.trim();
        final host = input.replaceFirst(RegExp(r'^https?://'), '').replaceAll(RegExp(r'/.*$'), '');
        if (!widget.haOnly && host.isNotEmpty && await isReolink(host)) {
          _openReolink(NetworkCamera(host: host, reolink: true));
          return;
        }
        final base = await checkAddress(input);
        if (base == null) {
          throw HaConnectException(widget.haOnly
              ? 'Geen Home Assistant gevonden op dat adres.'
              : 'Geen Reolink of Home Assistant gevonden op dat adres.');
        }
        await _loginHa(base);
      });

  void _openReolink(NetworkCamera d) => setState(() {
        _reolink = d;
        _step = _Step.reolinkLogin;
        _error = null;
      });

  Future<void> _connectReolink() => _guard(() async {
        final d = _reolink!;
        final guest = await createReolinkGuest(d.host, _adminUser.text.trim(), _adminPassword.text);
        _adminPassword.clear();
        // Huilen gaat (voorlopig) via Home Assistant, als dit toestel dat heeft.
        final cry = await _cryFromHa(guest.name);
        await _finish(CameraSpec(
          name: guest.name,
          kind: CameraKind.reolink,
          host: guest.host,
          user: guest.user,
          password: guest.password,
          rtspPort: guest.rtspPort,
          rtspMain: guest.rtspMain,
          rtspSub: guest.rtspSub,
          scheme: guest.scheme,
          certSha256: guest.certSha256,
          cryEntity: cry,
        ));
      });

  /// De huilsensor in HA die bij deze camera hoort, op naam.
  Future<String?> _cryFromHa(String name) async {
    final ha = widget.state.settings.haLink;
    if (ha == null) return null;
    try {
      final cams = await listCameras(ha.url, ha.token);
      final withCry = [for (final c in cams) if (c.cryEntity != null) c];
      final wanted = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
      for (final c in withCry) {
        final n = c.name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
        if (n.contains(wanted) || wanted.contains(n)) return c.cryEntity;
      }
      final sensors = {for (final c in withCry) c.cryEntity};
      return sensors.length == 1 ? sensors.first : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loginHa(String base) async {
    setState(() {
      _base = base;
      _step = _Step.haLogin;
    });
    final token = await loginToHomeAssistant(base);
    // HA hoort bij dit toestel: bewaren, nooit in het gezin.
    final s = widget.state.settings
      ..haUrl = base
      ..haToken = token;
    await s.save();
    await widget.state.haChanged();
    if (widget.haOnly) {
      if (mounted) closeScreen(context, true);
      return;
    }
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

  Future<void> _pickHa(HaCameraEntity cam) => _finish(CameraSpec(
        name: cam.name,
        kind: CameraKind.homeAssistant,
        entity: cam.entityId,
        cryEntity: cam.cryEntity,
      ));

  /// Uitsnede op het bedje kiezen en opslaan in het gezin.
  Future<void> _finish(CameraSpec spec) async {
    final source = sourceFor(spec, widget.state.settings.haLink)!;
    if (!mounted) return;
    final crop = await Navigator.of(context).push<CropRect>(MaterialPageRoute(
      builder: (_) => CropEditor(camera: source, initial: CropRect.full),
    ));
    if (crop == null) return;
    await widget.state.saveCamera(spec.copyWith(crop: crop));
    if (mounted) closeScreen(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_step) {
      _Step.search => widget.haOnly ? 'Home Assistant koppelen' : 'Camera toevoegen',
      _Step.reolinkLogin => 'Reolink koppelen',
      _Step.haLogin => 'Inloggen',
      _Step.pick => 'Kies de camera',
    };
    return PopScope(
      canPop: _step == _Step.search,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => (_step = _Step.search, _error = null));
      },
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ),
          if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
          ...switch (_step) {
            _Step.search => _searchStep(),
            _Step.reolinkLogin => _reolinkStep(),
            _Step.haLogin => _haLoginStep(),
            _Step.pick => _pickStep(),
          },
        ]),
      ),
    );
  }

  List<Widget> _searchStep() {
    final ha = _foundHa;
    final cameras = _foundCameras;
    final searching = ha == null || cameras == null;
    return [
      Text(widget.haOnly
          ? 'Kies je Home Assistant en log in op het vertrouwde scherm van HA. '
              'De koppeling blijft op dit toestel.'
          : 'Babywatch zoekt camera\'s op je thuisnetwerk. Een Reolink koppel je '
              'rechtstreeks; daarna kijkt het hele gezin mee. Andere camera\'s gaan '
              '(nog) via Home Assistant.'),
      const SizedBox(height: 16),
      for (final d in cameras ?? const <NetworkCamera>[])
        Card(
          child: ListTile(
            leading: const Icon(Icons.videocam_outlined),
            title: Text(d.label),
            subtitle: Text(!d.reolink
                ? '${d.host}. Rechtstreeks koppelen kan nog niet; via Home Assistant wel.'
                : d.indoor
                    ? '${d.host}. Binnencamera, waarschijnlijk je babycamera'
                    : d.host),
            trailing: d.reolink ? const Icon(Icons.chevron_right) : null,
            enabled: d.reolink,
            onTap: _busy || !d.reolink ? null : () => _openReolink(d),
          ),
        ),
      for (final h in ha ?? const <HaInstance>[])
        Card(
          child: ListTile(
            leading: const Icon(Icons.home_outlined),
            title: Text(h.name),
            subtitle: Text('Home Assistant, ${h.url}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _busy ? null : () => _guard(() => _loginHa(h.url)),
          ),
        ),
      if (searching)
        const ListTile(leading: CircularProgressIndicator(), title: Text('Zoeken op je netwerk…'))
      else ...[
        if (ha.isEmpty && cameras.isEmpty)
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
            decoration: InputDecoration(
              hintText: widget.haOnly ? 'homeassistant.local of 192.168.1.10' : '192.168.1.20',
              border: const OutlineInputBorder(),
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

  List<Widget> _reolinkStep() => [
        Text('Log één keer in met het beheerdersaccount van de camera (${_reolink!.host}). '
            'Babywatch maakt daarmee een eigen gastaccount dat alleen kan kijken, '
            'en vergeet dit wachtwoord meteen.'),
        const SizedBox(height: 16),
        TextField(
          controller: _adminUser,
          decoration: const InputDecoration(labelText: 'Gebruiker', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _adminPassword,
          obscureText: !_showPassword,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Wachtwoord van de camera',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
          ),
          onSubmitted: (_) => _busy ? null : _connectReolink(),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _connectReolink,
          child: const Padding(padding: EdgeInsets.all(12), child: Text('Koppelen')),
        ),
        TextButton(
          onPressed: () => setState(() => (_step = _Step.search, _error = null)),
          child: const Text('Andere camera'),
        ),
      ];

  List<Widget> _haLoginStep() => [
        Text('Log in bij Home Assistant ($_base). Babywatch krijgt een eigen token op dit '
            'toestel, dat je in je HA-profiel altijd weer kunt intrekken. Het gaat niet '
            'naar de rest van het gezin.'),
        const SizedBox(height: 16),
        if (!_busy)
          FilledButton.icon(
            onPressed: () => _guard(() => _loginHa(_base!)),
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
              onTap: () => _guard(() => _pickHa(cam)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: _Thumb(HaCamera(baseUrl: _base!, token: _token!, entity: cam.entityId).snapshot),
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

class _Thumb extends StatelessWidget {
  const _Thumb(this.snapshot);
  final Future<Uint8List> Function() snapshot;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: snapshot(),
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
