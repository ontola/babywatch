import 'package:babywatch/camera/camera_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2027, 1, 2, 10);
  CameraStatus at(Duration? age, {bool live = false, String? error}) =>
      CameraStatus.of(live: live, frameAt: age == null ? null : now.subtract(age), error: error, now: now);

  test('alleen een lopende stream heet live', () {
    expect(at(const Duration(hours: 3), live: true).label, 'Live');
    expect(at(null).label, 'Live laden...');
    expect(at(const Duration(seconds: 2)).label, 'Live laden...');
    expect(at(const Duration(seconds: 2)).stale, isFalse);
  });

  test('een oud beeld zegt hoe oud het is', () {
    final s = at(const Duration(minutes: 3));
    expect(s.label, 'Laden, beeld 3 min oud');
    expect(s.stale, isTrue);
    expect(at(const Duration(hours: 5)).label, 'Laden, beeld 5 uur oud');
  });

  test('geen verbinding', () {
    expect(at(null, error: 'x').label, 'Geen verbinding');
    expect(at(const Duration(seconds: 40), error: 'x').label, 'Geen verbinding, beeld 40 s oud');
  });
}
