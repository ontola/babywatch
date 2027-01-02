import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';
import 'camera_fullscreen.dart';
import 'camera_status.dart';
import 'crop_editor.dart';
import 'camera_wizard.dart';
import 'cameras.dart';
import 'reolink.dart';
import 'crop.dart';

/// Alle camera's van het gezin, met een los beeld per camera en wat dit
/// toestel ermee kan. Tik voor live beeld; via het menu hoofdcamera maken,
/// de uitsnede aanpassen of verwijderen.
class CameraOverview extends StatefulWidget {
  const CameraOverview({super.key, required this.state});
  final BabyState state;

  @override
  State<CameraOverview> createState() => _CameraOverviewState();
}

class _CameraOverviewState extends State<CameraOverview> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_changed);
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _add({bool haOnly = false}) => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CameraWizard(state: widget.state, haOnly: haOnly)));

  Future<void> _remove(CameraSpec c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${c.name} verwijderen?'),
        content: const Text('De camera verdwijnt voor het hele gezin.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuleren')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Verwijderen')),
        ],
      ),
    );
    if (ok == true) await _try(() => widget.state.removeCamera(c));
  }

  Future<void> _crop(CameraSpec c, CameraSource source) async {
    final crop = await Navigator.of(context).push<CropRect>(MaterialPageRoute(
        builder: (_) => CropEditor(camera: source, initial: c.crop)));
    if (crop != null) await _try(() => widget.state.saveCamera(c.copyWith(crop: crop)));
  }

  Future<void> _try(Future<void> Function() job) async {
    try {
      await job();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyCameraError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final main = state.mainCamera;
    final cameras = [...state.cameras]..sort((a, b) => a.name.compareTo(b.name));
    final ha = state.settings.haLink;
    return Scaffold(
      appBar: AppBar(title: const Text("Camera's")),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('Camera toevoegen'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
        if (cameras.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Text('Nog geen camera. Voeg er een toe; het hele gezin kijkt dan mee.',
                textAlign: TextAlign.center, style: TextStyle(color: BabyColors.muted)),
          ),
        for (final c in cameras)
          _CameraTile(
            key: ValueKey(c.key),
            camera: c,
            source: state.sourceOf(c),
            isMain: c.key == main?.key,
            haHere: ha != null,
            onOpen: (source) => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CameraFullscreen(state: state, camera: c))),
            onLinkHa: () => _add(haOnly: true),
            onMain: () => _try(() => state.makeMain(c)),
            onCrop: (source) => _crop(c, source),
            onRemove: () => _remove(c),
          ),
        const SizedBox(height: 16),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.home_outlined),
          title: const Text('Home Assistant op dit toestel'),
          subtitle: Text(ha == null
              ? 'Niet gekoppeld. Nodig voor camera\'s via HA en voor huilmeldingen.'
              : '${ha.url}. Alleen op dit toestel, niet in het gezin.'),
          trailing: ha == null
              ? TextButton(onPressed: () => _add(haOnly: true), child: const Text('Koppelen'))
              : TextButton(
                  onPressed: () => _try(() async {
                    state.settings
                      ..haUrl = null
                      ..haToken = null;
                    await state.settings.save();
                    await state.haChanged();
                  }),
                  child: const Text('Loskoppelen'),
                ),
        ),
      ]),
    );
  }
}

class _CameraTile extends StatefulWidget {
  const _CameraTile({
    super.key,
    required this.camera,
    required this.source,
    required this.isMain,
    required this.haHere,
    required this.onOpen,
    required this.onLinkHa,
    required this.onMain,
    required this.onCrop,
    required this.onRemove,
  });

  final CameraSpec camera;
  final CameraSource? source;
  final bool isMain;
  final bool haHere;
  final void Function(CameraSource source) onOpen;
  final VoidCallback onLinkHa;
  final VoidCallback onMain;
  final void Function(CameraSource source) onCrop;
  final VoidCallback onRemove;

  @override
  State<_CameraTile> createState() => _CameraTileState();
}

class _CameraTileState extends State<_CameraTile> {
  Uint8List? _frame;
  DateTime? _frameAt;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    // Alleen als je kijkt: de engine draait ook op de achtergrond door.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!BabyState.inView || !mounted) return;
      if (_frame != null) setState(() {}); // De leeftijd van het beeld loopt door.
      _load();
    });
  }

  @override
  void didUpdateWidget(_CameraTile old) {
    super.didUpdateWidget(old);
    if (old.source?.key != widget.source?.key) {
      _frame = null;
      _frameAt = null;
      _error = null;
      _load();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final s = widget.source;
    if (s == null) return;
    try {
      final f = await s.snapshot();
      if (mounted && s.key == widget.source?.key) setState(() => (_frame = f, _frameAt = DateTime.now(), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyCameraError(e));
    }
  }

  String get _status {
    final c = widget.camera;
    if (widget.source == null) return 'Via Home Assistant. Koppel HA op dit toestel om mee te kijken.';
    if (_error != null) return 'Niet bereikbaar. Alleen thuis te zien.';
    final cry = c.kind == CameraKind.reolink || (c.cryEntity != null && widget.haHere)
        ? ', met huildetectie'
        : '';
    return '${c.kindLabel}$cry';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.camera;
    final source = widget.source;
    final status = CameraStatus.of(live: false, frameAt: _frameAt, error: _error);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: source == null ? widget.onLinkHa : () => widget.onOpen(source),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: _frame != null
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      StaleFilter(
                        stale: status.stale,
                        child: Image.memory(_frame!, fit: BoxFit.cover, gaplessPlayback: true),
                      ),
                      // Hier staan losse beelden; alleen iets zeggen als ze oud zijn.
                      if (status.stale)
                        Positioned(
                          left: 8,
                          top: 8,
                          right: 8,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: CameraStatusChip(status: status),
                          ),
                        ),
                    ],
                  )
                : ColoredBox(
                    color: Colors.black26,
                    child: Center(
                      child: source == null
                          ? const Icon(Icons.home_outlined, color: BabyColors.muted)
                          : _error != null
                              ? const Icon(Icons.videocam_off_outlined, color: BabyColors.muted)
                              : const CircularProgressIndicator(),
                    ),
                  ),
          ),
          ListTile(
            title: Row(children: [
              Flexible(child: Text(c.name, overflow: TextOverflow.ellipsis)),
              if (widget.isMain) ...[
                const SizedBox(width: 8),
                const Icon(Icons.star, size: 18, color: BabyColors.feed),
              ],
            ]),
            subtitle: Text(_status),
            trailing: PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'main' => widget.onMain(),
                'crop' => widget.onCrop(source!),
                'remove' => widget.onRemove(),
                _ => null,
              },
              itemBuilder: (_) => [
                if (!widget.isMain)
                  const PopupMenuItem(value: 'main', child: Text('Hoofdcamera maken')),
                if (source != null)
                  const PopupMenuItem(value: 'crop', child: Text('Uitsnede op het bedje')),
                const PopupMenuItem(value: 'remove', child: Text('Verwijderen')),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
