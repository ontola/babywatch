import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:babywatch/camera/baichuan.dart';
import 'package:flutter_test/flutter_test.dart';

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  // Verwachte waarden uitgerekend met Python (hashlib en pycryptodome).
  test('versleuteling zoals de camera', () {
    expect(hex(bcXor(utf8.encode('<?xml hallo camera>'), 250)), 'fa8ed8feee258db6aaddcfb3e16488b2b4d09e');
    expect(md5Modern('abc-geheim'), 'D2A7E7E37282C1024601FB3B4C323C7');
    final key = Uint8List.fromList(utf8.encode(md5Modern('abc-geheim').substring(0, 16)));
    final plain = utf8.encode('<?xml version="1.0"?><body>huilen</body>');
    final enc = bcAes(key, plain, encrypt: true);
    expect(hex(enc), '6073fcbd63fbbd1e2ddc58a0ccb281b545665dccbe3e5b5796970310e9dae5bc2192946d4a1fa1f2');
    expect(utf8.decode(bcAes(key, enc, encrypt: false)), utf8.decode(plain));
  });

  test('bericht heen en terug', () {
    final key = Uint8List.fromList(List.filled(16, 65));
    final m = encodeMessage(33, 251, 7, '<?xml version="1.0"?><x/>', aesKey: key);
    final (back, used) = decodeMessage(m, aesKey: key)!;
    expect(used, m.length);
    expect(back.cmd, 33);
    expect(back.messId, 251 | (7 << 8));
    expect(back.body, '<?xml version="1.0"?><x/>');
    expect(decodeMessage(Uint8List.sublistView(m, 0, 10)), isNull);
  });

  test('inloggen, inschrijven en huilen horen bij een nep-Reolink', () async {
    const nonce = 'abc';
    const password = 'geheim';
    final key = Uint8List.fromList(utf8.encode(md5Modern('$nonce-$password').substring(0, 16)));
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    String? loginUser;
    var pings = 0;
    server.listen((s) {
      var buf = Uint8List(0);
      s.listen((data) {
        buf = Uint8List.fromList([...buf, ...data]);
        while (true) {
          final r = decodeMessage(buf, aesKey: key);
          if (r == null) break;
          final (m, used) = r;
          buf = Uint8List.sublistView(buf, used);
          final ch = m.messId & 0xff;
          final id = m.messId >> 8;
          if (m.cmd == 1 && m.body.isEmpty) {
            s.add(_reply(1, ch, id, '<?xml version="1.0"?><body><Encryption><nonce>$nonce</nonce></Encryption></body>'));
          } else if (m.cmd == 1) {
            loginUser = RegExp('<userName>([^<]+)').firstMatch(m.body)?.group(1);
            s.add(encodeMessage(1, ch, id, '<?xml version="1.0"?><body><DeviceInfo/></body>'));
          } else if (m.cmd == 31) {
            s.add(encodeMessage(31, ch, id, '', aesKey: key));
          } else if (m.cmd == 93) {
            expect(ch, 250);
            pings++;
            s.add(encodeMessage(93, ch, id, '', aesKey: key));
            if (pings != 2) continue;
            // Ook na twee keepalives komen meldingen nog aan.
            s.add(encodeMessage(33, 0, 0,
                '<?xml version="1.0"?><body><AlarmEventList><AlarmEvent version="1.1"><channelId>0</channelId>'
                '<status>none</status><AItype>cry</AItype></AlarmEvent></AlarmEventList></body>',
                aesKey: key));
          }
        }
      });
    });
    final c = BaichuanClient('127.0.0.1', 'babywatch', password, port: server.port);
    final cry = c.messages.map(BaichuanClient.cryingIn).firstWhere((v) => v != null);
    await c.connect(keepAliveInterval: const Duration(milliseconds: 25));
    expect(loginUser, md5Modern('babywatch$nonce'));
    expect(await cry.timeout(const Duration(seconds: 2)), isTrue);
    await c.close();
    await server.close();
  });
}

/// Antwoord met de 20-byte kop en XOR, zoals de camera de nonce stuurt.
Uint8List _reply(int cmd, int ch, int id, String body) {
  final enc = bcXor(utf8.encode(body), ch);
  List<int> le(int v) => [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];
  return Uint8List.fromList([
    0xf0, 0xde, 0xbc, 0x0a, ...le(cmd), ...le(enc.length), ch, id & 0xff, (id >> 8) & 0xff, (id >> 16) & 0xff,
    0x01, 0xdd, 0x14, 0x66, ...enc,
  ]);
}
