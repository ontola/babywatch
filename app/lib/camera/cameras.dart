import 'dart:typed_data';

import 'package:video_player/video_player.dart';

import 'crop.dart';
import 'ha_camera.dart';
import 'ha_connect.dart';
import 'reolink.dart';

/// Waar het beeld vandaan komt.
enum CameraKind { reolink, homeAssistant }

/// Een camera van het gezin. Staat als entry in het log van de drive, zodat
/// elk toestel van het gezin hem kent:
///
/// - Reolink direct: adres en een gastaccount dat alleen kan kijken. Nieuwe
///   toestellen kunnen meteen kijken.
/// - Home Assistant: alleen de entity-id. Het HA-adres en -token blijven op
///   het toestel zelf (een HA-token geeft toegang tot het hele huis).
class CameraSpec {
  const CameraSpec({
    this.id,
    required this.name,
    required this.kind,
    this.host,
    this.user,
    this.password,
    this.rtspPort = 554,
    this.rtspMain,
    this.rtspSub,
    this.scheme = 'http',
    this.certSha256,
    this.entity,
    this.cryEntity,
    this.crop = CropRect.full,
    this.mainAt = 0,
  });

  /// Id van de log-entry, `null` voor een nieuwe.
  final String? id;
  final String name;
  final CameraKind kind;

  // Reolink
  final String? host;
  final String? user;
  final String? password;
  final int rtspPort;
  final String? rtspMain;
  final String? rtspSub;

  /// `http` of `https`, en bij https de vingerafdruk van het
  /// zelfondertekende certificaat van de camera (vastgelegd bij koppelen).
  final String scheme;
  final String? certSha256;

  // Home Assistant: de camera, en de huilsensor (ook voor een Reolink-camera
  // die ook in HA hangt; alleen bruikbaar op toestellen met HA).
  final String? entity;
  final String? cryEntity;

  final CropRect crop;

  /// Wanneer hij hoofdcamera werd; de hoogste wint.
  final int mainAt;

  /// Vaste sleutel, zodat twee toestellen die dezelfde camera toevoegen één
  /// entry maken.
  String get key => switch (kind) {
        CameraKind.reolink => 'reolink-${host ?? ''}',
        CameraKind.homeAssistant => 'ha-${entity ?? ''}',
      }.replaceAll(RegExp('[^a-zA-Z0-9-]'), '-');

  String get kindLabel => switch (kind) {
        CameraKind.reolink => 'Reolink',
        CameraKind.homeAssistant => 'Home Assistant',
      };

  static const entryKind = 'camera';

  Map<String, Object?> toFields() => {
        'kind': entryKind,
        't': name,
        'src': kind == CameraKind.reolink ? 'reolink' : 'ha',
        'host': host,
        'user': user,
        'pass': password,
        'rtspPort': rtspPort,
        'rtspMain': rtspMain,
        'rtspSub': rtspSub,
        'scheme': scheme,
        'cert': certSha256,
        'entity': entity,
        'cry': cryEntity,
        'cropX': crop.x,
        'cropY': crop.y,
        'cropW': crop.width,
        'cropH': crop.height,
        'mainAt': mainAt,
      };

  static CameraSpec? fromFields(Map<String, Object?> f) {
    if (f['kind'] != entryKind) return null;
    final kind = switch (f['src']) {
      'reolink' => CameraKind.reolink,
      'ha' => CameraKind.homeAssistant,
      _ => null,
    };
    if (kind == null) return null;
    double d(String k, double fallback) => (f[k] as num?)?.toDouble() ?? fallback;
    String? s(String k) => (f[k] is String && (f[k] as String).isNotEmpty) ? f[k] as String : null;
    final spec = CameraSpec(
      id: f['id'] as String?,
      name: s('t') ?? 'Camera',
      kind: kind,
      host: s('host'),
      user: s('user'),
      password: s('pass'),
      rtspPort: (f['rtspPort'] as num?)?.toInt() ?? 554,
      rtspMain: s('rtspMain'),
      rtspSub: s('rtspSub'),
      scheme: s('scheme') ?? 'http',
      certSha256: s('cert'),
      entity: s('entity'),
      cryEntity: s('cry'),
      crop: CropRect(d('cropX', 0), d('cropY', 0), d('cropW', 1), d('cropH', 1)),
      mainAt: (f['mainAt'] as num?)?.toInt() ?? 0,
    );
    final complete = kind == CameraKind.reolink
        ? spec.host != null && spec.user != null && spec.password != null
        : spec.entity != null;
    return complete ? spec : null;
  }

  CameraSpec copyWith({String? id, String? name, CropRect? crop, int? mainAt, String? cryEntity}) => CameraSpec(
        id: id ?? this.id,
        name: name ?? this.name,
        kind: kind,
        host: host,
        user: user,
        password: password,
        rtspPort: rtspPort,
        rtspMain: rtspMain,
        rtspSub: rtspSub,
        scheme: scheme,
        certSha256: certSha256,
        entity: entity,
        cryEntity: cryEntity ?? this.cryEntity,
        crop: crop ?? this.crop,
        mainAt: mainAt ?? this.mainAt,
      );
}

/// Home Assistant op dit toestel (adres en token, nooit gedeeld).
class HaLink {
  const HaLink(this.url, this.token);
  final String url;
  final String token;
}

/// Beeld, live stream en huilen van één camera, wat de bron ook is.
abstract class CameraSource {
  CameraSpec get spec;

  /// Verandert als de verbinding verandert (ander adres of wachtwoord).
  String get key;

  Future<Uint8List> snapshot();

  /// Adres voor live beeld en geluid, met de vorm als die vaststaat.
  Future<(Uri, VideoFormat?)> live();

  /// Huilt de baby nu? `null` als dit toestel het niet kan zien.
  Future<bool?> crying();

  /// Wanneer er gehuild werd sinds [fromMs]; `null` als dat niet op te vragen is.
  Future<List<(int, int)>?> cryPeriods(int fromMs);

  /// Voor de telefoondienst en het horloge: een JPEG-adres, eventueel met
  /// een Authorization-header, en een direct live-adres (alleen Reolink).
  String get snapUrl;
  String? get snapAuth;

  /// SHA-256 van het certificaat dat [snapUrl] (https) mag hebben.
  String? get snapPin => null;
  String? get liveUrl;
}

/// De bron voor [spec] op dit toestel, of `null` als dit toestel hem nog niet
/// kan bereiken (een HA-camera zonder HA-koppeling hier).
CameraSource? sourceFor(CameraSpec spec, HaLink? ha) => switch (spec.kind) {
      CameraKind.reolink => ReolinkSource(spec, ha),
      CameraKind.homeAssistant => ha == null ? null : HaSource(spec, ha),
    };

mixin _HaCry on CameraSource {
  HaLink? get ha;

  @override
  Future<bool?> crying() async {
    final h = ha;
    final e = spec.cryEntity;
    if (h == null || e == null) return null;
    return isCrying(h.url, h.token, e);
  }

  @override
  Future<List<(int, int)>?> cryPeriods(int fromMs) async {
    final h = ha;
    final e = spec.cryEntity;
    if (h == null || e == null) return null;
    return onPeriods(h.url, h.token, e, fromMs);
  }
}

class HaSource extends CameraSource with _HaCry {
  HaSource(this.spec, HaLink this.ha)
      : _cam = HaCamera(baseUrl: ha.url, token: ha.token, entity: spec.entity!);

  @override
  final CameraSpec spec;
  @override
  final HaLink? ha;
  final HaCamera _cam;

  @override
  String get key => 'ha|${ha!.url}|${spec.entity}|${ha!.token.hashCode}';

  @override
  Future<Uint8List> snapshot() => _cam.snapshot();

  @override
  Future<(Uri, VideoFormat?)> live() async => (await _cam.liveUri(), VideoFormat.hls);

  @override
  String get snapUrl => _cam.snapshotUri.toString();
  @override
  String? get snapAuth => 'Bearer ${ha!.token}';
  @override
  String? get liveUrl => null;
}

class ReolinkSource extends CameraSource with _HaCry {
  ReolinkSource(this.spec, this.ha);

  @override
  final CameraSpec spec;
  @override
  final HaLink? ha;

  @override
  String get key => 'reolink|${spec.host}|${spec.password.hashCode}';

  @override
  Future<Uint8List> snapshot() => reolinkSnapshot(spec.host!, spec.user!, spec.password!,
      scheme: spec.scheme, pin: spec.certSha256);

  Uri rtsp(String path) => Uri.parse('rtsp://${Uri.encodeComponent(spec.user!)}:'
      '${Uri.encodeComponent(spec.password!)}@${spec.host}:${spec.rtspPort}/$path');

  @override
  Future<(Uri, VideoFormat?)> live() async => (rtsp(spec.rtspMain ?? 'Preview_01_main'), null);

  @override
  String get snapUrl =>
      reolinkSnapUri(spec.host!, spec.user!, spec.password!, scheme: spec.scheme).toString();
  @override
  String? get snapAuth => null;
  @override
  String? get snapPin => spec.certSha256;

  /// Het horloge krijgt de lichtere substream.
  @override
  String? get liveUrl => rtsp(spec.rtspSub ?? 'Preview_01_sub').toString();
}
