import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:multicast_dns/multicast_dns.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Een gevonden Home Assistant op het thuisnetwerk.
class HaInstance {
  const HaInstance(this.name, this.url);
  final String name;
  final String url;

  @override
  bool operator ==(Object other) => other is HaInstance && other.url == url;
  @override
  int get hashCode => url.hashCode;
}

/// Een camera in Home Assistant, met (als die er is) de huilsensor van
/// hetzelfde apparaat. De Reolink-integratie maakt die voor camera's met
/// huildetectie.
class HaCameraEntity {
  const HaCameraEntity(this.entityId, this.name, {this.cryEntity});
  final String entityId;
  final String name;
  final String? cryEntity;
}

String _trim(String url) => url.replaceAll(RegExp(r'/+$'), '');

/// Zoekt Home Assistant op het netwerk: via mDNS (`_home-assistant._tcp`,
/// wat HA zelf aankondigt) en door `homeassistant.local:8123` te proberen.
Future<List<HaInstance>> discoverHomeAssistant({
  Duration timeout = const Duration(seconds: 4),
}) async {
  final found = <HaInstance>{};
  await Future.wait([
    _discoverMdns(timeout).then(found.addAll).catchError((_) {}),
    _probe('http://homeassistant.local:8123').then((ok) {
      if (ok) found.add(const HaInstance('Home Assistant', 'http://homeassistant.local:8123'));
    }),
  ]);
  return found.toList();
}

Future<List<HaInstance>> _discoverMdns(Duration timeout) async {
  const service = '_home-assistant._tcp.local';
  final client = MDnsClient();
  final out = <HaInstance>[];
  await client.start();
  try {
    await for (final ptr in client
        .lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer(service))
        .timeout(timeout, onTimeout: (sink) => sink.close())) {
      String? url;
      await for (final txt in client
          .lookup<TxtResourceRecord>(ResourceRecordQuery.text(ptr.domainName))
          .timeout(const Duration(seconds: 2), onTimeout: (sink) => sink.close())) {
        // HA zet onder meer internal_url en base_url in het TXT-record.
        for (final line in txt.text.split('\n')) {
          for (final key in ['internal_url=', 'base_url=']) {
            if (url == null && line.startsWith(key) && line.length > key.length) {
              url = line.substring(key.length);
            }
          }
        }
      }
      if (url == null) {
        await for (final srv in client
            .lookup<SrvResourceRecord>(ResourceRecordQuery.service(ptr.domainName))
            .timeout(const Duration(seconds: 2), onTimeout: (sink) => sink.close())) {
          url = 'http://${srv.target.replaceAll(RegExp(r'\.$'), '')}:${srv.port}';
        }
      }
      if (url != null) {
        final name = ptr.domainName.split('.').first;
        out.add(HaInstance(name, _trim(url)));
      }
    }
  } finally {
    client.stop();
  }
  return out;
}

/// Is er op dit adres een Home Assistant? (`/api/` geeft dan 401 zonder token.)
Future<bool> _probe(String base) async {
  try {
    final res = await http
        .get(Uri.parse('${_trim(base)}/api/'))
        .timeout(const Duration(seconds: 3));
    return res.statusCode == 401 || res.statusCode == 200;
  } catch (_) {
    return false;
  }
}

/// Normaliseert wat iemand intypt ("homeassistant.local", "192.168.1.10")
/// naar een adres, en controleert of er een HA zit.
Future<String?> checkAddress(String input) async {
  var s = input.trim();
  if (s.isEmpty) return null;
  final candidates = s.startsWith('http')
      ? [s]
      : [if (!s.contains(':')) 'http://$s:8123', 'http://$s', 'https://$s'];
  for (final c in candidates) {
    if (await _probe(c)) return _trim(c);
  }
  return null;
}

/// Inloggen bij Home Assistant zonder kopieer- en plakwerk.
///
/// HA's eigen inlogscherm opent in een venster in de app. Als `client_id`
/// gebruiken we een loopback-adres op deze telefoon; HA staat dat toe als de
/// redirect op hetzelfde adres landt (IndieAuth, met PKCE). Een klein
/// HTTP-servertje vangt de code op, de app ruilt hem voor een token en maakt
/// daarmee een langlevend token aan, dat in de veilige opslag gaat en ook
/// naar het horloge kan.
Future<String> loginToHomeAssistant(String baseUrl) async {
  final base = _trim(baseUrl);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final clientId = 'http://127.0.0.1:${server.port}/';
  final redirect = 'http://127.0.0.1:${server.port}/auth';
  final rnd = Random.secure();
  String token(int n) => base64Url.encode(List.generate(n, (_) => rnd.nextInt(256))).replaceAll('=', '');
  final state = token(16);
  final verifier = token(48);
  final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

  final code = Completer<String>();
  final sub = server.listen((req) async {
    if (req.uri.path == '/') {
      // De client_id-pagina zelf: HA mag hem ophalen.
      req.response
        ..headers.contentType = ContentType.html
        ..write('<!doctype html><title>Babywatch</title>'
            '<link rel="redirect_uri" href="$redirect"><p>Babywatch</p>');
      await req.response.close();
      return;
    }
    final q = req.uri.queryParameters;
    req.response
      ..headers.contentType = ContentType.html
      ..write('<!doctype html><meta name="viewport" content="width=device-width">'
          '<body style="font-family:sans-serif;text-align:center;padding-top:30vh">'
          '<p>Gelukt. Je kunt terug naar Babywatch.</p>');
    await req.response.close();
    if (!code.isCompleted) {
      if (q['state'] == state && q['code'] != null) {
        code.complete(q['code']);
      } else {
        code.completeError(HaConnectException('Inloggen afgebroken.'));
      }
    }
  });

  try {
    final authorize = Uri.parse('$base/auth/authorize').replace(queryParameters: {
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirect,
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    });
    if (!await launchUrl(authorize, mode: LaunchMode.inAppWebView)) {
      throw HaConnectException('Kan het inlogscherm van Home Assistant niet openen.');
    }
    final c = await code.future.timeout(const Duration(minutes: 5));
    await closeInAppWebView().catchError((_) {});

    final res = await http.post(Uri.parse('$base/auth/token'), body: {
      'grant_type': 'authorization_code',
      'code': c,
      'client_id': clientId,
      'code_verifier': verifier,
    });
    if (res.statusCode != 200) {
      throw HaConnectException('Home Assistant weigerde de inlog (${res.statusCode}).');
    }
    final access = (jsonDecode(res.body) as Map<String, dynamic>)['access_token'] as String;
    return await _longLivedToken(base, access);
  } finally {
    await sub.cancel();
    await server.close(force: true);
  }
}

/// Maakt een langlevend token via de websocket-API (daar is geen REST-variant
/// voor). Tien jaar geldig; intrekken kan in je HA-profiel onder Beveiliging.
Future<String> _longLivedToken(String base, String accessToken) async {
  final ws = Uri.parse('${base.replaceFirst(RegExp('^http'), 'ws')}/api/websocket');
  final channel = WebSocketChannel.connect(ws);
  final messages = StreamIterator(channel.stream.map((m) => jsonDecode(m as String) as Map<String, dynamic>));
  try {
    Future<Map<String, dynamic>> next() async {
      if (!await messages.moveNext().timeout(const Duration(seconds: 10))) {
        throw HaConnectException('Verbinding met Home Assistant verbroken.');
      }
      return messages.current;
    }

    await next(); // auth_required
    channel.sink.add(jsonEncode({'type': 'auth', 'access_token': accessToken}));
    if ((await next())['type'] != 'auth_ok') {
      throw HaConnectException('Home Assistant accepteerde de inlog niet.');
    }
    channel.sink.add(jsonEncode({
      'id': 1,
      'type': 'auth/long_lived_access_token',
      'client_name': 'Babywatch',
      'lifespan': 3650,
    }));
    final r = await next();
    if (r['success'] != true) {
      throw HaConnectException('Kon geen token aanmaken: ${r['error']?['message']}');
    }
    return r['result'] as String;
  } finally {
    await channel.sink.close();
  }
}

/// Alle camera's, met de huilsensor van hetzelfde apparaat als die er is.
Future<List<HaCameraEntity>> listCameras(String baseUrl, String token) async {
  final res = await http.get(Uri.parse('${_trim(baseUrl)}/api/states'),
      headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 10));
  if (res.statusCode != 200) {
    throw HaConnectException('Home Assistant gaf ${res.statusCode}.');
  }
  final states = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  String name(Map<String, dynamic> s) =>
      (s['attributes']?['friendly_name'] as String?) ?? (s['entity_id'] as String);
  final cry = states
      .where((s) => (s['entity_id'] as String).startsWith('binary_sensor.'))
      .where((s) {
        final id = (s['entity_id'] as String).toLowerCase();
        return id.contains('cry') || id.contains('huil') || id.contains('crying');
      })
      .toList();

  // Reolink noemt entities naar het apparaat: camera.kinderkamer_fluent hoort
  // bij binary_sensor.kinderkamer_baby_crying. Kies de sensor met de langste
  // gemeenschappelijke prefix.
  String? cryFor(String cameraId) {
    final stem = cameraId.substring('camera.'.length);
    String? best;
    var bestLen = 0;
    for (final s in cry) {
      final id = (s['entity_id'] as String).substring('binary_sensor.'.length);
      var n = 0;
      while (n < stem.length && n < id.length && stem[n] == id[n]) {
        n++;
      }
      if (n > bestLen && n >= 3) {
        best = s['entity_id'] as String;
        bestLen = n;
      }
    }
    return best ?? (cry.length == 1 ? cry.first['entity_id'] as String : null);
  }

  return states
      .where((s) => (s['entity_id'] as String).startsWith('camera.'))
      .map((s) => HaCameraEntity(s['entity_id'] as String, name(s), cryEntity: cryFor(s['entity_id'] as String)))
      .toList();
}

/// Huilt de baby nu? `null` als het niet op te vragen is.
Future<bool?> isCrying(String baseUrl, String token, String entity) async {
  try {
    final res = await http.get(Uri.parse('${_trim(baseUrl)}/api/states/$entity'),
        headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 5));
    if (res.statusCode != 200) return null;
    return (jsonDecode(res.body) as Map<String, dynamic>)['state'] == 'on';
  } catch (_) {
    return null;
  }
}

/// Wanneer een sensor (zoals huilen) aan stond sinds [fromMs], uit de
/// geschiedenis van Home Assistant. `null` als het niet op te vragen is.
Future<List<(int, int)>?> onPeriods(String baseUrl, String token, String entity, int fromMs) async {
  try {
    final from = DateTime.fromMillisecondsSinceEpoch(fromMs, isUtc: true).toIso8601String();
    final uri = Uri.parse('${_trim(baseUrl)}/api/history/period/$from'
        '?filter_entity_id=$entity&minimal_response&no_attributes');
    final res = await http
        .get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final all = jsonDecode(res.body) as List;
    if (all.isEmpty) return const [];
    final now = DateTime.now().millisecondsSinceEpoch;
    final out = <(int, int)>[];
    int? since;
    for (final s in (all.first as List).cast<Map<String, dynamic>>()) {
      final t = DateTime.parse(s['last_changed'] as String).millisecondsSinceEpoch;
      final on = s['state'] == 'on';
      if (on && since == null) since = t;
      if (!on && since != null) {
        out.add((since, t));
        since = null;
      }
    }
    if (since != null) out.add((since, now));
    return out;
  } catch (_) {
    return null;
  }
}

class HaConnectException implements Exception {
  HaConnectException(this.message);
  final String message;
  @override
  String toString() => message;
}
