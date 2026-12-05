import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/babywatch.dart';
import '../state.dart';
import '../ui/theme.dart';

/// Het Atomic-menu, zoals in andere Atomic-apps: wie je bent (agent en
/// secret), welke drive, dit apparaat en de verbonden apparaten.
class AtomicScreen extends StatefulWidget {
  const AtomicScreen({super.key, required this.state});
  final BabyState state;

  @override
  State<AtomicScreen> createState() => _AtomicScreenState();
}

class _AtomicScreenState extends State<AtomicScreen> {
  AtomicInfo? _info;
  Timer? _tick;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 3), (_) => _load());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _load() => setState(() => _info = widget.state.atomicInfo());

  Future<void> _sync() async {
    setState(() => _syncing = true);
    await widget.state.refresh();
    if (!mounted) return;
    setState(() => _syncing = false);
    _load();
  }

  void _copy(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label gekopieerd')));
  }

  String _ago(int? ms) {
    if (ms == null) return 'nog niet gesynct';
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return 'net gesynct';
    if (d.inHours < 1) return '${d.inMinutes} min geleden gesynct';
    if (d.inDays < 1) return '${d.inHours} uur geleden gesynct';
    return '${d.inDays} dagen geleden gesynct';
  }

  Widget _row(String label, String value, {String? copy, bool secret = false}) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(secret ? '••••••••••••' : value,
          maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: BabyColors.muted)),
      trailing: IconButton(
        tooltip: 'Kopiëren',
        icon: const Icon(Icons.copy_outlined),
        onPressed: () => _copy(label, copy ?? value),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    final secret = widget.state.settings.agentSecret;
    final heading = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(title: const Text('Atomic')),
      body: i == null
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Nog geen gezin: maak er een aan of doe mee via een uitnodiging.'),
            )
          : ListView(padding: const EdgeInsets.all(16), children: [
              Text('Jij', style: heading),
              _row('Agent', i.agent),
              if (secret != null) _row('Secret', secret, secret: true),
              const SizedBox(height: 16),
              Text('Drive', style: heading),
              _row('Gezinsdrive', i.drive),
              _row('Baby', i.baby),
              const SizedBox(height: 16),
              Row(children: [
                Text('Apparaten', style: heading),
                const Spacer(),
                TextButton.icon(
                  onPressed: _syncing ? null : _sync,
                  icon: _syncing
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync),
                  label: const Text('Nu syncen'),
                ),
              ]),
              if (i.nodeId != null) _row('Deze telefoon', i.nodeId!),
              if (i.peers.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Nog geen andere apparaten.', style: TextStyle(color: BabyColors.muted)),
                ),
              for (final p in i.peers)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.circle, size: 12, color: p.live ? BabyColors.diaper : BabyColors.muted),
                  title: Text(p.name.isEmpty ? '${p.nodeId.substring(0, 12)}…' : p.name),
                  subtitle: Text(p.live ? 'verbonden' : _ago(p.lastSyncedMs?.toInt()),
                      style: const TextStyle(color: BabyColors.muted)),
                  trailing: IconButton(
                    tooltip: 'Node-ID kopiëren',
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () => _copy('Node-ID', p.nodeId),
                  ),
                ),
            ]),
    );
  }
}
