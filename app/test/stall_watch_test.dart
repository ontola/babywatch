import 'package:babywatch/camera/live_video.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const s = Duration(seconds: 1);

  test('beeld dat loopt staat niet stil', () {
    final w = StallWatch();
    for (var i = 0; i < 20; i++) {
      expect(w.stalled(s * (i * 5), running: true), isFalse);
    }
  });

  test('de tijd staat stil terwijl de speler zegt dat hij loopt', () {
    final w = StallWatch()
      ..stalled(s, running: true)
      ..stalled(s * 5, running: true);
    expect(w.stalled(s * 5, running: true), isFalse);
    expect(w.stalled(s * 5, running: true), isFalse);
    expect(w.stalled(s * 5, running: true), isTrue);
  });

  test('eindeloos laden, ook zonder eerste beeld', () {
    final w = StallWatch();
    expect(w.stalled(Duration.zero, running: false), isFalse);
    expect(w.stalled(Duration.zero, running: false), isFalse);
    expect(w.stalled(Duration.zero, running: false), isTrue);
  });

  test('even haperen telt niet', () {
    final w = StallWatch()
      ..stalled(s, running: true)
      ..stalled(s, running: false)
      ..stalled(s, running: false);
    expect(w.stalled(s * 9, running: true), isFalse);
    expect(w.stalled(s * 9, running: false), isFalse);
  });

  test('een speler die nooit een tijd meldt blijft lopen', () {
    final w = StallWatch();
    for (var i = 0; i < 20; i++) {
      expect(w.stalled(Duration.zero, running: true), isFalse);
    }
  });
}
