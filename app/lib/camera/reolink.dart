import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Wat Babywatch van een camera bewaart (in het gezin): een eigen gastaccount
/// dat alleen kan kijken, plus de RTSP-paden.
class ReolinkGuest {
  const ReolinkGuest({
    required this.host,
    required this.user,
    required this.password,
    required this.name,
    this.rtspPort = 554,
    this.rtspMain = 'Preview_01_main',
    this.rtspSub = 'Preview_01_sub',
    this.scheme = 'http',
    this.certSha256,
  });

  /// `https` als de camera HTTP uit heeft of doorstuurt naar HTTPS.
  final String scheme;

  /// Vingerafdruk van het eigen certificaat van de camera, bij de eerste
  /// koppeling vastgelegd; daarna accepteren we alleen dat certificaat.
  final String? certSha256;

  final String host;
  final String user;
  final String password;
  final String name;
  final int rtspPort;
  final String rtspMain;
  final String rtspSub;
}

/// De gebruikersnaam van het gastaccount op de camera.
const reolinkGuestUser = 'babywatch';

/// Hoe de HTTP-API van Reolink praat: een lijst commando's als JSON, met
/// een token na het inloggen. Zie de "Reolink Camera HTTP API".
class ReolinkApi {
  ReolinkApi(this.host, {http.Client? client, this.scheme = 'http'})
      : _client = client ?? http.Client();

  final String host;
  final String scheme;
  final http.Client _client;
  String? _token;

  Uri _uri(Map<String, String> q) =>
      Uri.parse('$scheme://$host/cgi-bin/api.cgi').replace(queryParameters: q);

  /// Voert één commando uit en geeft `value` terug. Gooit [ReolinkException]
  /// met de foutcode van de camera.
  Future<Map<String, dynamic>> call(String cmd, [Map<String, dynamic> param = const {}]) async {
    final q = {'cmd': cmd, 'token': ?_token};
    final res = await _client
        .post(_uri(q),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode([
              {'cmd': cmd, 'action': 0, 'param': param}
            ]))
        .timeout(const Duration(seconds: 8));
    final List<dynamic> body;
    try {
      body = jsonDecode(res.body) as List<dynamic>;
    } catch (_) {
      throw ReolinkException('De camera gaf een onverwacht antwoord (${res.statusCode}).');
    }
    final r = body.first as Map<String, dynamic>;
    if (r['code'] != 0) {
      final err = r['error'] as Map<String, dynamic>?;
      throw ReolinkException(
          '${err?['detail'] ?? 'fout'} bij $cmd', code: (err?['rspCode'] as num?)?.toInt());
    }
    return (r['value'] as Map<String, dynamic>?) ?? const {};
  }

  Future<void> login(String user, String password) async {
    try {
      final v = await call('Login', {
        'User': {'Version': '0', 'userName': user, 'password': password}
      });
      _token = (v['Token'] as Map<String, dynamic>)['name'] as String;
    } on ReolinkException catch (e) {
      // -7: verkeerd wachtwoord; -5 / -6: geen rechten.
      throw ReolinkException('Inloggen op de camera lukte niet. Klopt het wachtwoord?', code: e.code);
    }
  }

  Future<void> logout() async {
    if (_token == null) return;
    try {
      await call('Logout');
    } catch (_) {}
    _token = null;
  }
}

class ReolinkException implements Exception {
  ReolinkException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => message;
}

/// Een client die het zelfondertekende certificaat van een camera op het
/// thuisnetwerk accepteert (nieuwere Reolinks hebben alleen HTTPS aan).
///
/// Met [pin] alleen het certificaat met die SHA-256-vingerafdruk; zonder
/// [pin] elk certificaat, en [seen] hoort welke het was (eerste koppeling).
http.Client lanClient({Duration? timeout, String? pin, void Function(String sha256)? seen}) =>
    IOClient(HttpClient()
      ..connectionTimeout = timeout
      ..badCertificateCallback = (cert, _, _) {
        final fp = certFingerprint(cert.der);
        seen?.call(fp);
        return pin == null || pin == fp;
      });

String certFingerprint(List<int> der) => sha256.convert(der).toString();

/// Is er op dit adres een Reolink, en via welk protocol? De API antwoordt
/// zonder inlog met een JSON-fout (`"rspCode" : -6`, "please login first").
/// Geeft `http`, `https` of `null`.
Future<String?> reolinkScheme(String host,
    {http.Client? client, Duration timeout = const Duration(milliseconds: 1500)}) async {
  final c = client ?? lanClient(timeout: timeout);
  try {
    for (final scheme in ['http', 'https']) {
      for (final path in ['cgi-bin/api.cgi', 'api.cgi']) {
        try {
          final res = await c
              .post(Uri.parse('$scheme://$host/$path?cmd=GetDevInfo'),
                  headers: {'Content-Type': 'application/json'},
                  body: '[{"cmd":"GetDevInfo","action":0,"param":{}}]')
              .timeout(timeout);
          if (res.body.contains('rspCode') || res.body.contains('please login first')) return scheme;
        } on TimeoutException {
          // Niemand thuis op dit adres: de rest ook niet proberen.
          if (scheme == 'http' && path == 'cgi-bin/api.cgi') break;
        } catch (_) {}
      }
    }
    return null;
  } finally {
    if (client == null) c.close();
  }
}

Future<bool> isReolink(String host, {http.Client? client}) async =>
    await reolinkScheme(host, client: client) != null;

/// Zoekt Reolink-camera's op het thuisnetwerk: elk adres in het /24-netwerk
/// van deze telefoon, in groepjes, een paar seconden in totaal.
Future<List<String>> scanForReolink() async {
  final hosts = <String>{};
  try {
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in nic.addresses) {
        final ip = a.address;
        if (a.isLoopback || !isPrivateIp(ip)) continue;
        final prefix = ip.substring(0, ip.lastIndexOf('.'));
        for (var i = 1; i < 255; i++) {
          final h = '$prefix.$i';
          if (h != ip) hosts.add(h);
        }
      }
    }
  } catch (_) {
    return const [];
  }
  // Eerst alleen kijken wie poort 9000 (Reolink-media) open heeft; dat is
  // snel. Daarna die adressen bevestigen via de API.
  const quick = Duration(milliseconds: 800);
  final list = hosts.toList();
  final open = <String>[];
  for (var i = 0; i < list.length; i += 128) {
    final batch = list.sublist(i, min(i + 128, list.length));
    final ok = await Future.wait(batch.map((h) => _portOpen(h, 9000, quick)));
    for (var j = 0; j < batch.length; j++) {
      if (ok[j]) open.add(batch[j]);
    }
  }
  final client = lanClient(timeout: const Duration(seconds: 2));
  try {
    final api = await Future.wait(open.map((h) => reolinkScheme(h, client: client)));
    // Poort 9000 alleen is niet genoeg (ook Portainer en zo gebruiken hem).
    return [for (var j = 0; j < open.length; j++) if (api[j] != null) open[j]];
  } finally {
    client.close();
  }
}

/// Staat [port] open? Poort 9000 is de Reolink-mediapoort (Baichuan).
Future<bool> _portOpen(String host, int port, Duration timeout) async {
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

bool isPrivateIp(String ip) {
  if (ip.startsWith('10.') || ip.startsWith('192.168.')) return true;
  final m = RegExp(r'^172\.(\d+)\.').firstMatch(ip);
  final second = int.tryParse(m?.group(1) ?? '');
  return second != null && second >= 16 && second <= 31;
}

String _randomPassword() {
  // Reolink staat letters en cijfers altijd toe; 20 tekens is ruim.
  const chars = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final rnd = Random.secure();
  return List.generate(20, (_) => chars[rnd.nextInt(chars.length)]).join();
}

/// Maakt met het beheerderswachtwoord (dat niet bewaard wordt) een
/// gastaccount `babywatch` op de camera dat alleen kan kijken, en zet HTTP
/// en RTSP aan als dat nodig is. Bestaat het account al, dan krijgt het een
/// nieuw wachtwoord.
Future<ReolinkGuest> createReolinkGuest(String host, String adminUser, String adminPassword,
    {http.Client? client}) async {
  String? fingerprint;
  client ??= lanClient(seen: (fp) => fingerprint = fp);
  final scheme = await reolinkScheme(host, client: client);
  if (scheme == null) {
    throw ReolinkException('De camera heeft HTTP en HTTPS uit. Zet in de Reolink-app onder '
        'Instellingen > Netwerk > Geavanceerd > Poortinstellingen HTTPS aan en probeer het opnieuw.');
  }
  final api = ReolinkApi(host, client: client, scheme: scheme);
  await api.login(adminUser, adminPassword);
  try {
    var name = 'Reolink';
    try {
      final info = (await api.call('GetDevInfo'))['DevInfo'] as Map<String, dynamic>?;
      name = (info?['name'] as String?)?.trim().isNotEmpty == true
          ? info!['name'] as String
          : (info?['model'] as String?) ?? name;
    } catch (_) {}

    // Het horloge en de telefoon praten HTTP en RTSP met de camera.
    var rtspPort = 554;
    try {
      final net = (await api.call('GetNetPort'))['NetPort'] as Map<String, dynamic>? ?? {};
      rtspPort = (net['rtspPort'] as num?)?.toInt() ?? 554;
      if (net['rtspEnable'] == 0 || net['httpEnable'] == 0) {
        await api.call('SetNetPort', {
          'NetPort': {...net, 'rtspEnable': 1, 'httpEnable': 1}
        });
      }
    } catch (_) {
      // Oudere camera's kennen deze instelling niet; daar staat alles aan.
    }

    var rtspMain = 'Preview_01_main';
    try {
      final enc = (await api.call('GetEnc', {'channel': 0}))['Enc'] as Map<String, dynamic>?;
      final vType = (enc?['mainStream'] as Map<String, dynamic>?)?['vType'] as String?;
      if (vType == 'h264' || vType == 'h265') rtspMain = '${vType}Preview_01_main';
    } catch (_) {}

    final password = _randomPassword();
    var exists = false;
    try {
      final users = (await api.call('GetUser'))['User'] as List<dynamic>? ?? const [];
      exists = users.any((u) => (u as Map<String, dynamic>)['userName'] == reolinkGuestUser);
    } catch (_) {}
    if (exists) {
      await api.call('DelUser', {
        'User': {'userName': reolinkGuestUser}
      });
    }
    try {
      await api.call('AddUser', {
        'User': {'userName': reolinkGuestUser, 'password': password, 'level': 'guest'}
      });
    } on ReolinkException catch (e) {
      throw ReolinkException('Kon geen gastaccount op de camera maken: $e', code: e.code);
    }

    final guest = ReolinkGuest(
      host: host,
      user: reolinkGuestUser,
      password: password,
      name: name,
      rtspPort: rtspPort,
      rtspMain: rtspMain,
      scheme: scheme,
      certSha256: scheme == 'https' ? fingerprint : null,
    );
    // Controleren dat het gastaccount echt beeld krijgt.
    await reolinkSnapshot(guest.host, guest.user, guest.password,
        scheme: scheme, client: client);
    return guest;
  } finally {
    await api.logout();
  }
}

/// Het snapshot-adres met de inlog erin (zo kunnen ook het horloge en de
/// telefoondienst het ophalen zonder sessie).
Uri reolinkSnapUri(String host, String user, String password, {String scheme = 'http'}) =>
    Uri.parse('$scheme://$host/cgi-bin/api.cgi').replace(queryParameters: {
      'cmd': 'Snap',
      'channel': '0',
      'rs': 'babywatch',
      'user': user,
      'password': password,
    });

Future<Uint8List> reolinkSnapshot(String host, String user, String password,
    {String scheme = 'http', String? pin, http.Client? client}) async {
  final c = client ?? lanClient(pin: pin);
  try {
    final res = await c
        .get(reolinkSnapUri(host, user, password, scheme: scheme))
        .timeout(const Duration(seconds: 6));
    final type = res.headers['content-type'] ?? '';
    if (res.statusCode != 200 || !type.startsWith('image/')) {
      throw ReolinkException('De camera gaf geen beeld (${res.statusCode}).');
    }
    return res.bodyBytes;
  } finally {
    if (client == null) c.close();
  }
}

/// Een fout als zin voor op het scherm, nooit een ruwe exception.
String friendlyCameraError(Object e) => switch (e) {
      ReolinkException(:final message) => message,
      HandshakeException() || TlsException() =>
        'De beveiligde verbinding met de camera lukte niet. Het certificaat van de camera '
            'is veranderd of wordt niet herkend. Koppel de camera opnieuw.',
      TimeoutException() => 'De camera reageert niet. Staat je telefoon op het thuiswifi?',
      SocketException() => 'De camera is niet bereikbaar. Staat je telefoon op het thuiswifi?',
      http.ClientException() => 'De verbinding met de camera viel weg. Probeer het opnieuw.',
      FormatException() => 'De camera gaf een onverwacht antwoord.',
      _ => '$e',
    };
