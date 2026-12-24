import 'package:material_ui/material_ui.dart';

import '../atomic/account_session.dart';
import '../atomic/family_vault.dart';
import '../state.dart';
import '../ui/theme.dart';

/// Delen via atomic.place: aanzetten op deze telefoon, en de andere
/// telefoons van het gezin toelaten.
class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key, required this.state});
  final BabyState state;

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  bool _askEmail = false;
  String? _message;

  BabyState get state => widget.state;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() job) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    try {
      message = await job();
    } on NoAccount {
      _askEmail = true;
    } catch (e) {
      message = vaultError(e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  Future<void> _toggle(bool on) => _run(() async {
        await state.setSharing(on);
        _askEmail = false;
        return null;
      });

  Future<void> _admit() => _run(() async {
        final n = await state.vault!.admit(state.familyDeviceList);
        return n == 1 ? 'De andere ouder doet nu mee.' : 'Er doen nu $n andere ouders mee.';
      });

  Future<void> _pairAgain() => _run(() async {
        final names = state.parentNames(state.vault!.former);
        try {
          await state.vault!.pairAgain(state.familyDeviceList);
        } on StillAway catch (e) {
          return 'Nog niet gekoppeld: ${state.parentNames(e.agents)} is er niet bij. '
              'Open Babywatch op die telefoon en probeer het opnieuw.';
        }
        return 'Opnieuw gekoppeld. Nieuwe wijzigingen zijn niet meer te lezen voor $names.';
      });

  Future<void> _signUp() => _run(() async {
        await state.vault!.session.signUp(_email.text);
        return 'Tik op de link in de mail van atomic.place en zet delen daarna hier aan.';
      });

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(color: BabyColors.muted);
    return Scaffold(
      appBar: AppBar(title: const Text('Delen via atomic.place')),
      body: ListenableBuilder(
        listenable: Listenable.merge([state, ?state.vault]),
        builder: (context, _) {
          final vault = state.vault;
          if (vault == null) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Begin of open eerst een gezin.'),
            );
          }
          final on = state.settings.sharing;
          return ListView(padding: const EdgeInsets.all(16), children: [
            const Text('Spaart batterij: op de achtergrond hoeft je telefoon geen verbinding '
                'met de andere telefoons open te houden. Wijzigingen gaan versleuteld naar '
                'atomic.place, dat ze niet kan lezen. Is Babywatch niet in beeld, dan '
                'komen ze binnen ongeveer een kwartier binnen.'),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Delen op deze telefoon'),
              subtitle: Text(_status(vault, on)),
              value: on,
              onChanged: _busy ? null : _toggle,
            ),
            if (_askEmail) ...[
              const SizedBox(height: 8),
              const Text('Hiervoor heb je een account bij atomic.place nodig.'),
              const SizedBox(height: 8),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration:
                    const InputDecoration(labelText: 'Je e-mailadres', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              FilledButton(
                  onPressed: _busy ? null : _signUp, child: const Text('Account maken')),
            ],
            if (on && vault.former.isNotEmpty)
              _PairAgain(
                former: state.parentNames(vault.former),
                staying: state.parentNames(
                    stayingWriters(vault.info?.writers ?? const [], vault.former)),
                onPressed: _busy ? null : _pairAgain,
              )
            else if (on) ...[
              const SizedBox(height: 16),
              const Text(
                  'Heb jij het gezin aangemaakt? Open Babywatch dan ook op de andere '
                  'telefoons, zet delen daar aan en laat ze hier toe.',
                  style: muted),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: _busy ? null : _admit,
                icon: const Icon(Icons.phonelink_ring_outlined),
                label: const Text('Andere telefoons toelaten'),
              ),
            ],
            if (_busy)
              const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
            if (_message != null)
              Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
          ]);
        },
      ),
    );
  }

  String _status(FamilyVault vault, bool on) {
    if (!on) return 'Uit';
    if (!vault.shared) return 'Wacht tot deze telefoon is toegelaten';
    final sync = state.backgroundSync;
    if (sync?.lastError case final e?) return vaultError(e);
    final at = sync?.lastPass;
    return at == null ? 'Aan' : 'Aan, bijgewerkt ${WatchSync.ago(at)}';
  }
}

/// Iemand hoort niet meer bij het gezin, maar deed mee met delen: uitleg en
/// de knop om opnieuw te koppelen.
class _PairAgain extends StatelessWidget {
  const _PairAgain({required this.former, required this.staying, required this.onPressed});
  final String former;

  /// Leeg als er naast deze ouder niemand overblijft.
  final String staying;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Koppel opnieuw', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('$former hoort niet meer bij het gezin, maar kan nieuwe wijzigingen nog lezen '
              'tot je opnieuw koppelt. Wat al ontvangen is, blijft leesbaar.'),
          const SizedBox(height: 8),
          Text(staying.isEmpty
              ? 'Je gaat daarna alleen verder. Er hoeft geen andere telefoon bij te zijn.'
              : 'Open eerst Babywatch op de telefoon van $staying, met delen aan.'),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.phonelink_ring_outlined),
            label: const Text('Opnieuw koppelen'),
          ),
        ]),
      );
}
