import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'src/rust/api/babywatch.dart';
import 'ui/day_strip.dart';

/// De Android-homescreenwidget: drie ronde knoppen zoals op het horloge.
/// De app stuurt de stand bij elke verversing; een tik op de widget komt
/// hier terug als `press`, ook als de app zelf niet open staat.
class HomeWidget {
  static const _channel = MethodChannel('babywatch/widget');
  static String? _last;

  /// Zet de handler voor tikken op de widget.
  static void listen(Future<void> Function(Button b) press) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'press') return null;
      final b = Button.values.where((b) => b.name == call.arguments).firstOrNull;
      if (b != null) await press(b);
      return true;
    });
    // Tikken die binnenkwamen terwijl de app (zonder scherm) opstartte.
    _channel.invokeMethod('ready').catchError((_) => null);
  }

  /// Stuurt de knoppen naar de widget (alleen als er iets veranderde).
  static Future<void> update(Dashboard d) async {
    if (!Platform.isAndroid) return;
    FaceDto? face(Button b) => d.faces.where((f) => f.button == b).firstOrNull;
    final diaperAgo = d.diaperAgoMinutes?.toInt();
    final scores = {
      Button.feed: d.feed.score,
      Button.diaper: (diaperAgo ?? 0) / TrackCards.diaperDue,
      Button.sleep: d.sleep.score,
    };
    final buttons = [
      for (final b in [Button.feed, Button.diaper, Button.sleep])
        {
          'button': b.name,
          'icon': face(b)?.icon ?? '',
          'text': watchElapsed(face(b)?.elapsed),
          'score': scores[b],
        },
    ];
    final String json;
    try {
      json = jsonEncode(buttons);
    } catch (_) {
      return;
    }
    if (json == _last) return;
    _last = json;
    try {
      await _channel.invokeMethod('update', json);
    } on PlatformException {
      // Geen widget-kant (oude build): niets aan de hand.
    } on MissingPluginException {
      // idem
    } catch (e) {
      debugPrint('widget: $e');
    }
  }
}
