import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_links/app_links.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk show DefaultMaterialLocalizations;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'feedback/feedback_screen.dart';
import 'feedback/reporter.dart';
import 'home_widget.dart';
import 'monitor/monitor_hub.dart';
import 'monitor/resume_lost.dart';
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
    unawaited(Reporter.instance.captureError(details.exception, details.stack));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Onverwachte fout: $error $stack');
    unawaited(Reporter.instance.captureError(error, stack));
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
  await Reporter.instance.load();
  SystemChrome.setSystemUIOverlayStyle(babySystemUi);
  final BabyState state;
  try {
    await RustLib.init();
    await FamilyStore.init();
    state = BabyState(await Settings.load());
  } catch (e, stack) {
    unawaited(Reporter.instance.captureError(e, stack));
    runApp(MaterialApp(
      localizationsDelegates: const [sdk.DefaultMaterialLocalizations.delegate],
      theme: babywatchTheme(),
      home: StartFailedScreen(error: e),
    ));
    return;
  }
  // Eerst het scherm (met laadscherm), dan pas de kern opstarten.
  runApp(BabywatchApp(state: state));
  HomeWidget.listen(state.press);
  await state.start();
}

/// De kern of de instellingen laden niet; meer dan melden kan hier niet.
class StartFailedScreen extends StatelessWidget {
  const StartFailedScreen({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Babywatch kon niet starten: $error', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => FeedbackScreen(from: 'Opstarten'))),
                icon: const Icon(Icons.feedback_outlined),
                label: const Text('Feedback geven'),
              ),
            ]),
          ),
        ),
      );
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
    _life = AppLifecycleListener(onResume: () => unawaited(_resumeLost()));
    if (BabyState.inView) unawaited(_resumeLost());
  }

  late final AppLifecycleListener _life;
  bool _resuming = false;

  /// Stopte de telefoon de babyfoon of het meeluisteren, dan nu weer aan.
  Future<void> _resumeLost() async {
    if (_resuming) return;
    _resuming = true;
    try {
      final message = await resumeLost(LostTargets.of(widget.state));
      final ctx = _navigator.currentContext;
      if (message != null && ctx != null && ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (e) {
      debugPrint('babyfoon of meeluisteren weer aanzetten mislukt: $e');
    } finally {
      _resuming = false;
    }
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
    final screen = _navigator.currentState?.push(MaterialPageRoute<void>(
      builder: (_) => JoinScreen(state: widget.state, link: link),
    ));
    if (screen == null) return;
    // Dubbel binnenkomen telt één keer, maar na het sluiten van het scherm
    // moet dezelfde link gewoon weer werken.
    _handled = link;
    unawaited(screen.whenComplete(() => _handled = null));
  }

  @override
  void dispose() {
    _links?.cancel();
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return MaterialApp(
      navigatorKey: _navigator,
      // atomic_sync_ui (inloggen, Atomic-menu) gebruikt het Material uit de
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
