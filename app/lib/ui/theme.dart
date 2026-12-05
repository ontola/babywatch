import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Kleuren uit de watchface-ontwerpen: oranje voor voeding, blauw voor slaap,
/// turquoise voor de luier. Donker, zodat het 's nachts niet verblindt.
class BabyColors {
  static const feed = Color(0xFFF5A04A);
  static const feedBg = Color(0xFF3A2610);
  static const sleep = Color(0xFF7AA7FF);
  static const sleepBg = Color(0xFF17233D);
  static const diaper = Color(0xFF4FD1C5);
  static const diaperBg = Color(0xFF0F2A27);
  static const surface = Color(0xFF0E1014);
  static const card = Color(0xFF1A1D23);
  static const muted = Color(0xFF9AA0AA);
}

ThemeData babywatchTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: BabyColors.surface,
    colorScheme: const ColorScheme.dark(
      primary: BabyColors.feed,
      secondary: BabyColors.sleep,
      surface: BabyColors.surface,
    ),
    cardTheme: const CardThemeData(color: BabyColors.card, elevation: 0),
    // Status- en navigatiebalk van Android donker, met witte knoppen.
    appBarTheme: const AppBarTheme(
      systemOverlayStyle: babySystemUi,
      backgroundColor: BabyColors.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Color(0xFF2A2E36),
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 15),
      actionTextColor: BabyColors.feed,
      behavior: SnackBarBehavior.floating,
      insetPadding: EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
  );
}

const babySystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: BabyColors.surface,
  systemNavigationBarDividerColor: BabyColors.surface,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);
