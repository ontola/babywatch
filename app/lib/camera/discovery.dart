import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'reolink.dart';

/// Een IP-camera op het thuisnetwerk, gevonden via ONVIF of als Reolink.
class NetworkCamera {
  const NetworkCamera({required this.host, this.name, this.model, this.maker, this.onvif, this.reolink = false});

  /// IP-adres (zonder poort).
  final String host;

  /// Naam en merk zoals de camera ze via ONVIF noemt.
  final String? name;
  final String? model;
  final String? maker;

  /// ONVIF-adres van de camera (`http://ip/onvif/device_service`), als hij
  /// ONVIF spreekt.
  final String? onvif;

  /// Een Reolink: dan maakt Babywatch zelf een gastaccount aan.
  final bool reolink;

  String get label {
    final brand = maker ?? (reolink ? 'Reolink' : null);
    final m = model == null ? null : (brand != null && !model!.contains(brand) ? '$brand $model' : model);
    if (name != null && m != null && name != model) return '$name ($m)';
    return name ?? m ?? (brand != null ? '$brand-camera' : 'Camera');
  }

  /// Een binnencamera (zoals de Reolink E1), dus waarschijnlijk de babycamera.
  bool get indoor {
    final m = '${model ?? ''} ${name ?? ''}'.toLowerCase();
    return RegExp(r'\be1\b|baby|indoor|binnen|kinder|nursery|kamer').hasMatch(m) || m.startsWith('e1');
  }

  NetworkCamera merge(NetworkCamera o) => NetworkCamera(
        host: host,
        name: name ?? o.name,
        model: model ?? o.model,
        maker: maker ?? o.maker,
        onvif: onvif ?? o.onvif,
        reolink: reolink || o.reolink,
      );
}

/// Zoekt camera's op het netwerk, op drie manieren tegelijk: ONVIF
/// WS-Discovery (de standaard die de meeste IP-camera's spreken), Reolink's
/// eigen UDP-broadcast (zoals de Reolink-app), en een scan van het subnet
/// naar de Reolink-API en de Reolink-mediapoort 9000.
Future<List<NetworkCamera>> discoverCameras() async {
  final results = await Future.wait([
    discoverOnvif().catchError((_) => <NetworkCamera>[]),
    discoverReolinkUdp().catchError((_) => <NetworkCamera>[]),
    scanForReolink()
        .then((hosts) => [for (final h in hosts) NetworkCamera(host: h, reolink: true)])
        .catchError((_) => <NetworkCamera>[]),
  ]);
  final byHost = <String, NetworkCamera>{};
  for (final c in results.expand((r) => r)) {
    byHost[c.host] = byHost[c.host]?.merge(c) ?? c;
  }
  // Binnencamera's eerst: dat is meestal de babycamera.
  return byHost.values.toList()
    ..sort((a, b) => a.indoor != b.indoor ? (a.indoor ? -1 : 1) : a.label.compareTo(b.label));
}

/// ONVIF WS-Discovery: een Probe naar 239.255.255.250:3702; camera's
/// antwoorden rechtstreeks met hun adres en een paar "scopes" (naam, merk).
Future<List<NetworkCamera>> discoverOnvif({Duration timeout = const Duration(seconds: 3)}) async {
  // Per LAN-adres een eigen socket: zo gaat de multicast via de wifi en niet
  // via mobiele data of een VPN. Antwoorden komen unicast terug.
  final locals = <InternetAddress>[];
  try {
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in nic.addresses) {
        if (!a.isLoopback && isPrivateIp(a.address)) locals.add(a);
      }
    }
  } catch (_) {}
  if (locals.isEmpty) locals.add(InternetAddress.anyIPv4);
  final found = <String, NetworkCamera>{};
  final sockets = <RawDatagramSocket>[];
  for (final local in locals) {
    try {
      final socket = await RawDatagramSocket.bind(local, 0);
      sockets.add(socket);
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null) return;
        final cam = parseProbeMatch(utf8.decode(dg.data, allowMalformed: true), dg.address.address);
        if (cam != null) found[cam.host] = cam;
      });
    } catch (_) {}
  }
  // Twee keer: UDP-multicast raakt wel eens een pakketje kwijt.
  for (var i = 0; i < 2; i++) {
    for (final socket in sockets) {
      try {
        socket.send(utf8.encode(_probe()), InternetAddress('239.255.255.250'), 3702);
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
  await Future<void>.delayed(timeout);
  for (final s in sockets) {
    s.close();
  }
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
    model: hardware,
    maker: maker ?? (all.contains('reolink') ? 'Reolink' : null),
    onvif: xaddr.isEmpty ? null : xaddr,
    reolink: all.contains('reolink'),
  );
}

// ── Reolink's eigen UDP-discovery ──
//
// De Reolink-app vindt camera's met een "C2D_S"-bericht naar UDP-poort 2015
// (broadcast); elke Reolink antwoordt met D2C_S_R. Het bericht is XML,
// ge-XOR'd met een vaste sleutel en voorzien van een CRC, zoals reolink_aio
// en neolink het doen.

const _udpKey = [
  0x1f2d3c4b, 0x5a6c7f8d, 0x38172e4b, 0x8271635a,
  0x863f1a2b, 0xa5c6f7d8, 0x8371e1b4, 0x17f2d3a5,
];
const _udpMagic = [0x3a, 0xcf, 0x87, 0x2a];

List<int> _udpXor(List<int> buf, int offset) {
  final key = <int>[];
  for (final k in _udpKey) {
    final s = (k + offset) & 0xffffffff;
    key.addAll([s & 0xff, (s >> 8) & 0xff, (s >> 16) & 0xff, (s >> 24) & 0xff]);
  }
  return [for (var i = 0; i < buf.length; i++) buf[i] ^ key[i % key.length]];
}

List<int> _crc(List<int> data) {
  var crc = 0;
  for (final b in data) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return [crc & 0xff, (crc >> 8) & 0xff, (crc >> 16) & 0xff, (crc >> 24) & 0xff];
}

List<int> _le32(int v) => [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];

/// Het C2D_S-bericht ("wie ben jij?") met ons UDP-poortnummer.
List<int> reolinkUdpProbe(int localPort, int transId) {
  final body = '\n<P2P>\n<C2D_S>\n<to>\n<port>$localPort</port>\n</to>\n</C2D_S>\n</P2P>\n';
  final payload = _udpXor(utf8.encode(body), transId);
  return [..._udpMagic, ..._le32(payload.length), 1, 0, 0, 0, ..._le32(transId), ..._crc(payload), ...payload];
}

/// Een antwoord van een Reolink als XML, of `null` als het geen geldig
/// Reolink-bericht is.
String? parseReolinkUdp(List<int> data) {
  if (data.length < 20) return null;
  for (var i = 0; i < 4; i++) {
    if (data[i] != _udpMagic[i]) return null;
  }
  int le(int at) => data[at] | (data[at + 1] << 8) | (data[at + 2] << 16) | (data[at + 3] << 24);
  final len = le(4);
  final id = le(12);
  if (data.length < 20 + len) return null;
  final payload = data.sublist(20, 20 + len);
  final crc = _crc(payload);
  for (var i = 0; i < 4; i++) {
    if (crc[i] != data[16 + i]) return null;
  }
  final xml = utf8.decode(_udpXor(payload, id), allowMalformed: true);
  return xml.contains('<P2P>') ? xml : null;
}

/// Stuurt C2D_S als broadcast naar poort 2015 en verzamelt wie antwoordt.
Future<List<NetworkCamera>> discoverReolinkUdp({Duration timeout = const Duration(seconds: 3)}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
    ..broadcastEnabled = true;
  final found = <String, NetworkCamera>{};
  final sub = socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    final dg = socket.receive();
    if (dg == null) return;
    final xml = parseReolinkUdp(dg.data);
    if (xml == null) return;
    final host = dg.address.address;
    found[host] = NetworkCamera(host: host, maker: 'Reolink', reolink: true);
  });
  final targets = <InternetAddress>{InternetAddress('255.255.255.255')};
  try {
    for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in nic.addresses) {
        if (a.isLoopback) continue;
        targets.add(InternetAddress('${a.address.substring(0, a.address.lastIndexOf('.'))}.255'));
      }
    }
  } catch (_) {}
  final r = Random.secure();
  for (var i = 0; i < 3; i++) {
    for (final t in targets) {
      try {
        socket.send(reolinkUdpProbe(socket.port, 1000 + r.nextInt(999000)), t, 2015);
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  await Future<void>.delayed(timeout);
  await sub.cancel();
  socket.close();
  return found.values.toList();
}
