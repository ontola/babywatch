import 'package:babywatch/monitor/sound_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// [seconds] seconden aan frames van [db] dBFS vanaf [t].
  int feed(SoundDetector d, double db, int seconds, int t, List<SoundState> changes) {
    for (var i = 0; i < seconds * 50; i++) {
      t += 20;
      final c = d.add(db, t);
      if (c != null) changes.add(c);
    }
    return t;
  }

  test('a quiet room stays quiet', () {
    final d = SoundDetector(startMs: 0);
    final changes = <SoundState>[];
    feed(d, -70, 60, 0, changes);
    expect(changes, isEmpty);
    expect(d.state, SoundState.quiet);
  });

  test('a short noise is not crying, and quiet comes back', () {
    final d = SoundDetector(startMs: 0);
    final changes = <SoundState>[];
    var t = feed(d, -70, 30, 0, changes);
    t = feed(d, -30, 4, t, changes);
    expect(changes, [SoundState.noise]);
    t = feed(d, -70, 31, t, changes);
    expect(changes, [SoundState.noise, SoundState.quiet]);
  });

  test('sustained sound becomes crying, then quiet after 30 s', () {
    final d = SoundDetector(startMs: 0);
    final changes = <SoundState>[];
    var t = feed(d, -70, 30, 0, changes);
    t = feed(d, -25, 15, t, changes);
    expect(changes, [SoundState.noise, SoundState.crying]);
    expect(d.peak, greaterThan(-30));
    t = feed(d, -70, 31, t, changes);
    expect(changes.last, SoundState.quiet);
  });

  test('the floor follows a louder room, so a fan is not noise', () {
    final d = SoundDetector(startMs: 0);
    final changes = <SoundState>[];
    var t = feed(d, -70, 10, 0, changes);
    // A fan switches on, a little above the floor: the floor follows.
    t = feed(d, -62, 60, t, changes);
    expect(d.floor, greaterThan(-63));
    changes.clear();
    feed(d, -62, 60, t, changes);
    expect(changes, isEmpty);
    expect(d.state, SoundState.quiet);
  });
}
