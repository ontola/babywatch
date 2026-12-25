import 'package:atomic_sync_flutter/atomic_sync_flutter.dart';
import 'package:flutter/foundation.dart';

/// Mogen drives die niet bij het gezin horen van dit toestel af? Uit: komt een
/// weggehaalde drive later terug, dan kan een back-up ervan beschadigd raken.
/// Pas aan met een atomic-server die dat oplost (PR 3252).
const removeOtherDrives = false;

/// De enige plek die drives van dit toestel haalt. Staat het uit, dan gebeurt
/// er niets: niet vanzelf, en de instellingen tonen geen lijst.
class DriveCleanup {
  const DriveCleanup(this._drives, {this.enabled = removeOtherDrives});
  final Drives _drives;
  final bool enabled;

  /// Alleen het gezin (en de lijst met drives van deze ouder) op dit toestel.
  /// Anders komen alle Atomic-drives van het account mee, met hun bestanden:
  /// dat was op één telefoon 2 GB. Kopieën die er al staan gaan alleen hier
  /// weg, niet op andere toestellen of servers.
  Future<void> keepOnly(String drive) async {
    if (!enabled) return;
    try {
      final gone = await _drives.keepOnly([drive]);
      if (gone.drives > 0 || gone.skipped.isNotEmpty) {
        debugPrint('Andere drives van dit toestel gehaald: ${gone.drives}, '
            '${gone.resources} onderdelen, ${gone.files} bestanden '
            '(${gone.fileKib ~/ 1024} MB); ${gone.skipped.length} gebleven');
      }
    } catch (e) {
      debugPrint('Andere drives weghalen mislukt: $e');
    }
  }

  /// Drives op dit toestel die niet bij het gezin horen en in geen enkele
  /// lijst van deze ouder staan. Die kunnen de laatste kopie zijn, dus
  /// [keepOnly] laat ze staan en de ouder kiest zelf.
  Future<List<DriveInfo>> unlisted() async => enabled ? await _drives.unlisted() : const [];

  /// Haalt [subjects] van dit toestel, nergens anders.
  Future<DroppedDrives> drop(List<String> subjects) {
    if (!enabled) throw StateError('Drives weghalen staat uit');
    return _drives.dropLocal(subjects);
  }
}
