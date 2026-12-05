// Laadt de hele app (ook atomic_store_flutter), zodat een package dat niet
// compileert hier al faalt en niet pas in de APK-build.
import 'package:babywatch/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('de app compileert met al zijn packages', () {
    expect(app.main, isNotNull);
  });
}
