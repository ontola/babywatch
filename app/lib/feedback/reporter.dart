import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Het adres van ons project op onze eigen GlitchTip-server, die het protocol
/// van Sentry spreekt. Geen geheim: je kunt er alleen meldingen heen sturen,
/// niets lezen. Leeg (`--dart-define=MOBILE_SENTRY_DSN=`) zet foutmeldingen en
/// feedback uit.
const _dsn = String.fromEnvironment(
  'MOBILE_SENTRY_DSN',
  defaultValue: 'https://c895a296372644e784a24e2ee42c1ddb@monitor.ontola.io/6',
);

/// Wat er behalve de melding zelf meegaat. Dit is alles; het feedbackscherm
/// toont precies deze regels.
class ReportContext {
  const ReportContext({
    required this.version,
    required this.build,
    required this.platform,
    this.environment = 'debug',
  });

  final String version;
  final String build;
  final String platform;
  final String environment;

  String get platformLabel => switch (platform) {
        'android' => 'Android',
        'ios' => 'iOS',
        'macos' => 'macOS',
        _ => platform,
      };

  String get versionLabel => '$version ($build)${environment == 'debug' ? ', testversie' : ''}';

  static Future<ReportContext> load() async {
    var version = 'onbekend', build = '0';
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.version;
      build = info.buildNumber;
    } catch (_) {}
    return ReportContext(
      version: version,
      build: build,
      platform: Platform.operatingSystem,
      environment: kReleaseMode ? 'production' : 'debug',
    );
  }
}

/// Stuurt fouten en feedback naar GlitchTip, zonder Sentry-SDK: die verzamelt uit
/// zichzelf meer dan we willen (toestel, logregels, schermen).
///
/// Fouten gaan alleen weg als de gebruiker dat aanzette, en dan zonder de
/// fouttekst: daarin kunnen namen, adressen of camera-URL's staan. Alleen het
/// soort fout en de plek in onze code gaan mee.
class Reporter {
  Reporter({this.dsn = _dsn, Future<int> Function(Uri, String, String)? post}) : _post = post ?? _httpPost;

  static final instance = Reporter();

  static const _key = 'crashReports';
  static const _maxPerRun = 10;

  final String dsn;
  final Future<int> Function(Uri endpoint, String key, String body) _post;

  bool _crashReports = false;
  Future<ReportContext>? _context;
  final _seen = <String>{};

  /// De laatste verstuurde fout sinds de start, om feedback aan te koppelen.
  String? lastErrorId;

  bool get available => envelopeEndpoint(dsn) != null;
  bool get crashReports => _crashReports;

  Future<ReportContext> context() => _context ??= ReportContext.load();

  Future<void> load() async {
    try {
      _crashReports = (await SharedPreferences.getInstance()).getBool(_key) ?? false;
    } catch (_) {}
  }

  Future<void> setCrashReports(bool on) async {
    _crashReports = on;
    await (await SharedPreferences.getInstance()).setBool(_key, on);
  }

  /// Meldt een fout, als dat aan staat. Dezelfde fout telt één keer per
  /// start, zodat een fout in een timer geen batterij of data kost.
  Future<void> captureError(Object error, StackTrace? stack) async {
    final endpoint = envelopeEndpoint(dsn);
    if (!_crashReports || endpoint == null || _seen.length >= _maxPerRun) return;
    final trace = stack ?? StackTrace.empty;
    if (!_seen.add('${errorKind(error)} ${safeFrames(trace).firstOrNull}')) return;
    try {
      final id = _newId();
      final status = await _post(endpoint, Uri.parse(dsn).userInfo, errorEnvelope(error, trace, id, await context()));
      if (status == 200) lastErrorId = id;
    } catch (_) {
      // Melden mag nooit zelf een fout geven.
    }
  }

  /// Verstuurt feedback. Gooit bij geen verbinding of een weigering, zodat
  /// het scherm de tekst kan laten staan.
  Future<void> sendFeedback({required String message, String? contact, required String screen}) async {
    final endpoint = envelopeEndpoint(dsn);
    if (endpoint == null) throw const HttpException('feedback staat uit');
    final body = feedbackEnvelope(
      message: message,
      contact: contact,
      screen: screen,
      errorId: lastErrorId,
      id: _newId(),
      context: await context(),
    );
    final status = await _post(endpoint, Uri.parse(dsn).userInfo, body);
    if (status != 200) throw HttpException('status $status');
  }
}

@visibleForTesting
Uri? envelopeEndpoint(String dsn) {
  final uri = Uri.tryParse(dsn);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(uri.userInfo) ||
      !RegExp(r'^/[0-9]+$').hasMatch(uri.path)) {
    return null;
  }
  return uri.replace(userInfo: '', path: '/api${uri.path}/envelope/');
}

@visibleForTesting
String errorKind(Object error) {
  final type = '${error.runtimeType}';
  return RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]{0,80}$').hasMatch(type) ? type : 'DartError';
}

/// Alleen plekken in code uit packages: functie, bestand en regel. Regels met
/// een pad op het bouwtoestel of iets anders vallen weg.
@visibleForTesting
List<Map<String, Object>> safeFrames(StackTrace stack) {
  final line = RegExp(r'^#\d+\s+([\w.<> ]+) \((package:[\w/.]+\.dart|dart:[\w/.-]+):(\d+)(?::\d+)?\)$', multiLine: true);
  return [
    for (final m in line.allMatches('$stack').take(30))
      {
        'function': m[1]!,
        'filename': m[2]!,
        'lineno': int.parse(m[3]!),
        'in_app': m[2]!.startsWith('package:babywatch/'),
      },
  ];
}

@visibleForTesting
String errorEnvelope(Object error, StackTrace stack, String id, ReportContext context) {
  final kind = errorKind(error);
  final frames = safeFrames(stack);
  return _envelope(id, context, {
    'level': 'error',
    'exception': {
      'values': [
        {
          'type': kind,
          'value': 'Fouttekst weggelaten',
          // Het protocol wil de buitenste aanroep eerst.
          if (frames.isNotEmpty) 'stacktrace': {'frames': frames.reversed.toList()},
        },
      ],
    },
  });
}

/// Feedback gaat als gewone melding: losse feedback van het protocol bewaart
/// GlitchTip wel, maar toont die nergens en mailt er niet over. De eerste regel
/// wordt de titel, de volle tekst staat in `extra`; de eigen fingerprint houdt elk bericht apart.
@visibleForTesting
String feedbackEnvelope({
  required String message,
  String? contact,
  required String screen,
  String? errorId,
  required String id,
  required ReportContext context,
}) {
  final text = message.trim();
  final first = text.split('\n').first.trim();
  final reply = contact?.trim() ?? '';
  return _envelope(
    id,
    context,
    {
      'level': 'info',
      // Eén korte regel: dit wordt de titel en het onderwerp van de mail.
      'message': 'Feedback: ${first.length > 100 ? '${first.substring(0, 99)}…' : first}',
      'extra': {'bericht': text},
      'fingerprint': [id],
    },
    tags: {
      'soort': 'feedback',
      'versie': context.version,
      'scherm': screen,
      'fout': ?errorId,
    },
    user: {if (reply.isNotEmpty) 'email': reply},
  );
}

String _envelope(
  String id,
  ReportContext context,
  Map<String, Object> event, {
  Map<String, String> tags = const {},
  Map<String, String> user = const {},
}) {
  final now = DateTime.now().toUtc().toIso8601String();
  return [
    jsonEncode({'event_id': id, 'sent_at': now}),
    jsonEncode({'type': 'event'}),
    jsonEncode({
      'event_id': id,
      'timestamp': now,
      'platform': 'other',
      'environment': context.environment,
      'release': 'nl.ontola.babywatch@${context.version}+${context.build}',
      'dist': context.build,
      'tags': {'os': context.platform, ...tags},
      'sdk': {'name': 'babywatch', 'version': '1.0.0'},
      // Leeg, anders kan de server het land afleiden uit het IP-adres. Het adres
      // zelf bewaart GlitchTip ingekort; dat kan de app niet tegenhouden.
      'user': {'geo': <String, Object>{}, ...user},
      ...event,
    }),
    '',
  ].join('\n');
}

String _newId() {
  final random = Random.secure();
  return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
}

Future<int> _httpPost(Uri endpoint, String key, String body) async {
  const timeout = Duration(seconds: 10);
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'babywatch';
  try {
    final request = await client.postUrl(endpoint).timeout(timeout);
    request.followRedirects = false;
    request.headers.set('Content-Type', 'application/x-sentry-envelope');
    request.headers.set('X-Sentry-Auth', 'Sentry sentry_version=7, sentry_client=babywatch/1.0.0, sentry_key=$key');
    request.add(utf8.encode(body));
    final response = await request.close().timeout(timeout);
    await response.drain<void>().timeout(timeout);
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}
