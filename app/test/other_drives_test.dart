import 'package:atomic_sync_flutter/atomic_sync_flutter.dart' show DriveInfo;
import 'package:babywatch/settings/other_drives.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('je kiest zelf welke drives van het toestel gaan', (tester) async {
    List<String>? chosen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await showDialog<List<String>>(
              context: context,
              builder: (_) => const OtherDrivesDialog(drives: [
                    DriveInfo(subject: 'atomic:a', name: 'Werk'),
                    DriveInfo(subject: 'atomic:b', name: ''),
                  ])),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Zonder naam'), findsOneWidget);
    // Niets staat vooraf aangevinkt.
    await tester.tap(find.text('Verwijder'));
    await tester.pump();
    expect(chosen, isNull);
    await tester.tap(find.text('Alles'));
    await tester.pump();
    expect(find.text('Verwijder 2'), findsOneWidget);
    await tester.tap(find.text('Werk'));
    await tester.pump();
    await tester.tap(find.text('Verwijder 1'));
    await tester.pumpAndSettle();
    expect(chosen, ['atomic:b']);
  });
}
