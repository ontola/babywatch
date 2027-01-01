import 'package:atomic_sync_flutter/atomic_sync_flutter.dart' show DriveInfo;
import 'package:material_ui/material_ui.dart';

import '../atomic/family_store.dart';

/// Regel in de instellingen voor Atomic-drives die niet bij het gezin horen
/// maar wel ruimte innemen. Zonder zulke drives is er niets te zien.
class OtherDrivesTile extends StatefulWidget {
  const OtherDrivesTile({super.key, required this.family});
  final FamilyStore family;

  @override
  State<OtherDrivesTile> createState() => _OtherDrivesTileState();
}

class _OtherDrivesTileState extends State<OtherDrivesTile> {
  List<DriveInfo> _drives = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final drives = await widget.family.otherDrives();
      if (mounted) setState(() => _drives = drives);
    } catch (_) {}
  }

  Future<void> _choose() async {
    final chosen = await showDialog<List<String>>(
        context: context, builder: (_) => OtherDrivesDialog(drives: _drives));
    if (chosen == null || chosen.isEmpty || !mounted) return;
    setState(() => _busy = true);
    String message;
    try {
      final gone = await widget.family.dropDrives(chosen);
      message = gone.skipped.isEmpty
          ? 'Verwijderd van dit toestel. De ruimte komt vrij als Babywatch opnieuw start.'
          : '${gone.skipped.length} niet verwijderd: daar staan nog wijzigingen in '
              'die niet verstuurd zijn.';
    } catch (e) {
      message = 'Verwijderen mislukt: $e';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_drives.isEmpty) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.folder_off_outlined),
      title: const Text('Andere Atomic-drives op dit toestel'),
      subtitle: Text(_busy
          ? 'Bezig met verwijderen'
          : '${_drives.length} gevonden. Babywatch gebruikt ze niet.'),
      onTap: _busy ? null : _choose,
    );
  }
}

/// Kiest welke drives weg mogen; geeft hun adressen terug.
class OtherDrivesDialog extends StatefulWidget {
  const OtherDrivesDialog({super.key, required this.drives});
  final List<DriveInfo> drives;

  @override
  State<OtherDrivesDialog> createState() => _OtherDrivesDialogState();
}

class _OtherDrivesDialogState extends State<OtherDrivesDialog> {
  final Set<String> _chosen = {};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Van dit toestel verwijderen?'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(shrinkWrap: true, children: [
          const Text('Andere toestellen en servers houden hun eigen kopie. Babywatch kan '
              'niet zien of die er is. Vink aan wat weg mag.'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _chosen.length == widget.drives.length,
            title: const Text('Alles'),
            onChanged: (on) => setState(() {
              _chosen.clear();
              if (on == true) _chosen.addAll([for (final d in widget.drives) d.subject]);
            }),
          ),
          const Divider(),
          for (final d in widget.drives)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _chosen.contains(d.subject),
              title: Text(d.name.isEmpty ? 'Zonder naam' : d.name),
              subtitle: Text(d.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
              onChanged: (on) => setState(
                  () => on == true ? _chosen.add(d.subject) : _chosen.remove(d.subject)),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuleren')),
        FilledButton(
          onPressed: _chosen.isEmpty ? null : () => Navigator.pop(context, _chosen.toList()),
          child: Text(_chosen.isEmpty ? 'Verwijder' : 'Verwijder ${_chosen.length}'),
        ),
      ],
    );
  }
}
