import 'dart:io';

import 'package:flutter/services.dart';

import '../camera/cameras.dart';
import 'settings.dart';

/// Stuurt de koppeling naar het Galaxy Watch-horloge via de Wear Data Layer.
/// Alleen op Android; op iPhone is er (nog) geen horloge-app.
class WearSync {
  static const _channel = MethodChannel('babywatch/wear');

  /// `watchConfig` is de gezinsconfig met het node-ID van deze telefoon als
  /// peer: het horloge heeft een eigen lokale store en synct daarmee.
  static Future<bool> send(Map<String, Object?> args) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('sendConfig', args) ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Het horloge wil syncen en vraagt de telefoon om bereikbaar te zijn.
  static void onWake(void Function() wake) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'wake') wake();
    });
  }

  /// Seintje naar het horloge: er is nieuwe data, kom even syncen. Het
  /// horloge houdt zijn eigen verbinding niet open om batterij te sparen.
  static Future<void> nudge() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('nudgeWatch');
    } on PlatformException {
      // Geen horloge: niets te doen.
    } on MissingPluginException {
      // Geen platformkanaal (tests).
    }
  }

  /// Alles wat het horloge krijgt. De telefoon onthoudt een vingerafdruk
  /// hiervan en stuurt opnieuw zodra iets verandert (camera, HA, peers).
  static Future<Map<String, Object?>> args(Settings s, String watchConfig, CameraSource? cam) async => {
        'config': watchConfig,
        'secret': s.agentSecret,
        'birthMs': s.birthMs,
        // Voor de camera-achtergrond van de watchface (ontwerp C).
        ...await _cameraArgs(s, cam),
      };

  /// De hoofdcamera voor de telefoondienst en het horloge: een JPEG-adres,
  /// een direct live-adres (Reolink) en, als dit toestel Home Assistant
  /// heeft, HA voor huilen en voor live beeld van een HA-camera.
  static Future<Map<String, Object?>> _cameraArgs(Settings s, CameraSource? cam) async {
    final ha = s.haLink;
    final crop = cam?.spec.crop;
    return {
      'snapUrl': cam == null ? null : await _resolveLocal(cam.snapUrl),
      'snapAuth': cam?.snapAuth,
      'snapPin': cam?.snapPin,
      'liveUrl': cam?.liveUrl,
      'haUrl': ha == null ? null : await _resolveLocal(ha.url),
      'haToken': ha?.token,
      'cameraEntity': cam?.spec.kind == CameraKind.homeAssistant ? cam?.spec.entity : null,
      'cryEntity': cam?.spec.cryEntity,
      'crop': crop == null ? [0, 0, 1, 1] : [crop.x, crop.y, crop.width, crop.height],
    };
  }

  /// Camera-instellingen voor de telefoon zelf: die luistert naar beweging
  /// en huilen en stuurt dan vaker een beeld naar het horloge.
  static Future<void> camera(Settings s, CameraSource? cam) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('cameraConfig', await _cameraArgs(s, cam));
    } on PlatformException {
      // Dan alleen de gewone verversing elke 5 minuten.
    } on MissingPluginException {
      // idem
    }
  }

  /// De camera meldt huilen (of dat het stopte): melding op de telefoon,
  /// trillen op het horloge en een paar minuten vaker beeld.
  static Future<void> cry(bool crying) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('cry', {'crying': crying});
    } on PlatformException {
      // Dan alleen het rode randje in de app.
    } on MissingPluginException {
      // idem
    }
  }

  /// Houdt de p2p-node ook op de achtergrond in leven (Android-dienst met
  /// een stille melding), zodat het horloge altijd kan syncen.
  /// Start het hele proces opnieuw; alleen als de opslag vastzit.
  static Future<void> restartProcess({required bool reopen}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('restartProcess', {'reopen': reopen});
    } catch (_) {}
  }

  /// Wist alle app-data op dit toestel en stopt de app (alleen Android; elders
  /// false, dan wist [Settings.wipeEverything] zelf).
  static Future<bool> wipeEverything() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('wipeEverything') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> keepSyncing() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('keepSyncing');
    } on PlatformException {
      // Geen ramp: dan synct het alleen als de app open is.
    } on MissingPluginException {
      // idem
    }
  }

  /// Verbonden horloges en die waarop Babywatch al staat. Leeg buiten Android
  /// of als Wear OS niet op de telefoon staat.
  static Future<WatchStatus> status() async {
    if (!Platform.isAndroid) return const WatchStatus([], []);
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('watchStatus');
      List<String> names(String k) => ((m?[k] as List?) ?? []).cast<String>();
      final reports = ((m?['reports'] as List?) ?? [])
          .map((r) => WatchReport.fromMap(Map<String, dynamic>.from(r as Map)))
          .where((r) => r.nodeId.isNotEmpty)
          .toList()
        ..sort((a, b) => b.at.compareTo(a.at));
      return WatchStatus(names('watches'), names('installed'), reports);
    } on PlatformException {
      return const WatchStatus([], []);
    } on MissingPluginException {
      return const WatchStatus([], []);
    }
  }
}

/// Het horloge kan `.local`-namen (mDNS) niet opzoeken: stuur het IP-adres
/// dat de telefoon ervoor vindt.
Future<String?> _resolveLocal(String? url) async {
  if (url == null) return null;
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.host.endsWith('.local')) return url;
  try {
    final addrs = await InternetAddress.lookup(uri.host, type: InternetAddressType.IPv4)
        .timeout(const Duration(seconds: 3));
    if (addrs.isEmpty) return url;
    return uri.replace(host: addrs.first.address).toString().replaceAll(RegExp(r'/+$'), '');
  } catch (_) {
    return url;
  }
}

class WatchStatus {
  const WatchStatus(this.watches, this.installed, [this.reports = const []]);
  final List<String> watches;
  final List<String> installed;

  /// Wat de horloges zelf over hun sync melden, nieuwste eerst.
  final List<WatchReport> reports;

  WatchReport? get report => reports.firstOrNull;
}

/// De sync zoals het horloge die ziet: zijn node-ID, of hij live met de
/// telefoon verbonden is, en wanneer de laatste sync lukte.
class WatchReport {
  const WatchReport({
    required this.nodeId,
    required this.live,
    required this.lastSyncedAt,
    required this.error,
    required this.at,
    this.wakes = false,
  });

  factory WatchReport.fromMap(Map<String, dynamic> m) => WatchReport(
        nodeId: m['nodeId'] as String? ?? '',
        live: m['live'] as bool? ?? false,
        lastSyncedAt: (m['lastSyncedAt'] as num?)?.toInt() ?? 0,
        error: m['error'] as String? ?? '',
        at: (m['at'] as num?)?.toInt() ?? 0,
        wakes: m['wakes'] as bool? ?? false,
      );

  /// Wekt het horloge de telefoon voor het synct? Oudere versies niet: dan
  /// moet de telefoon altijd bereikbaar blijven.
  final bool wakes;

  final String nodeId;
  final bool live;
  final int lastSyncedAt;
  final String error;

  /// Wanneer het horloge dit meldde.
  final int at;
}
