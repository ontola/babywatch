import 'package:atomic_flutter/atomic_flutter.dart';
// atomic_flutter bouwt op het Material uit de Flutter SDK; geef het dat als ouder.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk;
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../ui/theme.dart';

/// Het Atomic-menu: dezelfde gedeelde instellingen als in de andere
/// Atomic-apps (account, dit apparaat, gekoppelde apparaten), uit
/// `atomic_flutter`. Babywatch levert alleen de gegevens via [BabyAtomicBackend].
class AtomicScreen extends StatelessWidget {
  const AtomicScreen({super.key, required this.state});
  final BabyState state;

  @override
  Widget build(BuildContext context) {
    AtomicLocale.override = 'nl';
    return Scaffold(
      appBar: AppBar(title: const Text('Atomic')),
      body: sdk.Theme(
        data: babySdkTheme,
        child: sdk.Material(
          type: sdk.MaterialType.transparency,
          child: AtomicUserPanel(backend: BabyAtomicBackend(state)),
        ),
      ),
    );
  }
}

/// Koppelt de gedeelde Atomic-instellingen aan de Babywatch-kern. Eén gezin
/// is één drive; meer drives of van gezin wisselen kan hier niet.
/// Hetzelfde donkere Babywatch-thema, maar dan voor het Material uit de
/// Flutter SDK waar atomic_flutter op leunt.
final babySdkTheme = sdk.ThemeData(
  brightness: sdk.Brightness.dark,
  scaffoldBackgroundColor: BabyColors.surface,
  colorScheme: const sdk.ColorScheme.dark(
    primary: BabyColors.sleep,
    onPrimary: BabyColors.surface,
    secondary: BabyColors.feed,
    surface: BabyColors.surface,
    surfaceContainerLowest: BabyColors.surface,
    surfaceContainerLow: BabyColors.card,
    surfaceContainer: BabyColors.card,
    surfaceContainerHigh: Color(0xFF23272F),
    surfaceContainerHighest: Color(0xFF2A2E36),
    onSurfaceVariant: BabyColors.muted,
    outlineVariant: Color(0xFF2A2E36),
  ),
  cardTheme: const sdk.CardThemeData(color: BabyColors.card, elevation: 0),
  extensions: [
    AppColors.dark.copyWith(
      pageBg: BabyColors.surface,
      bgBody: BabyColors.surface,
      surface: BabyColors.card,
      panelBg: BabyColors.card,
      bg1: BabyColors.card,
    ),
  ],
);

class BabyAtomicBackend extends AtomicSettingsBackend {
  BabyAtomicBackend(this.state);
  final BabyState state;

  @override
  Future<AtomicIdentity?> getActiveAgent() async {
    final info = state.atomicInfo();
    if (info == null) return null;
    return AtomicIdentity(subject: info.agent, name: state.agentName());
  }

  @override
  Future<String> exportSecret() async {
    final s = state.settings.agentSecret;
    if (s == null) throw 'Geen secret op dit apparaat';
    return s;
  }

  @override
  Future<List<String>> listDrives() async {
    final d = state.atomicInfo()?.drive;
    return d == null ? const [] : [d];
  }

  @override
  String? getActiveDrive() => state.atomicInfo()?.drive;

  @override
  Future<String> getDriveName(String drive) async {
    final name = state.baby?.name ?? '';
    return name.isEmpty ? 'Babywatch' : 'Babywatch: $name';
  }

  @override
  Future<void> createDrive(String name) async =>
      throw 'Babywatch gebruikt één gedeelde drive per gezin';

  @override
  Future<void> switchDrive(String drive) async {
    if (drive != getActiveDrive()) throw 'Babywatch gebruikt één gedeelde drive per gezin';
  }

  @override
  Future<String?> getPeerId() async => state.nodeId;

  @override
  Future<String> getDeviceName() async => state.deviceName();

  @override
  Future<void> setDeviceName(String name) async => state.setDeviceName(name);

  @override
  Future<List<Map<String, String>>> getKnownPeers() async => [
        for (final p in state.atomicInfo()?.peers ?? const [])
          {
            'node_id': p.nodeId,
            'name': p.name,
            if (p.lastSyncedMs != null) 'last_synced': '${p.lastSyncedMs}',
          },
      ];

  @override
  Future<Set<String>> livePeerIds() async => state.livePeerIds().toSet();

  @override
  Future<void> removeKnownPeer(String nodeId) async => state.removePeer(nodeId);

  /// Koppelen gaat in Babywatch via de uitnodiging voor de andere ouder en
  /// vanzelf voor het horloge.
  @override
  Future<void> pair(BuildContext context) async {
    Navigator.of(context).pop();
  }

  @override
  Future<String> Function({required bool canEdit})? get inviteLink =>
      ({required bool canEdit}) async {
        final l = state.inviteLink();
        if (l == null) throw 'Geen uitnodiging mogelijk';
        return l;
      };
}
