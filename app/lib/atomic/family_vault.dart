import 'dart:async';

import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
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

  SharedVault get _vault => family.node.sharedVault;
  StreamSubscription<AppStream>? _incoming;

  /// Ouders die nog meedoen maar niet meer in het gezin mogen schrijven. Alleen
  /// bekend op de telefoon die de anderen toeliet. Leeg na [pairAgain].
  List<String> get former => _former;
  List<String> _former = const [];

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
  Future<int> admit(Iterable<FamilyDevice> devices) =>
      _withStreams(_targets(devices), (opened) async {
        if (opened.isEmpty) throw const NobodyThere();
        return _invite(opened.values.toList(), replace: false);
      });

  /// Koppelt opnieuw met alleen de ouders die in het gezin blijven; wie in
  /// [former] staat doet daarna niet meer mee. Van elke ouder die blijft moet
  /// een telefoon open staan, anders gebeurt er niets: [StillAway].
  Future<int> pairAgain(Iterable<FamilyDevice> devices) async {
    // Eerst een verse stand: iemand kan net zijn weggehaald of teruggekomen.
    await pass(changed: false);
    if (_former.isEmpty) return info?.writers.length ?? 0;
    final staying = stayingWriters(info?.writers ?? const [], _former);
    final targets = _targets(devices.where((d) => !hasAgent(_former, d.agent)));
    return _withStreams(targets, (opened) async {
      final away = [
        for (final agent in staying)
          if (!hasAgent(opened.keys.map((d) => d.agent), agent)) agent,
      ];
      if (away.isNotEmpty) throw StillAway(away);
      return _invite(opened.values.toList(), replace: true);
    });
  }

  Future<int> _invite(List<AppStream> streams, {required bool replace}) async {
    final writers =
        await _signedIn((s) => _vault.invite(s, drive, streams, replace: replace));
    if (replace) _former = const [];
    notifyListeners();
    onJoined?.call();
    return writers.length;
  }

  /// De telefoons en tablets om te bellen: niet deze, en geen horloges.
  List<FamilyDevice> _targets(Iterable<FamilyDevice> devices) {
    final me = normalizeNode(family.nodeId ?? '');
    return {
      for (final d in devices)
        if (d.kind != DeviceKind.watch && d.key != me) d.key: d,
    }.values.toList();
  }

  /// Belt [targets] en geeft [run] wie opendeed.
  Future<T> _withStreams<T>(List<FamilyDevice> targets,
      Future<T> Function(Map<FamilyDevice, AppStream>) run) async {
    final opened = <FamilyDevice, AppStream>{};
    await Future.wait(targets.map((d) async {
      try {
        opened[d] = await family.node.apps
            .dial(d.nodeId.replaceFirst('did:ad:node:', ''), _vault.channel)
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('[babywatch] ${shortDeviceId(d.nodeId)} doet niet open: $e');
      }
    }));
    try {
      return await run(opened);
    } finally {
      for (final s in opened.values) {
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
    _former = const [];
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
    if (!listEquals(_former, report.formerWriters)) {
      _former = report.formerWriters;
      notifyListeners();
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
  Future<T> _signedIn<T>(Future<T> Function(String) run) async {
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

/// De kern van een agent-subject: dezelfde ouder kan op meer manieren
/// geschreven staan (`did:ad:agent:` of een oudere vorm, en base64 met andere
/// tekens).
String agentKey(String subject) => subject
    .trim()
    .replaceFirst(RegExp(r'/+$'), '')
    .split(RegExp(r'agents?[:/]'))
    .last
    .replaceAll('-', '+')
    .replaceAll('_', '/')
    .replaceFirst(RegExp(r'=+$'), '');

bool hasAgent(Iterable<String> agents, String agent) =>
    agents.any((a) => agentKey(a) == agentKey(agent));

/// Wie van [writers] in het gezin blijft.
List<String> stayingWriters(Iterable<String> writers, Iterable<String> former) =>
    writers.where((w) => !hasAgent(former, w)).toList();

/// Van deze ouders deed geen telefoon open; opnieuw koppelen kan pas met
/// allemaal.
class StillAway implements Exception {
  const StillAway(this.agents);
  final List<String> agents;
  @override
  String toString() => 'Nog niet iedereen is er. Open Babywatch op de telefoon van elke ouder '
      'die in het gezin blijft, met "Delen via atomic.place" aan, en probeer het opnieuw.';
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
  if (e is NobodyThere || e is StillAway || e is NoAccount) return t;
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
