import 'dart:io';

import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
import 'package:babywatch/atomic/drive_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';

class _Drives implements Drives {
  final calls = <Symbol>[];

  @override
  dynamic noSuchMethod(Invocation i) {
    calls.add(i.memberName);
    throw UnimplementedError('${i.memberName}');
  }
}

void main() {
  test('uitgezet gaat er geen drive van dit toestel', () async {
    final drives = _Drives();
    final cleanup = DriveCleanup(drives, enabled: false);
    await cleanup.keepOnly('atomic:gezin');
    expect(await cleanup.unlisted(), isEmpty);
    expect(() => cleanup.drop(['atomic:werk']), throwsStateError);
    expect(drives.calls, isEmpty);
  });

  test('vanzelf gaat er niets weg, ook niet na een update', () async {
    expect(removeOtherDrivesByItself, isFalse);
    final drives = _Drives();
    await DriveCleanup(drives).keepOnly('atomic:gezin');
    expect(drives.calls, isEmpty);
  });

  test('wie zelf kiest kan drives wel weghalen', () async {
    expect(removeOtherDrives, isTrue);
    final drives = _Drives();
    await expectLater(() => DriveCleanup(drives).drop(['atomic:werk']), throwsUnimplementedError);
    expect(drives.calls, [#dropLocal]);
  });

  test('vanzelf aan gebruikt hij de store wel', () async {
    final drives = _Drives();
    await DriveCleanup(drives, byItself: true).keepOnly('atomic:gezin');
    expect(drives.calls, [#keepOnly]);
  });

  test('geen andere code haalt drives weg', () {
    final calls = RegExp(r'\.(keepOnly|dropLocal)\(');
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && calls.hasMatch(f.readAsStringSync()))
        .map((f) => f.uri.pathSegments.last)
        .toSet();
    expect(files, {'drive_cleanup.dart', 'family_store.dart'});
    final store = File('lib/atomic/family_store.dart').readAsStringSync();
    expect(calls.allMatches(store).length, '_cleanup.keepOnly('.allMatches(store).length);
  });
}
