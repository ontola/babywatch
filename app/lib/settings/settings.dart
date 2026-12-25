import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../camera/cameras.dart';
import '../camera/crop.dart';
import 'wear_sync.dart';

/// Instellingen per toestel. Geheimen (Atomic-agent, Home Assistant-token)
/// staan in de veilige opslag; de rest in gewone voorkeuren.
class Settings {
  Settings({
    this.atomicConfigJson,
    this.agentSecret,
    this.birthMs,
    this.linkedWatch,
    this.linkedWatchSig,
    this.familyDir,
    this.pendingInvite,
    this.pendingName,
    this.haUrl,
    this.haToken,
    this.cameraEntity,
    this.cryEntity,
    this.crop = CropRect.full,
    this.browsing = false,
    this.localCamerasJson,
    this.stuckRestartAt,
    this.sharing = false,
  });

  /// Delen via atomic.place staat aan op dit toestel (zie FamilyVault).
  bool sharing;

  /// Laatste keer dat de app zichzelf herstartte omdat de opslag vastzat.
  int? stuckRestartAt;

  /// Camera's zonder gezin (rondkijken): alleen op dit toestel. In een gezin
  /// staan ze in het log van de drive.
  String? localCamerasJson;

  /// Gekozen voor "eerst rondkijken": voorbeelddata in plaats van het welkomscherm.
  bool browsing;

  /// Drive, baby en ontologie van het gezin (geen geheimen). Wordt bij het
  /// aanmaken of aannemen van een uitnodiging gevuld.
  String? atomicConfigJson;
  String? agentSecret;
  int? birthMs;

  /// Naam van het horloge waar de koppeling het laatst heen ging.
  String? linkedWatch;

  /// Vingerafdruk van wat het horloge het laatst kreeg (config, camera,
  /// HA). Verandert die, dan stuurt de telefoon de koppeling opnieuw.
  String? linkedWatchSig;

  /// Map (onder app-support) met de lokale store van het huidige gezin.
  String? familyDir;

  /// Uitnodiging die na een herstart wordt aangenomen, met de naam erbij.
  String? pendingInvite;
  String? pendingName;

  /// Home Assistant op dit toestel, bijvoorbeeld `http://homeassistant.local:8123`.
  /// Nooit gedeeld in het gezin.
  String? haUrl;
  String? haToken;

  HaLink? get haLink => (haUrl ?? '').isNotEmpty && (haToken ?? '').isNotEmpty
      ? HaLink(haUrl!, haToken!)
      : null;

  /// De camera van vóór het camera-overzicht (één HA-camera per toestel).
  /// Wordt bij het openen één keer omgezet naar een camera in het gezin.
  String? cameraEntity;
  String? cryEntity;
  CropRect crop;

  bool get hasAtomic =>
      (atomicConfigJson ?? '').isNotEmpty && (agentSecret ?? '').isNotEmpty;
  bool get hasLegacyCamera => haLink != null && (cameraEntity ?? '').isNotEmpty;

  // Op macOS de gewone sleutelhanger: de data-protection-sleutelhanger vraagt
  // een provisioning profile (keychain-access-groups).
  static const _secure = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static Future<Settings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final cropJson = prefs.getString('crop');
    return Settings(
      atomicConfigJson: prefs.getString('atomicConfig'),
      agentSecret: await _secure.read(key: 'agentSecret'),
      birthMs: prefs.getInt('birthMs'),
      linkedWatch: prefs.getString('linkedWatch'),
      linkedWatchSig: prefs.getString('linkedWatchSig'),
      familyDir: prefs.getString('familyDir'),
      pendingInvite: prefs.getString('pendingInvite'),
      pendingName: prefs.getString('pendingName'),
      haUrl: prefs.getString('haUrl'),
      haToken: await _secure.read(key: 'haToken'),
      cameraEntity: prefs.getString('cameraEntity'),
      cryEntity: prefs.getString('cryEntity'),
      browsing: prefs.getBool('browsing') ?? false,
      localCamerasJson: prefs.getString('localCameras'),
      stuckRestartAt: prefs.getInt('stuckRestartAt'),
      sharing: prefs.getBool('sharing') ?? false,
      crop: cropJson == null
          ? CropRect.full
          : CropRect.fromJson(jsonDecode(cropJson) as Map<String, dynamic>),
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    Future<void> put(String k, String? v) async =>
        v == null ? prefs.remove(k) : prefs.setString(k, v);
    await put('atomicConfig', atomicConfigJson);
    await put('haUrl', haUrl);
    await put('linkedWatch', linkedWatch);
    await put('linkedWatchSig', linkedWatchSig);
    await put('familyDir', familyDir);
    await put('pendingInvite', pendingInvite);
    await put('pendingName', pendingName);
    await put('cameraEntity', cameraEntity);
    await put('cryEntity', cryEntity);
    await put('crop', jsonEncode(crop.toJson()));
    await put('localCameras', localCamerasJson);
    await prefs.setBool('browsing', browsing);
    await prefs.setBool('sharing', sharing);
    if (stuckRestartAt != null) await prefs.setInt('stuckRestartAt', stuckRestartAt!);
    if (birthMs == null) {
      await prefs.remove('birthMs');
    } else {
      await prefs.setInt('birthMs', birthMs!);
    }
    await _secure.write(key: 'agentSecret', value: agentSecret);
    await _secure.write(key: 'haToken', value: haToken);
  }

  /// Alles wissen: de lokale store met het hele babylog, de agent-sleutel,
  /// de Home Assistant-koppeling en alle voorkeuren. Op Android doet het
  /// systeem dat in één keer en stopt de app; elders wissen we zelf en sluit
  /// de app af. Andere apparaten van het gezin houden hun eigen kopie.
  static Future<void> wipeEverything() async {
    if (await WearSync.wipeEverything()) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    try {
      await _secure.deleteAll();
    } catch (_) {}
    for (final dir in [
      await getApplicationSupportDirectory(),
      await getApplicationDocumentsDirectory(),
    ]) {
      try {
        for (final e in dir.listSync()) {
          e.deleteSync(recursive: true);
        }
      } catch (_) {}
    }
    exit(0);
  }
}
