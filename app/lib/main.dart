import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'home_widget.dart';
import 'settings/join_screen.dart';
import 'settings/settings.dart';
import 'src/rust/api/babywatch.dart' show isInviteLink;
import 'src/rust/frb_generated.dart';
import 'state.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final settings = await Settings.load();
  final state = BabyState(settings);
  await state.start();
  HomeWidget.listen(state.press);
  SystemChrome.setSystemUIOverlayStyle(babySystemUi);
  runApp(BabywatchApp(state: state));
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
      title: 'Babywatch',
      debugShowCheckedModeBanner: false,
      theme: babywatchTheme(),
      // Android tekent onder de navigatieknoppen door; houd onderaan vrij.
      builder: (context, child) => SafeArea(top: false, child: child!),
      home: HomeScreen(state: state),
    );
  }
}
