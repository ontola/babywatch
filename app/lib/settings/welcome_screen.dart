import 'dart:async';

import 'package:atomic_flutter/atomic_flutter.dart';
// atomic_flutter bouwt op het Material uit de Flutter SDK; geef het dat als ouder.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../src/rust/api/babywatch.dart' show isInviteLink;
import '../atomic/family_store.dart' show SearchCancelled;
import '../state.dart';
import '../ui/baby_icons.dart';
import '../ui/theme.dart';
import 'atomic_screen.dart';
import 'join_screen.dart';

/// Waar het Atomic-account staat.
final accountProvider = Uri.parse('https://atomic.place');

/// De sessie bij het account, in de veilige opslag.
class SecureSessionStore implements AtomicAccountSessionStore {
  // Op macOS de gewone sleutelhanger: de data-protection-sleutelhanger vraagt
  // een provisioning profile (keychain-access-groups).
  static const _secure = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  static const _key = 'atomicAccountSession';

  @override
  Future<String?> read() async {
    try {
      return await _secure.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(String session) async {
    try {
      await _secure.write(key: _key, value: session);
    } catch (_) {}
  }

  @override
  Future<void> clear() async {
    try {
      await _secure.delete(key: _key);
    } catch (_) {}
  }
}

/// Eerste start: inloggen met je Atomic-account (en zo je gezin terugkrijgen),
/// een nieuw gezin beginnen, of een uitnodiging openen.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.state});
  final BabyState state;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

enum _Step { choose, newFamily, invited }

class _WelcomeScreenState extends State<WelcomeScreen> {
  _Step _step = _Step.choose;
  String? _busy;
  String? _error;

  /// Zoekt op de achtergrond naar het gezin op je andere apparaten. De keuzes
  /// blijven ondertussen gewoon staan.
  bool _searching = false;
  final _parent = TextEditingController();
  final _baby = TextEditingController();
  final _paste = TextEditingController();

  BabyState get state => widget.state;

  Future<void> _run(String what, Future<void> Function() f) async {
    setState(() {
      _busy = what;
      _error = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _signIn() => _run('Inloggen...', () async {
        final found = await signInWithAccountProvider(
          context,
          provider: accountProvider,
          store: SecureSessionStore(),
          deviceName: 'Babywatch',
          openUrl: (url) async {
            if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
              throw 'De browser ging niet open.';
            }
          },
        );
        if (found == null) return;
        state
          ..accountSecret = found.secret
          ..accountAddress = found.address
          ..accountDrive = found.drive;
        unawaited(_findFamily());
      });

  /// Met de sleutel van het account je andere apparaten zoeken, op de
  /// achtergrond: wie een nieuw gezin wil, kiest dat ondertussen gewoon.
  Future<void> _findFamily() async {
    final secret = state.accountSecret;
    if (secret == null || _searching) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      await state.restoreFamily(secret);
    } on SearchCancelled {
      // De ouder koos iets anders.
    } catch (e) {
      // Niets gevonden: dan kies je hieronder zelf.
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _choose(_Step step) {
    state.stopSearching();
    setState(() {
      _step = step;
      _error = null;
    });
  }

  /// Ingelogd met een account: een nieuw gezin is een apart gezin dat niet
  /// synct met je andere apparaten. Dat mag niet ongemerkt gebeuren.
  Future<void> _newFamily() async {
    if (state.accountSecret == null) return _choose(_Step.newFamily);
    final pick = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Een apart, nieuw gezin?'),
        content: Text(
          '${_searching ? 'Je gezin is nog niet gevonden. ' : 'Op je andere apparaten is geen gezin gevonden. '}'
          'Een nieuw gezin synct niet met je telefoon of de andere ouder.\n\n'
          'Zit je telefoon al in een gezin? Maak daar een uitnodiging '
          '(Instellingen, Andere ouder uitnodigen) en open die hier. '
          'Of open Babywatch op die telefoon en zoek opnieuw.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop('new'), child: const Text('Toch nieuw gezin')),
          FilledButton(onPressed: () => Navigator.of(context).pop('invite'), child: const Text('Uitnodiging openen')),
        ],
      ),
    );
    if (!mounted || pick == null) return;
    _choose(pick == 'new' ? _Step.newFamily : _Step.invited);
  }

  Future<void> _pasteKey() async {
    final key = await showDialog<String>(
      context: context,
      builder: (context) {
        final c = TextEditingController();
        return AlertDialog(
          title: const Text('Herstellen met je sleutel'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Kopieer je sleutel op een ander apparaat via Instellingen, Atomic, en plak hem hier.'),
            const SizedBox(height: 12),
            TextField(controller: c, decoration: const InputDecoration(labelText: 'Sleutel', border: OutlineInputBorder())),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuleren')),
            FilledButton(onPressed: () => Navigator.of(context).pop(c.text.trim()), child: const Text('Herstellen')),
          ],
        );
      },
    );
    if (key == null || key.isEmpty) return;
    state.accountSecret = key;
    await _findFamily();
  }

  Future<void> _create() async {
    if (_parent.text.trim().isEmpty || _baby.text.trim().isEmpty) {
      setState(() => _error = 'Vul beide namen in.');
      return;
    }
    await _run('Gezin aanmaken...', () => state.createFamily(_parent.text.trim(), _baby.text.trim()));
  }

  void _openInvite() {
    final link = _paste.text.trim();
    if (!isInviteLink(link: link)) {
      setState(() => _error = 'Dit is geen Babywatch-uitnodiging.');
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => JoinScreen(state: state, link: link)));
  }

  @override
  Widget build(BuildContext context) {
    final busy = _busy;
    final signedIn = state.accountSecret != null;
    return sdk.Theme(
      data: babySdkTheme,
      child: Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(24, 40, 24, 24), children: [
            const Center(child: BabyIcon(BabyGlyph.moon, color: BabyColors.sleep, size: 56)),
            const SizedBox(height: 16),
            Text('Welkom bij Babywatch',
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              signedIn
                  ? 'Ingelogd${state.accountAddress == null ? '' : ' als ${state.accountAddress}'}. '
                      'Begin een gezin of open een uitnodiging.'
                  : 'Houd samen bij wanneer je baby at, sliep en een schone luier kreeg.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: BabyColors.muted),
            ),
            const SizedBox(height: 32),
            if (busy != null) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Text(busy, textAlign: TextAlign.center),
            ] else ...[
              if (_searching && _step == _Step.choose) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text(
                  'Je gezin zoeken op je andere apparaten. Nieuw hier? Begin hieronder gewoon een gezin.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: BabyColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 20),
              ],
              ..._body(signedIn),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: BabyColors.feed)),
            ],
          ]),
        ),
      ),
    );
  }

  List<Widget> _body(bool signedIn) {
    switch (_step) {
      case _Step.newFamily:
        return [
          TextField(
            controller: _parent,
            decoration: const InputDecoration(labelText: 'Jouw naam', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _baby,
            decoration: const InputDecoration(labelText: 'Naam van de baby', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _create, child: const Text('Gezin aanmaken')),
          TextButton(onPressed: () => setState(() => _step = _Step.choose), child: const Text('Terug')),
        ];
      case _Step.invited:
        return [
          const Text(
            'Tik op de link die je kreeg, of scan de code van de andere ouder met je camera. '
            'Je kunt de link ook hier plakken.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _paste,
            decoration: const InputDecoration(labelText: 'Uitnodigingslink', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _openInvite, child: const Text('Uitnodiging openen')),
          TextButton(onPressed: () => setState(() => _step = _Step.choose), child: const Text('Terug')),
        ];
      case _Step.choose:
        return [
          if (!signedIn) ...[
            FilledButton.icon(
              onPressed: _signIn,
              icon: const Icon(Icons.login),
              label: const Text('Inloggen met Atomic'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Heb je Babywatch al eens gebruikt? Dan haalt hij je gezin terug van je andere apparaten.',
              textAlign: TextAlign.center,
              style: TextStyle(color: BabyColors.muted, fontSize: 13),
            ),
            const SizedBox(height: 24),
          ] else if (!_searching) ...[
            FilledButton.tonalIcon(
              onPressed: _findFamily,
              icon: const Icon(Icons.refresh),
              label: const Text('Opnieuw zoeken naar je gezin'),
            ),
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            onPressed: _newFamily,
            icon: const Icon(Icons.child_care),
            label: const Text('Nieuw gezin beginnen'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _choose(_Step.invited),
            icon: const Icon(Icons.family_restroom),
            label: const Text('Ik ben uitgenodigd'),
          ),
          const SizedBox(height: 32),
          if (!signedIn)
            TextButton(onPressed: _pasteKey, child: const Text('Herstellen met een sleutel')),
          TextButton(
            onPressed: () => state.setBrowsing(true),
            child: const Text('Eerst rondkijken met voorbeelddata'),
          ),
        ];
    }
  }
}
