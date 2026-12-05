import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Haalt camerabeelden op via de lokale Home Assistant. Werkt alleen op het
/// thuisnetwerk, zoals bedoeld. Gebruikt de standaard camera-proxy van HA,
/// dus het werkt met de Reolink-integratie en met go2rtc.
class HaCamera {
  HaCamera({
    required this.baseUrl,
    required this.token,
    required this.entity,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String token;
  final String entity;
  final http.Client _client;

  Uri get snapshotUri => Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/camera_proxy/$entity');

  /// MJPEG-stream, voor als we later echte live-video tonen.
  Uri get streamUri => Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/api/camera_proxy_stream/$entity');

  Map<String, String> get headers => {'Authorization': 'Bearer $token'};

  Future<Uint8List> snapshot() async {
    final res = await _client
        .get(snapshotUri, headers: headers)
        .timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) {
      throw HaCameraException(
          'Home Assistant gaf ${res.statusCode} voor $entity');
    }
    return res.bodyBytes;
  }
}

class HaCameraException implements Exception {
  HaCameraException(this.message);
  final String message;
  @override
  String toString() => message;
}
