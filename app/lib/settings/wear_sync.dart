import 'dart:io';

import 'package:flutter/services.dart';

import 'settings.dart';

/// Stuurt de koppeling naar het Galaxy Watch-horloge via de Wear Data Layer.
/// Alleen op Android; op iPhone is er (nog) geen horloge-app.
class WearSync {
  static const _channel = MethodChannel('babywatch/wear');

  /// `watchConfig` is de gezinsconfig met het node-ID van deze telefoon als
  /// peer: het horloge heeft een eigen lokale store en synct daarmee.
  static Future<bool> send(Settings s, String watchConfig) async {
    if (!Platform.isAndroid || !s.hasAtomic) return false;
    try {
      return await _channel.invokeMethod<bool>('sendConfig', {
            'config': watchConfig,
            'secret': s.agentSecret,
            'birthMs': s.birthMs,
            // Voor de camera-achtergrond van de watchface (ontwerp C).
            'haUrl': await _resolveLocal(s.haUrl),
            'haToken': s.haToken,
            'cameraEntity': s.cameraEntity,
            'cryEntity': s.cryEntity,
            'crop': [s.crop.x, s.crop.y, s.crop.width, s.crop.height],
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  /// Camera-instellingen voor de telefoon zelf: die luistert naar beweging
  /// en huilen en stuurt dan vaker een beeld naar het horloge.
  static Future<void> camera(Settings s) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('cameraConfig', {
        'haUrl': s.hasCamera ? await _resolveLocal(s.haUrl) : null,
        'haToken': s.haToken,
        'cameraEntity': s.hasCamera ? s.cameraEntity : null,
        'cryEntity': s.cryEntity,
        'crop': [s.crop.x, s.crop.y, s.crop.width, s.crop.height],
      });
    } on PlatformException {
      // Dan alleen de gewone verversing elke 5 minuten.
    } on MissingPluginException {
      // idem
    }
  }

  /// Houdt de p2p-node ook op de achtergrond in leven (Android-dienst met
  /// een stille melding), zodat het horloge altijd kan syncen.
  static Future<void> keepSyncing() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('keepSyncing');
    } on PlatformException {
      // Geen ramp: dan synct het alleen als de app open is.
    } on MissingPluginException {
      // idem
    }
  }

  /// Verbonden horloges en die waarop Babywatch al staat. Leeg buiten Android
  /// of als Wear OS niet op de telefoon staat.
  static Future<WatchStatus> status() async {
    if (!Platform.isAndroid) return const WatchStatus([], []);
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('watchStatus');
      List<String> names(String k) => ((m?[k] as List?) ?? []).cast<String>();
      return WatchStatus(names('watches'), names('installed'));
    } on PlatformException {
      return const WatchStatus([], []);
    } on MissingPluginException {
      return const WatchStatus([], []);
    }
  }
}

/// Het horloge kan `.local`-namen (mDNS) niet opzoeken: stuur het IP-adres
/// dat de telefoon ervoor vindt.
Future<String?> _resolveLocal(String? url) async {
  if (url == null) return null;
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.host.endsWith('.local')) return url;
  try {
    final addrs = await InternetAddress.lookup(uri.host, type: InternetAddressType.IPv4)
        .timeout(const Duration(seconds: 3));
    if (addrs.isEmpty) return url;
    return uri.replace(host: addrs.first.address).toString().replaceAll(RegExp(r'/+$'), '');
  } catch (_) {
    return url;
  }
}

class WatchStatus {
  const WatchStatus(this.watches, this.installed);
  final List<String> watches;
  final List<String> installed;
}
