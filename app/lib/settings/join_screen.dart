import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/close_screen.dart';
import '../ui/theme.dart';

/// Geopend vanuit een uitnodigingslink: alleen je naam invullen en meedoen.
class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, required this.state, required this.link});
  final BabyState state;
  final String link;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _restart = false;

  Future<void> _join() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Vul je naam in.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.state.acceptInvite(_name.text.trim(), widget.link);
      if (mounted) closeScreen(context, true);
    } on RestartNeeded {
      setState(() => _restart = true);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reconnect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.state.reconnectWith(widget.link);
      if (mounted) closeScreen(context, true);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Deze telefoon zit al in dit gezin: alleen opnieuw verbinden.
  Widget _ownFamily(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Uitnodiging')),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          const Icon(Icons.family_restroom, size: 64, color: BabyColors.sleep),
          const SizedBox(height: 16),
          Text('Deze telefoon zit al in dit gezin.',
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'Je kunt opnieuw verbinden met de telefoon die de uitnodiging maakte. '
            'Alles wat op deze telefoon staat, blijft staan.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy ? null : _reconnect,
            child: Text(_busy ? 'Verbinden...' : 'Opnieuw verbinden'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!, style: const TextStyle(color: BabyColors.feed)),
            ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.state.invitesOwnFamily(widget.link)) return _ownFamily(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Uitnodiging')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        const Icon(Icons.family_restroom, size: 64, color: BabyColors.sleep),
        const SizedBox(height: 16),
        Text('Je bent uitgenodigd om mee te loggen.',
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text(
          'Daarna zie je op deze telefoon (en je horloge) alles over eten, slapen en luiers. '
          'Houd de telefoon van wie je uitnodigde even in de buurt en online.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        if (_restart) ...[
          const Text(
            'Deze telefoon zat al in een gezin. Start Babywatch opnieuw; dan doe je mee met het nieuwe gezin.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Platform.isAndroid ? SystemNavigator.pop() : exit(0),
            child: const Text('Babywatch sluiten'),
          ),
        ] else ...[
          if (widget.state.inFamily)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Text(
                'Let op: deze telefoon zit al in een gezin. Meedoen vervangt dat gezin op deze telefoon.',
                style: TextStyle(color: BabyColors.feed),
              ),
            ),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Jouw naam', border: OutlineInputBorder()),
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _join, child: const Text('Meedoen')),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ),
        ],
      ]),
    );
  }
}
