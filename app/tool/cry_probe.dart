// Test de huildetectie rechtstreeks tegen een Reolink, zonder de app:
//
//   dart run tool/cry_probe.dart 192.168.0.123 gebruiker wachtwoord
//
// Logt in via het eigen protocol van de camera (poort 9000), schrijft zich
// in op meldingen en print elke melding. Laat de baby (of een filmpje van
// een huilende baby) huilen en kijk of er "HUILT" verschijnt.
import 'dart:io';

import 'package:babywatch/camera/baichuan.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln('gebruik: dart run tool/cry_probe.dart <ip> <gebruiker> <wachtwoord>');
    exit(2);
  }
  final c = BaichuanClient(args[0], args[1], args[2]);
  c.messages.listen((m) {
    if (m.cmd == -1) {
      stdout.writeln('verbinding verbroken');
      exit(1);
    }
    final cry = BaichuanClient.cryingIn(m);
    stdout.writeln('${DateTime.now().toIso8601String()} bericht ${m.cmd}'
        '${cry == null ? '' : (cry ? ' HUILT' : ' stil')}\n${m.body}\n');
  });
  await c.connect();
  stdout.writeln('ingelogd en ingeschreven op meldingen; wacht op gebeurtenissen (Ctrl+C stopt)');
}
