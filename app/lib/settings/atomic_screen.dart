import 'package:atomic_flutter/atomic_flutter.dart';
import 'package:atomic_store_flutter/atomic_store_flutter.dart' show AtomicNodeSettings;
// atomic_flutter bouwt op het Material uit de Flutter SDK; geef het dat als ouder.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk;
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'vault_screen.dart';
import '../ui/theme.dart';

/// Het Atomic-menu: dezelfde gedeelde instellingen als in de andere
/// Atomic-apps (account, dit apparaat, gekoppelde apparaten), uit
/// `atomic_flutter`, op de node van atomic_store_flutter ([BabyAtomicBackend]).
class AtomicScreen extends StatelessWidget {
  const AtomicScreen({super.key, required this.state});
  final BabyState state;

  @override
  Widget build(BuildContext context) {
    AtomicLocale.override = 'nl';
    return Scaffold(
      appBar: AppBar(title: const Text('Atomic Sync'), actions: [
        if (state.vaultLog case final vault?)
          IconButton(icon: const Icon(Icons.cloud_outlined), tooltip: 'Atomic Vault',
            onPressed: () => Navigator.of(context).push(sdk.MaterialPageRoute<void>(
              builder: (_) => sdk.Theme(data: babySdkTheme, child: VaultScreen(vault))))),
      ]),
      body: sdk.Theme(
        data: babySdkTheme,
        child: sdk.Material(
          type: sdk.MaterialType.transparency,
          child: state.family == null
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Maak eerst een gezin aan in de instellingen.'),
                )
              : AtomicUserPanel(backend: BabyAtomicBackend(state)),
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

/// Het standaard Atomic-menu op de node van atomic_store_flutter, met wat
/// Babywatch anders doet: één gedeelde drive per gezin, en de uitnodiging is
/// de Babywatch-link (die de app zelf opent).
class BabyAtomicBackend extends AtomicNodeSettings {
  BabyAtomicBackend(this.state) : super(state.family!.node);
  final BabyState state;

  static const _oneDrive = 'Babywatch gebruikt één gedeelde drive per gezin';

  @override
  Future<String> getDriveName(String drive) async {
    final name = state.baby?.name ?? '';
    return name.isEmpty ? 'Babywatch' : 'Babywatch: $name';
  }

  @override
  Future<void> createDrive(String name) async => throw _oneDrive;

  @override
  Future<void> switchDrive(String drive) async {
    if (drive != getActiveDrive()) throw _oneDrive;
  }

  /// Uitloggen of met een andere secret inloggen zou het gezin loskoppelen.
  @override
  Future<void> Function()? get signOut => null;

  @override
  Future<String> Function(String secret)? get signInWithSecret => null;

  @override
  Future<String> Function(String linkOrToken)? get openInvite => null;

  @override
  Future<String> Function({required bool canEdit})? get inviteLink =>
      ({required bool canEdit}) async {
        final l = state.inviteLink();
        if (l == null) throw 'Geen uitnodiging mogelijk';
        return l;
      };
}
