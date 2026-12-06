import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'reolink.dart';

/// Een IP-camera op het thuisnetwerk, gevonden via ONVIF of als Reolink.
class NetworkCamera {
  const NetworkCamera({required this.host, this.name, this.maker, this.onvif, this.reolink = false});

  /// IP-adres (zonder poort).
  final String host;

  /// Naam en merk zoals de camera ze via ONVIF noemt.
  final String? name;
  final String? maker;

  /// ONVIF-adres van de camera (`http://ip/onvif/device_service`), als hij
  /// ONVIF spreekt.
  final String? onvif;

  /// Een Reolink: dan maakt Babywatch zelf een gastaccount aan.
  final bool reolink;

  String get label => name ?? (reolink ? 'Reolink-camera' : (maker != null ? '$maker-camera' : 'Camera'));

  NetworkCamera merge(NetworkCamera o) => NetworkCamera(
        host: host,
        name: name ?? o.name,
        maker: maker ?? o.maker,
        onvif: onvif ?? o.onvif,
        reolink: reolink || o.reolink,
      );
}

/// Zoekt camera's op het netwerk: ONVIF WS-Discovery (de standaard die de
/// meeste IP-camera's spreken) en, omdat ONVIF op nieuwere Reolinks
/// standaard uit staat, ook een snelle scan naar de Reolink-API.
Future<List<NetworkCamera>> discoverCameras() async {
  final results = await Future.wait([
    discoverOnvif().catchError((_) => <NetworkCamera>[]),
    scanForReolink()
        .then((hosts) => [for (final h in hosts) NetworkCamera(host: h, reolink: true)])
        .catchError((_) => <NetworkCamera>[]),
  ]);
  final byHost = <String, NetworkCamera>{};
  for (final c in results.expand((r) => r)) {
    byHost[c.host] = byHost[c.host]?.merge(c) ?? c;
  }
  return byHost.values.toList()..sort((a, b) => a.label.compareTo(b.label));
}

/// ONVIF WS-Discovery: een Probe naar 239.255.255.250:3702; camera's
/// antwoorden rechtstreeks met hun adres en een paar "scopes" (naam, merk).
Future<List<NetworkCamera>> discoverOnvif({Duration timeout = const Duration(seconds: 3)}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final found = <String, NetworkCamera>{};
  final done = Completer<void>();
  final sub = socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final dg = socket.receive();
    if (dg == null) return;
    final cam = parseProbeMatch(utf8.decode(dg.data, allowMalformed: true), dg.address.address);
    if (cam != null) found[cam.host] = cam;
  });
  final probe = utf8.encode(_probe());
  // Twee keer: UDP-multicast raakt wel eens een pakketje kwijt.
  for (var i = 0; i < 2; i++) {
    socket.send(probe, InternetAddress('239.255.255.250'), 3702);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
  Timer(timeout, () => done.complete());
  await done.future;
  await sub.cancel();
  socket.close();
  return found.values.toList();
}

String _probe() {
  final r = Random.secure();
  String hex(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  final id = '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
  return '<?xml version="1.0" encoding="UTF-8"?>'
      '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" '
      'xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" '
      'xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" '
      'xmlns:dn="http://www.onvif.org/ver10/network/wsdl">'
      '<e:Header><w:MessageID>uuid:$id</w:MessageID>'
      '<w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>'
      '<w:Action e:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action>'
      '</e:Header><e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body>'
      '</e:Envelope>';
}

/// Leest een ProbeMatch: het ONVIF-adres en de naam en het merk uit de scopes.
NetworkCamera? parseProbeMatch(String xml, String from) {
  if (!xml.contains('ProbeMatch')) return null;
  String? tag(String name) =>
      RegExp('<[^>]*:?$name[^>]*>([^<]*)<').firstMatch(xml)?.group(1)?.trim();
  final xaddrs = tag('XAddrs')?.split(RegExp(r'\s+')) ?? const [];
  // Liefst het IPv4-adres waar het antwoord vandaan kwam.
  final xaddr = xaddrs.firstWhere((a) => a.contains(from), orElse: () => xaddrs.firstOrNull ?? '');
  final host = Uri.tryParse(xaddr)?.host;
  final scopes = (tag('Scopes') ?? '').split(RegExp(r'\s+'));
  String? scope(String key) {
    for (final s in scopes) {
      final i = s.indexOf('onvif://www.onvif.org/$key/');
      if (i >= 0) {
        final v = Uri.decodeComponent(s.substring(i + 'onvif://www.onvif.org/$key/'.length));
        if (v.isNotEmpty) return v.replaceAll('_', ' ');
      }
    }
    return null;
  }

  final name = scope('name');
  final hardware = scope('hardware');
  final maker = scope('mfr') ?? scope('manufacturer');
  final all = '$name $hardware $maker'.toLowerCase();
  return NetworkCamera(
    host: (host == null || host.isEmpty) ? from : host,
    name: name,
    maker: maker ?? (all.contains('reolink') ? 'Reolink' : null),
    onvif: xaddr.isEmpty ? null : xaddr,
    reolink: all.contains('reolink'),
  );
}
