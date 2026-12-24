import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Het eigen protocol van Reolink ("Baichuan", TCP-poort 9000), alleen het
/// deel dat Babywatch nodig heeft: inloggen en luisteren naar meldingen
/// (beweging, AI-detectie zoals huilen). De gewone HTTP-API van Reolink geeft
/// huilen niet door; Home Assistant gebruikt hiervoor hetzelfde protocol.
///
/// Gebaseerd op reolink_aio (MIT), niet op neolink.
class BaichuanClient {
  BaichuanClient(this.host, this.user, this.password, {this.port = 9000});

  final String host;
  final String user;
  final String password;
  final int port;

  Timer? _keepAlive;
  Socket? _socket;
  StreamSubscription<Uint8List>? _socketSub;
  final _buf = BytesBuilder(copy: false);
  final _incoming = StreamController<BcMessage>.broadcast();
  Uint8List? _aesKey;
  int _messId = 0;

  static const _magic = [0xf0, 0xde, 0xbc, 0x0a];

  /// Verbindt, logt in en schrijft zich in op meldingen. Gooit
  /// [BaichuanException] als het niet lukt.
  Future<void> connect({
    Duration timeout = const Duration(seconds: 8),
    Duration keepAliveInterval = const Duration(seconds: 25),
  }) async {
    final s = await Socket.connect(host, port, timeout: timeout);
    _socket = s;
    _socketSub = s.listen(_onData, onDone: _closed, onError: (_) => _closed(), cancelOnError: true);

    // 1. Nonce vragen (leeg bericht, oude berichtklasse 1465).
    final nonceMsg = await _request(1, ch: 250, legacy: true, timeout: timeout);
    final nonce = RegExp(r'<nonce>([^<]+)</nonce>').firstMatch(nonceMsg.body)?.group(1);
    if (nonce == null) {
      throw BaichuanException('De camera gaf geen inlogcode. Staat hij als "accountapparaat" ingesteld?');
    }
    _aesKey = Uint8List.fromList(utf8.encode(md5Modern('$nonce-$password').substring(0, 16)));

    // 2. Inloggen met gehashte naam en wachtwoord.
    final login = '<?xml version="1.0" encoding="UTF-8" ?>\n<body>\n<LoginUser version="1.1">\n'
        '<userName>${md5Modern('$user$nonce')}</userName>\n'
        '<password>${md5Modern('$password$nonce')}</password>\n'
        '<userVer>1</userVer>\n</LoginUser>\n<LoginNet version="1.1">\n<type>LAN</type>\n'
        '<udpPort>0</udpPort>\n</LoginNet>\n</body>\n';
    final res = await _request(1, ch: 250, body: login, aes: false, timeout: timeout);
    if (res.status == 401) throw BaichuanException('De camera weigert het gastaccount.');
    if (res.status != null && res.status! >= 400) {
      throw BaichuanException('Inloggen op de camera mislukte (${res.status}).');
    }

    // 3. Inschrijven op meldingen.
    await _request(31, ch: 251, timeout: timeout);

    // Reolink sluit een stille verbinding na circa 30 seconden. Vraag
    // LinkType (zoals reolink_aio) om de inschrijving te behouden.
    void schedulePing() {
      if (_socket != s) return;
      _keepAlive = Timer(keepAliveInterval, () async {
        try {
          await _request(93, ch: 250, timeout: timeout);
          schedulePing();
        } catch (_) {
          if (_socket == s) _closed();
        }
      });
    }
    schedulePing();
  }

  /// Alle berichten die de camera uit zichzelf stuurt.
  Stream<BcMessage> get messages => _incoming.stream;

  /// Huilt de baby volgens deze melding? `null` als de melding er niets over zegt.
  static bool? cryingIn(BcMessage m) {
    if (m.cmd != 33) return null;
    final types = RegExp(r'<AItype>([^<]*)</AItype>').allMatches(m.body).map((x) => x.group(1)!);
    if (!m.body.contains('AlarmEvent')) return null;
    return types.any((t) => t.split(',').contains('cry'));
  }

  /// Verbinding helemaal opruimen. Alleen `close()` laat de socket half open
  /// staan (CLOSE_WAIT) als de camera eerst ophing; dat stapelde zich op.
  Future<void> close() async {
    _keepAlive?.cancel();
    final s = _socket;
    _socket = null;
    await _socketSub?.cancel();
    _socketSub = null;
    s?.destroy();
  }

  // ── Berichten ──

  final _waiting = <int, Completer<BcMessage>>{};

  Future<BcMessage> _request(int cmd,
      {required int ch, String body = '', bool aes = true, bool legacy = false, required Duration timeout}) {
    _messId = (_messId + 1) % 16777216;
    final id = ch | (_messId << 8);
    final c = Completer<BcMessage>();
    _waiting[(cmd << 32) | id] = c;
    _socket!.add(encodeMessage(cmd, ch, _messId, body,
        aesKey: aes ? _aesKey : null, legacy: legacy));
    return c.future.timeout(timeout, onTimeout: () {
      _waiting.remove((cmd << 32) | id);
      throw BaichuanException('De camera antwoordde niet (bericht $cmd).');
    });
  }

  void _onData(List<int> data) {
    _buf.add(data);
    var bytes = _buf.takeBytes();
    while (true) {
      final (BcMessage, int)? r;
      try {
        r = decodeMessage(bytes, aesKey: _aesKey);
      } catch (_) {
        // Onleesbare gegevens: ophangen in plaats van eindeloos proberen.
        _closed();
        return;
      }
      if (r == null) break;
      final (msg, used) = r;
      if (used <= 0 || used > bytes.length) {
        _closed();
        return;
      }
      bytes = Uint8List.sublistView(bytes, used);
      final waiter = _waiting.remove((msg.cmd << 32) | msg.messId);
      if (waiter != null) {
        waiter.complete(msg);
      } else {
        _incoming.add(msg);
      }
    }
    _buf.add(bytes);
  }

  void _closed() {
    if (_socket == null && _waiting.isEmpty) return;
    _keepAlive?.cancel();
    final s = _socket;
    _socket = null;
    _socketSub?.cancel();
    _socketSub = null;
    s?.destroy();
    _buf.clear();
    for (final w in _waiting.values) {
      if (!w.isCompleted) w.completeError(BaichuanException('De camera verbrak de verbinding.'));
    }
    _waiting.clear();
    _incoming.add(const BcMessage(-1, 0, null, ''));
  }

  bool get connected => _socket != null;
}

class BcMessage {
  const BcMessage(this.cmd, this.messId, this.status, this.body);

  /// -1: verbinding verbroken.
  final int cmd;
  final int messId;
  final int? status;
  final String body;
}

class BaichuanException implements Exception {
  BaichuanException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ── Codering (los te testen) ──

/// MD5 als hoofdletters, de eerste 31 tekens, zoals de camera het wil.
String md5Modern(String s) => md5.convert(utf8.encode(s)).toString().substring(0, 31).toUpperCase();

const _xmlKey = [0x1F, 0x2D, 0x3C, 0x4B, 0x5A, 0x69, 0x78, 0xFF];

/// De simpele XOR-versleuteling, met het kanaal als offset.
Uint8List bcXor(List<int> buf, int offset) {
  final out = Uint8List(buf.length);
  for (var i = 0; i < buf.length; i++) {
    out[i] = buf[i] ^ _xmlKey[(offset + i) % 8] ^ offset;
  }
  return out;
}

/// AES-128-CFB met vaste IV, per bericht opnieuw.
Uint8List bcAes(Uint8List key, List<int> data, {required bool encrypt}) {
  final cipher = CFBBlockCipher(AESEngine(), 16)
    ..init(encrypt, ParametersWithIV(KeyParameter(key), Uint8List.fromList(utf8.encode('0123456789abcdef'))));
  final input = Uint8List(((data.length + 15) ~/ 16) * 16)..setAll(0, data);
  final out = Uint8List(input.length);
  for (var off = 0; off < input.length; off += 16) {
    cipher.processBlock(input, off, out, off);
  }
  return Uint8List.sublistView(out, 0, data.length);
}

List<int> _le32(int v) => [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];

/// Eén bericht: kop (20 of 24 bytes) en de versleutelde XML.
Uint8List encodeMessage(int cmd, int ch, int messId, String body,
    {Uint8List? aesKey, bool legacy = false}) {
  final plain = utf8.encode(body);
  final enc = plain.isEmpty ? <int>[] : (aesKey != null ? bcAes(aesKey, plain, encrypt: true) : bcXor(plain, ch));
  final header = <int>[
    ...BaichuanClient._magic,
    ..._le32(cmd),
    ..._le32(enc.length),
    ch,
    messId & 0xff,
    (messId >> 8) & 0xff,
    (messId >> 16) & 0xff,
    if (legacy) ...[0x12, 0xdc, 0x14, 0x65] else ...[0x00, 0x00, 0x14, 0x64, ..._le32(0)],
  ];
  return Uint8List.fromList([...header, ...enc]);
}

/// Leest één bericht vooraan in [data]; `null` als het nog niet compleet is.
/// Geeft het bericht en het aantal gebruikte bytes.
(BcMessage, int)? decodeMessage(Uint8List data, {Uint8List? aesKey}) {
  if (data.length < 20) return null;
  for (var i = 0; i < 4; i++) {
    if (data[i] != BaichuanClient._magic[i]) {
      throw BaichuanException('Onverwachte gegevens van de camera.');
    }
  }
  int le(int at) => data[at] | (data[at + 1] << 8) | (data[at + 2] << 16) | (data[at + 3] << 24);
  final cmd = le(4);
  final len = le(8);
  final messId = le(12);
  final cls = (data[18] << 8) | data[19];
  final headerLen = (cls == 0x1464 || cls == 0x0000) ? 24 : 20;
  if (data.length < headerLen || data.length < headerLen + len) return null;
  var bodyLen = len;
  int? status;
  if (headerLen == 24) {
    status = data[16] | (data[17] << 8);
    final payloadOffset = le(20);
    if (payloadOffset != 0) bodyLen = payloadOffset;
  }
  final enc = Uint8List.sublistView(data, headerLen, headerLen + bodyLen);
  final encType = (data[16] << 8) | data[17];
  var body = '';
  if (enc.isNotEmpty) {
    String tryDecode(List<int> b) => utf8.decode(b, allowMalformed: true);
    final ch = data[12];
    if (headerLen == 20 && (encType == 0x01dd || encType == 0x12dd)) {
      body = tryDecode(bcXor(enc, ch));
    } else if (encType == 0x00dd) {
      body = tryDecode(enc);
    } else if (aesKey != null) {
      body = tryDecode(bcAes(aesKey, enc, encrypt: false));
    }
    if (!body.startsWith('<?xml')) {
      final x = tryDecode(bcXor(enc, ch));
      if (x.startsWith('<?xml')) body = x;
    }
  }
  return (BcMessage(cmd, messId, status, body), headerLen + len);
}
