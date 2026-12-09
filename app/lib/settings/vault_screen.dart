import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../atomic/vault_log.dart';

class VaultScreen extends StatefulWidget {
  const VaultScreen(this.log, {super.key});
  final FamilyVaultLog log;
  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  final _code = TextEditingController();
  bool _on = false;
  bool _busy = true;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final id = await widget.log.enrollment();
      if (!mounted) return;
      _code.text = id ?? '';
      setState(() => _on = id != null);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() {
      _busy = true;
      _status = '';
    });
    try {
      await action();
      if (mounted) setState(() => _status = success);
    } catch (e) {
      if (mounted) {
        setState(
          () => _status = e is FormatException ? e.message : 'Niet gelukt. Controleer de Vault-code, je account en je toegang tot dit gezin.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Atomic Vault')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Ontvang nieuwe babylogboeken wanneer de andere telefoon offline is. Vraag de eigenaar om je account toe te voegen aan de Vault van het gezin.',
        ),
        TextButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                  final recipient = await widget.log.family.node.handle
                      .vaultRecipient();
                  await Clipboard.setData(ClipboardData(text: recipient));
                }, 'Openbare ontvangersleutel gekopieerd voor de eigenaar.'),
          child: const Text('Kopieer mijn openbare ontvangersleutel'),
        ),
        TextField(
          controller: _code,
          enabled: !_busy && !_on,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Vault-code van het gezin',
          ),
        ),
        SwitchListTile(
          title: const Text('Gebruik Vault op dit toestel'),
          value: _on,
          onChanged: _busy
              ? null
              : (on) => _run(() async {
                  if (on) {
                    await widget.log.enable(_code.text.trim());
                  } else {
                    await widget.log.disable();
                  }
                  if (mounted) setState(() => _on = on);
                }, on ? 'Vault ingeschakeld.' : 'Vault uitgeschakeld.'),
        ),
        if (_on)
          FilledButton(
            onPressed: _busy
                ? null
                : () => _run(widget.log.sync, 'Synchronisatie voltooid.'),
            child: const Text('Nu synchroniseren'),
          ),
        if (_status.isNotEmpty) Text(_status, semanticsLabel: _status),
      ],
    ),
  );
}
