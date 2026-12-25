import 'dart:convert';

import 'package:atomic_sync_ui/atomic_sync_ui.dart';
import 'package:babywatch/atomic/account_session.dart';
import 'package:babywatch/atomic/family_vault.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Store implements AtomicAccountSessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> save(String session) async => value = session;
  @override
  Future<void> clear() async => value = null;
}

void main() {
  final seed = List<int>.generate(32, (i) => i);
  final secret = base64Encode(utf8.encode(jsonEncode({
    'subject': 'did:ad:agent:anja',
    'privateKey': base64Encode(seed),
  })));

  AccountSession session(_Store store, {required bool known, List<String>? calls}) =>
      AccountSession(() => secret, store: store, client: () {
        return AtomicAccountClient('https://atomic.place', client: MockClient((r) async {
          calls?.add(r.url.path);
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          if (r.url.path.endsWith('/challenge')) {
            expect(body['agent_subject'], 'did:ad:agent:anja');
            return http.Response(jsonEncode({'nonce': 'n', 'challenge': 'c'}), 200);
          }
          final key = await (await Ed25519().newKeyPairFromSeed(seed)).extractPublicKey();
          expect(
              await Ed25519().verify(utf8.encode('c ${body['timestamp']}'),
                  signature: Signature(base64Decode(body['signature'] as String), publicKey: key)),
              isTrue);
          return known
              ? http.Response('', 204, headers: {'set-cookie': 'session_token=abc; Path=/'})
              : http.Response(jsonEncode({'signed_in': false}), 200);
        }));
      });

  test('logt in met de sleutel op de telefoon en bewaart de sessie', () async {
    final store = _Store();
    final calls = <String>[];
    final s = session(store, known: true, calls: calls);
    final open = await s.open();
    expect(open, store.value);
    expect((jsonDecode(open) as Map<String, dynamic>)['cookie'], 'abc');
    expect(AtomicAccountClient.sessionOrigin(open).host, 'atomic.place');
    expect(calls, hasLength(2));
    await s.open();
    expect(calls, hasLength(2), reason: 'de bewaarde sessie');
  });

  test('een onleesbare sessie: opnieuw inloggen', () async {
    final store = _Store()..value = 'kapot';
    final open = await session(store, known: true).open();
    expect(AtomicAccountClient.sessionOrigin(open).host, 'atomic.place');
    expect(store.value, open);
  });

  test('zonder account een duidelijke fout, en niets bewaard', () async {
    final store = _Store();
    await expectLater(session(store, known: false).open(), throwsA(isA<NoAccount>()));
    expect(store.value, isNull);
  });

  test('een verlopen sessie en fouten in gewone taal', () {
    expect(FamilyVault.expired(StateError('Vault request refused (401): x')), isTrue);
    expect(FamilyVault.expired(StateError('Vault request refused (500): x')), isFalse);
    expect(vaultError('StoreException: Only the creator of the drive can share its vault'),
        contains('gezin begon'));
    expect(vaultError('Vault request refused (404): '), contains('nog niet'));
  });

  test('wie blijft, ook als een ouder anders gespeld staat', () {
    const anja = 'did:ad:agent:a-b_c=';
    const anjaOud = 'https://atomicdata.dev/agents/a+b/c';
    const joep = 'did:ad:agent:joep';
    expect(agentKey(anja), agentKey(anjaOud));
    expect(stayingWriters([anja, joep], [anjaOud]), [joep]);
    expect(stayingWriters([anja], [anjaOud]), isEmpty);
    expect(hasAgent([joep], anja), isFalse);
    expect(vaultError(const StillAway([anja])), contains('die in het gezin blijft'));
  });
}
