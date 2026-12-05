import 'package:material_ui/material_ui.dart';

import 'settings/settings.dart';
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
  runApp(BabywatchApp(state: state));
}

class BabywatchApp extends StatelessWidget {
  const BabywatchApp({super.key, required this.state});

  final BabyState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Babywatch',
      debugShowCheckedModeBanner: false,
      theme: babywatchTheme(),
      home: HomeScreen(state: state),
    );
  }
}
