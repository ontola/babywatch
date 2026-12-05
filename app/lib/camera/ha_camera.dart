import 'dart:convert';
import 'dart:io';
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

  /// Vraagt Home Assistant om een live HLS-stream (beeld en geluid) van de
  /// camera, via de websocket-API. Het adres bevat zijn eigen toegangscode.
  Future<Uri> liveUri() async {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final ws = await WebSocket.connect('${base.replaceFirst(RegExp('^http'), 'ws')}/api/websocket')
        .timeout(const Duration(seconds: 5));
    try {
      await for (final raw in ws.timeout(const Duration(seconds: 8))) {
        final m = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (m['type']) {
          case 'auth_required':
            ws.add(jsonEncode({'type': 'auth', 'access_token': token}));
          case 'auth_ok':
            ws.add(jsonEncode({'id': 1, 'type': 'camera/stream', 'entity_id': entity}));
          case 'auth_invalid':
            throw HaCameraException('Home Assistant weigert de toegang');
          case 'result':
            final url = (m['result'] as Map?)?['url'] as String?;
            if (m['success'] != true || url == null) {
              throw HaCameraException('Geen live beeld: ${(m['error'] as Map?)?['message'] ?? 'onbekend'}');
            }
            return Uri.parse('$base$url');
        }
      }
      throw HaCameraException('Home Assistant sloot de verbinding');
    } finally {
      await ws.close();
    }
  }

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
