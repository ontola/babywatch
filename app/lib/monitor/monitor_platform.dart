import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Eén frame van 20 ms uit de microfoon: het niveau in dBFS en het geluid als
/// 160 bytes µ-law (8 kHz).
class MicFrame {
  const MicFrame(this.db, this.ulaw);
  final double db;
  final Uint8List ulaw;
}

/// Wat de babyfoon over zijn batterij meldt.
class Battery {
  const Battery(this.level, this.charging, this.temperature);
  final int level;
  final bool charging;
  final double temperature;
}

/// Geluid in en uit via Android (Monitor.kt). Het netwerk zit in Dart.
class MonitorPlatform {
  static const _ch = MethodChannel('babywatch/monitor');
  static const _frames = EventChannel('babywatch/monitor/frames');

  static bool get supported => Platform.isAndroid;

  static Future<bool> hasMic() async =>
      supported && (await _ch.invokeMethod<bool>('hasMic') ?? false);

  /// De naam van de telefoon ("Galaxy S24 van Anja"), of null.
  static Future<String?> deviceName() async {
    if (!supported) return null;
    try {
      final n = (await _ch.invokeMethod<String>('deviceName'))?.trim();
      return n == null || n.isEmpty ? null : n;
    } on PlatformException {
      return null;
    }
  }

  /// Mag het alarmscherm over alles heen komen?
  static Future<bool> fullScreenAllowed() async {
    if (!supported) return true;
    try {
      return await _ch.invokeMethod<bool>('fullScreenAllowed') ?? true;
    } on PlatformException {
      return true;
    }
  }

  static Future<void> openFullScreenSettings() async {
    if (supported) await _ch.invokeMethod<bool>('openFullScreenSettings');
  }

  static Future<bool> requestMic() async =>
      supported && (await _ch.invokeMethod<bool>('requestMic') ?? false);

  /// Start de opname (voorgrondservice met melding) en geeft de frames.
  /// [name] is de naam van deze babyfoon (zie [lost]).
  static Stream<MicFrame> capture(String name) {
    late StreamController<MicFrame> out;
    StreamSubscription<dynamic>? sub;
    out = StreamController<MicFrame>(
      onListen: () async {
        sub = _frames.receiveBroadcastStream().listen((e) {
          final b = e as Uint8List;
          if (b.length < 2) return;
          out.add(MicFrame(b.buffer.asByteData(b.offsetInBytes).getInt8(0).toDouble(),
              Uint8List.sublistView(b, 1)));
        }, onError: out.addError);
        try {
          await _ch.invokeMethod<bool>('startCapture', {'id': name});
        } on PlatformException catch (e) {
          out.addError(e.message ?? 'Microfoon niet te starten');
        }
      },
      onCancel: () async {
        await sub?.cancel();
        await _ch.invokeMethod<bool>('stopCapture');
      },
    );
    return out.stream;
  }

  static Future<void> startPlayback(String node) =>
      _ch.invokeMethod<bool>('startPlayback', {'id': node});
  static Future<void> stopPlayback() => _ch.invokeMethod<bool>('stopPlayback');

  /// Eén frame µ-law naar de luidspreker (met jitterbuffer).
  static void play(Uint8List ulaw) {
    unawaited(_ch.invokeMethod<void>('play', ulaw));
  }

  static final _handlers = <String, void Function()>{};

  static void _on(String method, void Function() f) {
    if (!supported) return;
    _handlers[method] = f;
    _ch.setMethodCallHandler((call) async {
      _handlers[call.method]?.call();
      return null;
    });
  }

  /// Wordt aangeroepen als het alarm via de melding is gestopt.
  static void onAlarmStopped(void Function() f) => _on('alarmStopped', f);

  /// Camerageluid op de achtergrond: voorgrondservice met melding, zodat
  /// Android het geluid laat doorspelen met de app dicht of het scherm uit.
  static Future<void> startCameraAudio(String name, String id) async {
    if (supported) await _ch.invokeMethod<bool>('startCameraAudio', {'name': name, 'id': id});
  }

  /// Op de achtergrond: alleen het geluid van [url] afspelen, zonder beeld.
  static Future<void> playCameraAudio(String url) async {
    if (supported) await _ch.invokeMethod<bool>('playCameraAudio', {'url': url});
  }

  /// Terug op de voorgrond: de app speelt zelf weer, met beeld.
  static Future<void> pauseCameraAudio() async {
    if (supported) await _ch.invokeMethod<bool>('pauseCameraAudio');
  }

  static Future<void> stopCameraAudio() async {
    if (supported) await _ch.invokeMethod<bool>('stopCameraAudio');
  }

  /// Wordt aangeroepen als het camerageluid via de melding is gestopt.
  static void onCameraAudioStopped(void Function() f) => _on('cameraAudioStopped', f);

  /// Wat stopte zonder dat iemand dat vroeg (de telefoon sloot de app) en weer
  /// aan moet: `monitor` (naam), `listen` (node) en `camera` (sleutel). Wat
  /// weer aan gaat, verdwijnt er vanzelf uit.
  static Future<Map<String, String>> lost() async =>
      supported ? await _ch.invokeMapMethod<String, String>('lost') ?? const {} : const {};

  static Future<void> forgetLost() async {
    if (supported) await _ch.invokeMethod<bool>('forgetLost');
  }

  static Future<void> alarm(bool on, {String text = ''}) async {
    if (!supported) return;
    await _ch.invokeMethod<bool>('alarm', {'on': on, 'text': text});
  }

  static Future<Battery?> battery() async {
    if (!supported) return null;
    final m = await _ch.invokeMapMethod<String, Object?>('battery');
    if (m == null) return null;
    return Battery((m['level'] as num?)?.toInt() ?? -1, m['charging'] as bool? ?? false,
        (m['temperature'] as num?)?.toDouble() ?? 0);
  }
}
