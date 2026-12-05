import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../camera/crop.dart';

/// Instellingen per toestel. Geheimen (Atomic-agent, Home Assistant-token)
/// staan in de veilige opslag; de rest in gewone voorkeuren.
class Settings {
  Settings({
    this.atomicConfigJson,
    this.agentSecret,
    this.birthMs,
    this.linkedWatch,
    this.haUrl,
    this.haToken,
    this.cameraEntity,
    this.cryEntity,
    this.crop = CropRect.full,
  });

  /// Drive, baby en ontologie van het gezin (geen geheimen). Wordt bij het
  /// aanmaken of aannemen van een uitnodiging gevuld.
  String? atomicConfigJson;
  String? agentSecret;
  int? birthMs;

  /// Naam van het horloge waar de koppeling het laatst heen ging.
  String? linkedWatch;

  /// Bijvoorbeeld `http://homeassistant.local:8123`.
  String? haUrl;
  String? haToken;

  /// Bijvoorbeeld `camera.kinderkamer_fluent`.
  String? cameraEntity;

  /// Huilsensor van dezelfde Reolink, bijvoorbeeld `binary_sensor.kinderkamer_baby_crying`.
  String? cryEntity;
  CropRect crop;

  bool get hasAtomic =>
      (atomicConfigJson ?? '').isNotEmpty && (agentSecret ?? '').isNotEmpty;
  bool get hasCamera =>
      (haUrl ?? '').isNotEmpty &&
      (haToken ?? '').isNotEmpty &&
      (cameraEntity ?? '').isNotEmpty;

  static const _secure = FlutterSecureStorage();

  static Future<Settings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final cropJson = prefs.getString('crop');
    return Settings(
      atomicConfigJson: prefs.getString('atomicConfig'),
      agentSecret: await _secure.read(key: 'agentSecret'),
      birthMs: prefs.getInt('birthMs'),
      linkedWatch: prefs.getString('linkedWatch'),
      haUrl: prefs.getString('haUrl'),
      haToken: await _secure.read(key: 'haToken'),
      cameraEntity: prefs.getString('cameraEntity'),
      cryEntity: prefs.getString('cryEntity'),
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
    await put('cameraEntity', cameraEntity);
    await put('cryEntity', cryEntity);
    await put('crop', jsonEncode(crop.toJson()));
    if (birthMs == null) {
      await prefs.remove('birthMs');
    } else {
      await prefs.setInt('birthMs', birthMs!);
    }
    await _secure.write(key: 'agentSecret', value: agentSecret);
    await _secure.write(key: 'haToken', value: haToken);
  }
}
