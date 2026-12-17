import 'dart:io';

import 'package:flutter/services.dart';

/// Of Android de app op de achtergrond beperkt (batterij op "Beperkt"), en
/// een knop naar de instelling om dat op "Onbeperkt" te zetten.
class BatterySettings {
  static const _ch = MethodChannel('babywatch/battery');

  static Future<bool> restricted() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ch.invokeMethod<bool>('restricted') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> open() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<bool>('open');
    } catch (_) {}
  }
}
