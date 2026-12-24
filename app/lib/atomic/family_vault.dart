import 'dart:async';

import 'package:atomic_store_flutter/atomic_store_flutter.dart';
import 'package:flutter/foundation.dart';

import '../family/members.dart';
import 'account_session.dart';
import 'background_sync.dart';
import 'family_store.dart';

/// Het gezin delen via atomic.place: versleutelde pakketjes die alleen de
/// telefoons van het gezin kunnen openen. Daarmee hoeven telefoons niet
/// tegelijk online te zijn en kan de rechtstreekse verbinding op de
/// achtergrond dicht.
///
/// Elke ouder zet het aan op de eigen telefoon ([join]). De ouder die het
/// gezin begon laat daarna de andere telefoons toe ([admit]); die moeten dan
/// Babywatch open hebben.
class FamilyVault extends ChangeNotifier implements SyncLinks {
  FamilyVault(this.family, this.drive, this.session,
      {required this.peerNeeded, required this.inView});

  final FamilyStore family;
  final String drive;
  final AccountSession session;
  final bool Function() peerNeeded;
  final bool Function() inView;

  SharedVault get _vault => family.node.vault;
  StreamSubscription<AppStream>? _incoming;

  /// Er is iets veranderd aan het meedoen: een ronde is nodig.
  void Function()? onJoined;

  @override
  bool get shared => info != null;

  SharedVaultInfo? get info {
    try {
      return _vault.info(drive);
    } catch (_) {
      return null;
    }
  }

  @override
  bool get needsPeer => peerNeeded();

  /// Zet het delen aan op deze telefoon: een account hebben, en luisteren
  /// naar de telefoon die ons toelaat. Gooit [NoAccount].
  Future<void> join() async {
    await session.open();
    listen();
  }

  void listen() {
    _incoming ??= family.node.apps.listen(_vault.channel).listen((stream) async {
      try {
        await _signedIn((s) => _vault.answer(s, stream));
        notifyListeners();
        onJoined?.call();
      } catch (e) {
        debugPrint('[babywatch] toelaten mislukt: $e');
      } finally {
        stream.close();
      }
    });
  }

  /// Laat de telefoons in [devices] toe. Alleen op een telefoon van de ouder
  /// die het gezin begon. Geeft het aantal andere ouders dat nu meedoet.
  Future<int> admit(Iterable<FamilyDevice> devices) async {
    final me = normalizeNode(family.nodeId ?? '');
    final targets = {
      for (final d in devices)
        if (d.kind != DeviceKind.watch && d.key != me) d.nodeId.replaceFirst('did:ad:node:', ''),
    };
    final streams = (await Future.wait(targets.map((id) async {
      try {
        return await family.node.apps
            .dial(id, _vault.channel)
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('[babywatch] ${shortDeviceId(id)} doet niet open: $e');
        return null;
      }
    })))
        .nonNulls
        .toList();
    try {
      if (streams.isEmpty) throw const NobodyThere();
      final writers = await _signedIn((s) => _vault.invite(s, drive, streams));
      notifyListeners();
      onJoined?.call();
      return writers.length;
    } finally {
      for (final s in streams) {
        s.close();
      }
    }
  }

  /// Stopt op deze telefoon. Wat er staat en de andere telefoons blijven
  /// zoals ze zijn.
  Future<void> leave() async {
    await _incoming?.cancel();
    _incoming = null;
    family.node.apps.unlisten(_vault.channel);
    if (shared) _vault.unlink(drive);
    notifyListeners();
    onJoined?.call();
  }

  @override
  Future<void> pass({required bool changed}) async {
    final report = await _signedIn((s) => _vault
        .sync(s, drive, changed: changed)
        .timeout(const Duration(minutes: 2)));
    if (report.downloaded > 0 || report.uploaded) {
      debugPrint('[babywatch] gedeelde opslag: ${report.downloaded} binnen, '
          '${report.uploaded ? 'gebracht' : 'niets te brengen'}, ${report.bytes} bytes');
    }
  }

  @override
  Future<void> startPeer() async {
    await family.node.peers.start();
    family.setForeground(inView());
  }

  @override
  Future<void> stopPeer() => family.node.peers.stop();

  /// Met de opgeslagen sessie; is die verlopen, dan één keer met een nieuwe.
  Future<T> _signedIn<T>(Future<T> Function(VaultSession) run) async {
    final saved = await session.open();
    try {
      return await run(saved);
    } catch (e) {
      if (!expired(e)) rethrow;
      return run(await session.renew());
    }
  }

  @visibleForTesting
  static bool expired(Object e) => e.toString().contains('refused (401)');

  @override
  void dispose() {
    unawaited(_incoming?.cancel());
    super.dispose();
  }
}

/// Geen enkele andere telefoon deed open.
class NobodyThere implements Exception {
  const NobodyThere();
  @override
  String toString() => 'Geen andere telefoon gevonden. Open Babywatch op de andere '
      'telefoon, zet daar ook "Delen via atomic.place" aan en probeer het opnieuw.';
}

/// Wat er misging, in gewone taal.
String vaultError(Object e) {
  final t = '$e';
  if (e is NobodyThere || e is NoAccount) return t;
  if (t.contains('Only the creator')) {
    return 'Dit kan alleen op een telefoon van de ouder die het gezin begon.';
  }
  if (t.contains('refused (404)') || t.contains('refused (501)')) {
    return 'atomic.place biedt gedeelde opslag nog niet aan.';
  }
  if (t.contains('refused (402)') || t.contains('refused (403)')) {
    return 'Je account bij atomic.place mag dit niet: ${t.split(': ').last}';
  }
  if (e is TimeoutException || t.contains('not reachable') || t.contains('Could not reach')) {
    return 'atomic.place is niet bereikbaar. Probeer het straks opnieuw.';
  }
  return 'Niet gelukt: ${t.replaceFirst(RegExp(r'^\w+: '), '')}';
}
