import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_links/app_links.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk show DefaultMaterialLocalizations;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'mobile_sentry_stub.dart'
    if (dart.library.io) 'mobile_sentry_io.dart';
import 'home_widget.dart';
import 'monitor/monitor_hub.dart';
import 'monitor/monitor_screen.dart';
import 'settings/join_screen.dart';
import 'settings/settings.dart';
import 'atomic/family_store.dart';
import 'src/rust/api/babywatch.dart' show Button, isInviteLink;
import 'src/rust/frb_generated.dart';
import 'state.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  // Elke fout wordt gelogd en zichtbaar gemaakt; nooit een zwart scherm.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Onverwachte fout: $error $stack');
    return true;
  };
  ErrorWidget.builder = (details) => Material(
        color: BabyColors.surface,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Er ging iets mis bij het tekenen: ${details.exceptionAsString()}',
                textAlign: TextAlign.center, style: const TextStyle(color: BabyColors.muted)),
          ),
        ),
      );
  WidgetsFlutterBinding.ensureInitialized();
  installMobileSentry();
  SystemChrome.setSystemUIOverlayStyle(babySystemUi);
  final BabyState state;
  try {
    await RustLib.init();
    await FamilyStore.init();
    state = BabyState(await Settings.load());
  } catch (e, stack) {
    captureMobileError(e, stack);
    runApp(MaterialApp(
      theme: babywatchTheme(),
      home: Scaffold(body: Center(child: Text('Babywatch kon niet starten: $e', textAlign: TextAlign.center))),
    ));
    return;
  }
  // Eerst het scherm (met laadscherm), dan pas de kern opstarten.
  runApp(BabywatchApp(state: state));
  HomeWidget.listen(state.press);
  await state.start();
}

class BabywatchApp extends StatefulWidget {
  const BabywatchApp({super.key, required this.state});

  final BabyState state;

  @override
  State<BabywatchApp> createState() => _BabywatchAppState();
}

/// Vangt uitnodigingslinks (`babywatch://join/...`) op, ook als de app er
/// koud mee start, en opent dan het meedoen-scherm.
class _BabywatchAppState extends State<BabywatchApp> {
  final _navigator = GlobalKey<NavigatorState>();
  StreamSubscription<Uri>? _links;
  String? _handled;

  @override
  void initState() {
    super.initState();
    _links = AppLinks().uriLinkStream.listen(_open);
  }

  void _open(Uri uri) {
    // Tik op de homescreenwidget terwijl de app niet draaide.
    if (uri.scheme == 'babywatch' && uri.host == 'press') {
      final name = uri.pathSegments.firstOrNull;
      final b = Button.values.where((b) => b.name == name).firstOrNull;
      if (b != null) widget.state.press(b);
      return;
    }
    // Snelkoppeling op het homescreen (lang drukken op het app-icoon).
    if (uri.scheme == 'babywatch' && uri.host == 'babyfoon') {
      final ctx = _navigator.currentContext;
      if (ctx != null) unawaited(startBabyfoon(ctx, MonitorHub.of(widget.state)));
      return;
    }
    final link = uri.toString();
    if (link == _handled || !isInviteLink(link: link)) return;
    _handled = link;
    _navigator.currentState?.push(MaterialPageRoute(
      builder: (_) => JoinScreen(state: widget.state, link: link),
    ));
  }

  @override
  void dispose() {
    _links?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return MaterialApp(
      navigatorKey: _navigator,
      // atomic_flutter (inloggen, Atomic-menu) gebruikt het Material uit de
      // Flutter SDK en zoekt diens teksten.
      localizationsDelegates: const [sdk.DefaultMaterialLocalizations.delegate],
      title: 'Babywatch',
      debugShowCheckedModeBanner: false,
      theme: babywatchTheme(),
      // Android tekent onder de navigatieknoppen door; houd onderaan vrij.
      builder: (context, child) => SafeArea(top: false, child: child!),
      home: HomeScreen(state: state),
    );
  }
}
