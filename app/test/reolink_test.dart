import 'dart:convert';
import 'dart:io';

import 'package:babywatch/camera/cameras.dart';
import 'package:babywatch/camera/crop.dart';
import 'package:babywatch/camera/discovery.dart';
import 'package:babywatch/camera/reolink.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer cam;
  late String host;
  final users = <String, Map<String, dynamic>>{};
  var setNetPort = <String, dynamic>{};

  setUpAll(() async {
    // Een nep-Reolink met de HTTP-API: inloggen, gebruikers, poorten, snapshot.
    cam = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    host = '127.0.0.1:${cam.port}';
    cam.listen((req) async {
      final q = req.uri.queryParameters;
      final cmd = q['cmd'];
      Map<String, dynamic> ok(Map<String, dynamic> value) => {'cmd': cmd, 'code': 0, 'value': value};
      Map<String, dynamic> err(int code, String detail) =>
          {'cmd': cmd, 'code': 1, 'error': {'rspCode': code, 'detail': detail}};
      if (cmd == 'Snap') {
        final u = users[q['user']];
        if (u == null || u['password'] != q['password']) {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode([err(-6, 'please login first')]));
        } else {
          req.response.headers.contentType = ContentType('image', 'jpeg');
          req.response.add([0xff, 0xd8, 0xff, 0xd9]);
        }
        await req.response.close();
        return;
      }
      if (req.method == 'GET') {
        // Zo antwoordt een echte Reolink zonder inlog.
        req.response.write('[ { "cmd" : "Unknown", "code" : 1, "error" : '
            '{ "detail" : "please login first", "rspCode" : -6 } } ]');
        await req.response.close();
        return;
      }
      final authed = q['token'] == 'tok';
      Map<String, dynamic> res;
      if (cmd == 'Login') {
        final body = jsonDecode(await utf8.decodeStream(req)) as List<dynamic>;
        final user = body.first['param']['User'] as Map<String, dynamic>;
        res = user['userName'] == 'admin' && user['password'] == 'geheim'
            ? ok({'Token': {'name': 'tok', 'leaseTime': 3600}})
            : err(-7, 'login failed');
      } else if (!authed) {
        res = err(-6, 'please login first');
      } else {
        final body = jsonDecode(await utf8.decodeStream(req)) as List<dynamic>;
        final param = body.first['param'] as Map<String, dynamic>;
        res = switch (cmd) {
          'GetDevInfo' => ok({'DevInfo': {'name': 'Kinderkamer', 'model': 'E1 Pro'}}),
          'GetNetPort' => ok({'NetPort': {'rtspPort': 554, 'rtspEnable': 0, 'httpEnable': 1}}),
          'SetNetPort' => () {
              setNetPort = param['NetPort'] as Map<String, dynamic>;
              return ok({});
            }(),
          'GetEnc' => ok({'Enc': {'mainStream': {'vType': 'h265'}}}),
          'GetUser' => ok({'User': [for (final u in users.values) {'userName': u['userName'], 'level': u['level']}]}),
          'DelUser' => () {
              users.remove(param['User']['userName']);
              return ok({});
            }(),
          'AddUser' => () {
              final u = (param['User'] as Map<String, dynamic>);
              users[u['userName'] as String] = u;
              return ok({});
            }(),
          'Logout' => ok({}),
          _ => err(-9, 'not support'),
        };
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode([res]));
      await req.response.close();
    });
  });

  tearDownAll(() => cam.close(force: true));

  test('herkent een Reolink zonder in te loggen', () async {
    expect(await isReolink(host), isTrue);
    expect(await isReolink('127.0.0.1:1'), isFalse);
  });

  test('leest een ONVIF ProbeMatch', () {
    const xml = '<?xml version="1.0"?><SOAP-ENV:Envelope><SOAP-ENV:Body><d:ProbeMatches><d:ProbeMatch>'
        '<d:Types>dn:NetworkVideoTransmitter</d:Types>'
        '<d:Scopes>onvif://www.onvif.org/type/video_encoder onvif://www.onvif.org/name/Kinder%20kamer '
        'onvif://www.onvif.org/hardware/E1_Pro onvif://www.onvif.org/mfr/Reolink</d:Scopes>'
        '<d:XAddrs>http://192.168.1.20:8000/onvif/device_service</d:XAddrs>'
        '</d:ProbeMatch></d:ProbeMatches></SOAP-ENV:Body></SOAP-ENV:Envelope>';
    final c = parseProbeMatch(xml, '192.168.1.20')!;
    expect(c.host, '192.168.1.20');
    expect(c.name, 'Kinder kamer');
    expect(c.maker, 'Reolink');
    expect(c.reolink, isTrue);
    expect(c.onvif, 'http://192.168.1.20:8000/onvif/device_service');
    expect(parseProbeMatch('<Hello/>', '1.2.3.4'), isNull);
  });

  test('Reolink-UDP-discovery: zelfde bericht als reolink_aio, en antwoord terug lezen', () {
    const fromPython = '3acf872a3c000000010000003930000040c62c468e507d2d96916666c76c5367c0ad7bbe1025018c2d58a8d7992f47b6eb36cf38f4035f6bf8a55075f0312932afbc32b020156cb81b14e8f5df414c89';
    final probe = reolinkUdpProbe(5555, 12345);
    expect(probe.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), fromPython);
    // Ons eigen bericht is ook een geldig Reolink-bericht.
    expect(parseReolinkUdp(probe), contains('<port>5555</port>'));
    expect(parseReolinkUdp([1, 2, 3]), isNull);
  });

  test('verkeerd wachtwoord geeft een duidelijke fout', () async {
    expect(() => createReolinkGuest(host, 'admin', 'fout'), throwsA(isA<ReolinkException>()));
  });

  test('maakt een gastaccount dat alleen kan kijken, en zet RTSP aan', () async {
    users['babywatch'] = {'userName': 'babywatch', 'password': 'oud', 'level': 'guest'};
    final g = await createReolinkGuest(host, 'admin', 'geheim');
    expect(g.name, 'Kinderkamer');
    expect(g.user, 'babywatch');
    expect(g.password, isNot('oud'));
    expect(g.password.length, 20);
    expect(users['babywatch']!['level'], 'guest');
    expect(users['babywatch']!['password'], g.password);
    expect(setNetPort['rtspEnable'], 1);
    expect(g.rtspMain, 'h265Preview_01_main');
    final jpeg = await reolinkSnapshot(host, g.user, g.password);
    expect(jpeg.first, 0xff);
  });

  test('camera als log-entry heen en terug', () {
    const spec = CameraSpec(
      id: 'page#reolink-1',
      name: 'Kinderkamer',
      kind: CameraKind.reolink,
      host: '192.168.1.20',
      user: 'babywatch',
      password: 'abc',
      rtspMain: 'h264Preview_01_main',
      cryEntity: 'binary_sensor.kinderkamer_baby_crying',
      crop: CropRect(0.1, 0.2, 0.3, 0.4),
      mainAt: 5,
    );
    final back = CameraSpec.fromFields({...spec.toFields(), 'id': spec.id})!;
    expect(back.toFields(), spec.toFields());
    expect(back.id, spec.id);
    expect(back.key, 'reolink-192-168-1-20');
    // Andere entries in hetzelfde log tellen niet mee.
    expect(CameraSpec.fromFields({'t': 'iets anders'}), isNull);
    // Een HA-camera zonder entity is onbruikbaar.
    expect(CameraSpec.fromFields({'kind': 'camera', 'src': 'ha'}), isNull);
  });

  test('Reolink-bron geeft RTSP en snapshot-adres met het gastaccount', () async {
    const spec = CameraSpec(
        name: 'K', kind: CameraKind.reolink, host: '10.0.0.5', user: 'babywatch', password: 'pw', rtspPort: 8554);
    final s = sourceFor(spec, null)!;
    final (uri, _) = await s.live();
    expect(uri.toString(), 'rtsp://babywatch:pw@10.0.0.5:8554/Preview_01_main');
    expect(s.liveUrl, 'rtsp://babywatch:pw@10.0.0.5:8554/Preview_01_sub');
    expect(s.snapUrl, contains('cmd=Snap'));
    expect(s.snapAuth, isNull);
    expect(await s.crying(), isNull);
    // Een HA-camera kan dit toestel alleen zien met HA hier.
    const ha = CameraSpec(name: 'H', kind: CameraKind.homeAssistant, entity: 'camera.k');
    expect(sourceFor(ha, null), isNull);
    expect(sourceFor(ha, const HaLink('http://ha:8123', 't'))!.snapAuth, 'Bearer t');
  });
}
