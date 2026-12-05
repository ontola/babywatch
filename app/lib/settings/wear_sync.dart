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
            'haUrl': s.haUrl,
            'haToken': s.haToken,
            'cameraEntity': s.cameraEntity,
            'crop': [s.crop.x, s.crop.y, s.crop.width, s.crop.height],
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }
}
