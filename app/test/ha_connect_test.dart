import 'dart:convert';
import 'dart:io';

import 'package:babywatch/camera/ha_connect.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer ha;
  late String base;

  setUpAll(() async {
    // Een nep-Home Assistant met twee camera's en de Reolink-huilsensor.
    ha = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${ha.port}';
    ha.listen((req) async {
      final authed = req.headers.value('authorization') == 'Bearer t0ken';
      if (req.uri.path == '/api/') {
        req.response.statusCode = 401;
      } else if (!authed) {
        req.response.statusCode = 401;
      } else if (req.uri.path == '/api/states') {
        req.response.write(jsonEncode([
          {'entity_id': 'camera.kinderkamer_fluent', 'state': 'idle', 'attributes': {'friendly_name': 'Kinderkamer'}},
          {'entity_id': 'camera.voordeur', 'state': 'idle', 'attributes': {}},
          {'entity_id': 'binary_sensor.kinderkamer_baby_crying', 'state': 'on', 'attributes': {}},
          {'entity_id': 'binary_sensor.voordeur_person', 'state': 'off', 'attributes': {}},
        ]));
      } else if (req.uri.path == '/api/states/binary_sensor.kinderkamer_baby_crying') {
        req.response.write(jsonEncode({'state': 'on'}));
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
  });

  tearDownAll(() => ha.close(force: true));

  test('adres herkennen', () async {
    expect(await checkAddress(base), base);
    expect(await checkAddress('127.0.0.1:${ha.port}'), 'http://127.0.0.1:${ha.port}');
    expect(await checkAddress('127.0.0.1:1'), isNull);
  });

  test('camera\'s met bijbehorende huilsensor', () async {
    final cams = await listCameras(base, 't0ken');
    expect(cams.map((c) => c.entityId), ['camera.kinderkamer_fluent', 'camera.voordeur']);
    expect(cams.first.name, 'Kinderkamer');
    expect(cams.first.cryEntity, 'binary_sensor.kinderkamer_baby_crying');
    expect(await isCrying(base, 't0ken', cams.first.cryEntity!), isTrue);
  });
}
