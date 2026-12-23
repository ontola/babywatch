import 'dart:convert';

import 'package:babywatch/settings/secret_sign_in.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

String secret({int keyLength = 32}) => base64.encode(utf8.encode(jsonEncode({
      'privateKey': base64.encode(List.filled(keyLength, 7)),
      'subject': 'did:ad:agent:test',
    })));

void main() {
  test('een secret, ook zoals een andere app hem afbreekt of citeert', () {
    final s = secret();
    expect(parseSecret(s), s);
    expect(parseSecret(' "${s.substring(0, 40)}\n${s.substring(40)}" '), s);
    expect(parseSecret(s.replaceAll('=', '')), isNotNull);
  });

  test('geen of een halve secret', () {
    expect(parseSecret(''), isNull);
    expect(parseSecret('hallo'), isNull);
    expect(parseSecret('babywatch://join/abc'), isNull);
    expect(parseSecret(secret().substring(0, 60)), isNull);
    expect(parseSecret(secret(keyLength: 16)), isNull);
  });

  testWidgets('het venster weigert een verkeerde sleutel en geeft een goede terug', (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await askSecret(context),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'hallo');
    await tester.tap(find.text('Inloggen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('geen hele geheime sleutel'), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(find.byType(TextField), secret());
    await tester.tap(find.text('Inloggen'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(result, secret());
  });
}
