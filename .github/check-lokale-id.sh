#!/usr/bin/env bash
# Een lokale build mag nooit heten zoals de winkelversie: controleert ID, naam
# en de verwijzingen tussen horloge-app en wijzerplaat in de gebouwde APK's.
# Gebruik: check-lokale-id.sh <horloge.apk> <wijzerplaat.apk>
set -euo pipefail
aapt2=$(ls "$ANDROID_HOME"/build-tools/*/aapt2 | sort -V | tail -1)
fout() { echo "::error::$1"; exit 1; }

controleer() { # apk, verwacht ID
  local badging
  badging=$("$aapt2" dump badging "$1")
  echo "$badging" | grep -E "^(package|application-label):" || true
  grep -qF "package: name='$2'" <<<"$badging" || fout "$1 heet niet $2"
  grep -qxF "application-label:'Babywatch (debug)'" <<<"$badging" || fout "$1 mist (debug) in de naam"
}
controleer "$1" nl.ontola.babywatch.debug
controleer "$2" nl.ontola.babywatch.watchface.debug

manifest=$("$aapt2" dump xmltree --file AndroidManifest.xml "$1")
[ "$(grep -c '"nl.ontola.babywatch.watchface.debug"' <<<"$manifest")" = 4 ] ||
  fout "horloge-app vertrouwt de lokale wijzerplaat niet voor alle vier de knoppen"

plaat=$(unzip -p "$2" res/raw/watchface.xml)
[ "$(grep -c 'primaryProvider="nl.ontola.babywatch.debug/' <<<"$plaat")" = 4 ] ||
  fout "wijzerplaat verwijst niet met alle vier de knoppen naar de lokale horloge-app"
echo "ID's, namen en verwijzingen kloppen."
