/// Wat de babyfoon hoort.
enum SoundState {
  quiet('Stil'),
  noise('Geluid'),
  crying('Huilt');

  const SoundState(this.label);
  final String label;

  static SoundState parse(String? s) =>
      SoundState.values.where((v) => v.name == s).firstOrNull ?? SoundState.quiet;
}

/// Stil, geluid of huilen, alleen uit het geluidsniveau (fase 1 van
/// docs/babyfoon.md). Krijgt elke 20 ms het niveau in dBFS.
///
/// - De ruisvloer volgt langzaam het rustige niveau van de kamer.
/// - Een seconde is *luid* als minstens de helft van de frames meer dan
///   [margin] dB boven de vloer zit.
/// - 3 luide seconden binnen 5 is *geluid*; 10 seconden geluid (met korte
///   pauzes) is *huilt*; 30 seconden zonder luide seconde is weer *stil*.
///
/// Dit herkent geen huilen, alleen aanhoudend geluid. Een model komt later.
class SoundDetector {
  SoundDetector({this.margin = 15, int? startMs}) : _secondStart = startMs;

  final double margin;

  static const _framesPerSecond = 50;
  static const _noiseAfterLoud = 3;
  static const _cryAfterMs = 10000;
  static const _quietAfterMs = 30000;
  static const _minFloor = -75.0;

  double floor = -60;
  double level = -96;
  SoundState state = SoundState.quiet;

  /// Sinds wanneer de huidige [state] geldt (ms sinds epoch).
  int since = 0;

  /// Hoogste niveau (dBFS) in de huidige periode van geluid of huilen.
  double peak = -96;

  int? _secondStart;
  int _frames = 0;
  int _loudFrames = 0;
  double _sum = 0;
  final _recent = <bool>[]; // luide seconden, laatste 5
  int _noiseStart = 0;
  int _lastLoud = 0;

  /// Eén frame. Geeft de nieuwe toestand als die veranderde, anders null.
  SoundState? add(double db, int nowMs) {
    level = db;
    _secondStart ??= nowMs;
    if (since == 0) since = nowMs;
    _frames++;
    _sum += db;
    if (db > floor + margin) _loudFrames++;
    if (state != SoundState.quiet && db > peak) peak = db;

    // Vloer: snel omlaag, langzaam omhoog (ongeveer 10 s), en heel langzaam
    // (minuten) bij luid geluid, zodat een ventilator na een tijdje de
    // nieuwe stilte is maar een huilbui niet.
    if (db < floor) {
      floor += (db - floor) * 0.05;
    } else if (db <= floor + margin) {
      floor += (db - floor) * 0.002;
    } else {
      floor += (db - floor) * 0.0001;
    }
    if (floor < _minFloor) floor = _minFloor;

    if (_frames < _framesPerSecond) return null;
    final loud = _loudFrames * 2 >= _frames;
    _frames = 0;
    _loudFrames = 0;
    _sum = 0;
    _secondStart = nowMs;
    _recent.add(loud);
    if (_recent.length > 5) _recent.removeAt(0);
    if (loud) _lastLoud = nowMs;
    return _step(nowMs);
  }

  SoundState? _step(int now) {
    final loudCount = _recent.where((l) => l).length;
    final next = switch (state) {
      SoundState.quiet when loudCount >= _noiseAfterLoud => SoundState.noise,
      SoundState.noise when now - _lastLoud >= _quietAfterMs => SoundState.quiet,
      SoundState.noise when now - _noiseStart >= _cryAfterMs && now - _lastLoud < 3000 =>
        SoundState.crying,
      SoundState.crying when now - _lastLoud >= _quietAfterMs => SoundState.quiet,
      _ => state,
    };
    if (next == state) return null;
    if (state == SoundState.quiet) {
      _noiseStart = now;
      peak = level;
    }
    state = next;
    since = now;
    return next;
  }

  /// Gemiddeld niveau van de lopende seconde (voor een meter).
  double get average => _frames == 0 ? level : _sum / _frames;
}
