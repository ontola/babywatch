# Babywatch

Babytracking voor twee ouders met een Galaxy Watch. Op je pols zie je de tijd
en drie slimme knoppen: fles, maan of zon, en luier. Elke knop toont hoe lang
het geleden is en logt met één tik. Alles staat in Atomic Data, lokaal op elk
apparaat, en synct peer-to-peer. Er is geen server nodig.

Website: [babywatch.ontola.io](https://babywatch.ontola.io)

<p align="center">
  <img src="website/assets/screens/watch.png" alt="Wijzerplaat met het camerabeeld van het bedje en drie knoppen" width="240">
  &nbsp;
  <img src="website/assets/screens/phone-home.jpg" alt="Telefoon: knoppen en tijdlijn" width="200">
  &nbsp;
  <img src="website/assets/screens/analyse.jpg" alt="Analyse van slaap, eten en luiers" width="200">
</p>

- **Horloge:** watchface C2 (Watch Face Format): het camerabeeld van het
  bedje als achtergrond, de tijd, en drie ronde slimme knoppen. De ring rond
  elke knop loopt vol met de behoefte; vanaf 90% kleurt de hele knop. De
  knoppen tellen zelf door en een tik logt direct, met een trilling.
- **Telefoon:** Flutter-app (Android en iPhone) met dezelfde knoppen,
  behoeftemeters voor voeding en slaapje, slaap in de laatste 6 en 24 uur,
  een tijdlijn en de camera. Onder Analyse staat Groei: gewicht, lengte en
  hoofdomtrek met de WHO-groeicurves (percentiel 3 tot 97, 0 tot 5 jaar).
  Metingen staan als entries in een eigen log in de gezinsdrive
  (`Babywatch-groei`), met de veldnamen uit de ontologie (`weight-g`,
  `length-mm`, `head-circumference-mm`), en syncen zoals de rest.
- **Camera:** de Reolink via Home Assistant, alleen lokaal, automatisch
  ingezoomd op het bedje.
- **Data:** een eigen `babytracking`-ontologie in Atomic Data. Elk apparaat
  (beide telefoons en beide horloges) heeft een eigen lokale store (`atomic_lib`
  met redb) en synct via Iroh rechtstreeks met de andere apparaten: op
  hetzelfde wifi via mDNS, anders via een Iroh-relay. Elke log is een getekende
  Loro-commit van de ouder die hem invoerde. Een altijd-aan node, zoals
  atomic.place, kan meedoen als extra peer, maar hoeft niet.

## Opbouw

| Map | Wat | Taal |
| --- | --- | --- |
| `core/` | De kern: datamodel, slimme knoppen, behoefte-score, ontologie, lokale Atomic-store en P2P-sync via `atomic_lib` | Rust |
| `app/` | Telefoon-app; praat met de kern via flutter_rust_bridge (`app/rust/`) | Flutter |
| `wear/app/` | Horloge-app: complicaties, tik-afhandeling, ontvangt de koppeling van de telefoon; praat met de kern via UniFFI | Kotlin |
| `wear/watchface/` | De watchface zelf, zonder code | WFF-XML |
| `homeassistant/` | Uitleg en voorbeeld-automation voor de camera | YAML |

Alle logica zit één keer in `core/`, zodat telefoon en horloge altijd
hetzelfde rekenen en Atomic-commits (Loro-updates) altijd kloppen.

## Slimme knoppen

| Knop | Toont | Tik |
| --- | --- | --- |
| Fles | tijd sinds de laatste voeding, ring = behoefte | "heeft nu gegeten" |
| Maan | slaapt al zo lang | "is nu wakker" |
| Zon | is al zo lang wakker, ring = behoefte aan slaapje | "slaapt nu" |
| Luier | tijd sinds de laatste verschoning | "nu verschoond" |

## Behoefte-score

Score = verstreken tijd gedeeld door verwachte tijd. Onder 0,6 is het rustig,
vanaf 0,6 binnenkort, vanaf 0,9 nu. De verwachte tijd is de mediaan van jullie
eigen laatste tussenpozen (3 dagen, minstens 5 metingen). Zijn er te weinig,
dan gebruikt hij richtwaarden per leeftijd (voeding 2,5 tot 4 uur, wakkertijd
45 minuten tot 4 uur). Een hulpmiddel, geen medisch advies. Zie
`core/src/needs.rs`.

## Inrichten

1. **Eerste telefoon:** Instellingen, vul je naam en die van de baby in en
   tik op *Nieuw gezin aanmaken*. De app maakt een agent, een eigen drive
   (alleen leesbaar voor het gezin), de ontologie en de baby, allemaal lokaal.
   De agent-secret gaat naar de veilige opslag.
2. **Horloge:** installeer de horloge-app en de watchface en tik op
   *Horloge koppelen*. Het horloge krijgt dezelfde agent en het node-ID van
   de telefoon via de Wear Data Layer, haalt de drive binnen en synct daarna
   live mee.
3. **Andere ouder:** tik op *Andere ouder uitnodigen*. De andere telefoon
   neemt de uitnodiging aan (de tekst uit de QR-code plakken). Die maakt een
   eigen agent, krijgt schrijfrechten op de drive van de eerste telefoon en
   synct. Daarna koppelt die ouder op dezelfde manier het eigen horloge.
4. **Camera:** Instellingen, *Camera koppelen*. De app vindt Home Assistant,
   je logt in op het scherm van HA en kiest de camera op beeld. Zie
   `homeassistant/README.md`.

### Uitproberen zonder telefoon

Elke map is één apparaat:

```sh
cd core
cargo run -- init   /tmp/bw/joep Joep Baby          # gezin aanmaken
cargo run -- invite /tmp/bw/joep > invite.json      # blijft online, toont node-ID
cargo run -- accept /tmp/bw/partner Partner invite.json
cargo run -- press  /tmp/bw/partner sleep           # verschijnt live bij joep
cargo run -- link   /tmp/bw/horloge /tmp/bw/joep <node-ID>
```

## Ontwikkelen

```sh
cd core && cargo test                       # kern
cd app/rust && cargo build                  # brug voor de Flutter-tests
cd app && flutter test                      # app, ook tegen de echte kern
cd wear && ./gradlew assembleDebug          # horloge (Android SDK, NDK en cargo-ndk nodig)
```

Na een wijziging in `app/rust/src/api/`: `flutter_rust_bridge_codegen generate`
in `app/`.

### Let op: lockfile van atomic-server

`atomic_lib` 0.41.2 met de features `db-redb` en `iroh` compileert alleen met
dezelfde versies als in de lockfile van atomic-server (onder meer `loro`
1.12.0); nieuwere `loro`-versies lopen tegen de recursielimiet aan. De
lockfiles in `core/` en `app/rust/` zijn daarom op die van atomic-server
gebaseerd. Bouw met `--locked`.

### Optionele Atomic Vault voor het babylog

Deze proef bezorgt nieuwe logboekregels aan een gekoppeld toestel nadat de schrijver offline is gegaan. Het gezin heeft al een gedeelde drive, gewone Atomic-lees- of schrijfrechten en een Vault-inschrijving van de eigenaar nodig. Deelnemers gebruiken hun eigen gekoppelde Atomic-account.

Op de telefoon verschijnt **Atomic Sync → Atomic Vault** met `--dart-define=BABYWATCH_SHARED_VAULT=true`. Kopieer daar de openbare ontvangersleutel voor de eigenaar. Vul de Vault-code van het gezin (de drive-pseudoniem van de eigenaar) in en zet Vault op het toestel aan. **Nu synchroniseren** verwerkt één reeks updates. Zolang de app in beeld is probeert hij dat ook elke minuut.

De eigenaar stelt de deelnemers eenmalig in met de CLI. Bouw deze met `cargo build --locked --features shared-vault-log` in `core/`. Zet `BABYWATCH_VAULT_URL` op de accountprovider met pad `/api/cloud-vault/<drive-pseudoniem>/shared/` en geef `BABYWATCH_VAULT_SESSION` de sessie van het eigen account. De ontwikkelserver moet de routes inschakelen met `ATOMIC_SHARED_VAULT_LOG=1`.

```sh
babywatch vault-recipient <toestelmap>
babywatch vault-grant <eigenaarsmap> 0 leden.json
babywatch vault-enable <toestelmap>
babywatch vault-sync <toestelmap>
babywatch vault-disable <toestelmap>
```

In `leden.json` wijst elke vooraf gecontroleerde agent-ID op `["reader", ontvangersleutel]` of `["writer", ontvangersleutel]`. Gebruik het volledige JSON-object van het betreffende account als ontvangersleutel en neem de eigenaar als schrijver op. Geef om leden te wijzigen de huidige epoch mee aan `vault-grant` met de volledige nieuwe lijst. Dat maakt een nieuwe sleutel voor toekomstige logregels. Haal openstaande wijzigingen op vóór rotatie. Regels van een eerdere epoch en regels van tijdens de uitgeschakelde periode blijven via de gewone gezinsynchronisatie beschikbaar aan apparaten met de bijbehorende rechten. Een eerdere ontvanger behoudt al ontvangen kopieën.

#### Testen naast de gewone Android-app

Gebruik een eigen teststack met synthetische accounts en de gedeelde Vault-routes ingeschakeld. Open eerst de HTTPS-accountportal op de telefoon. Ook de bijbehorende webapp (`app.<providerhost>`, op dezelfde poort) voor de identiteitskoppeling en de objectopslag moeten vanaf de telefoon bereikbaar zijn, met vertrouwde certificaten. Controleer de browserkoppeling met een testaccount. Geef de oorsprong van die portal mee wanneer je de aparte debug-app bouwt.

```sh
cd app
: "${TEST_PROVIDER:?Stel TEST_PROVIDER in op de HTTPS-oorsprong van je eigen testportal}"
flutter build apk --debug --target-platform android-arm64 \
  --dart-define=BABYWATCH_SHARED_VAULT=true \
  --dart-define=BABYWATCH_DEV_ACCOUNT_PROVIDER="$TEST_PROVIDER"
apk=build/app/outputs/flutter-apk/app-debug.apk
test "$(apkanalyzer manifest application-id "$apk")" = nl.ontola.babywatch.vaultdev && adb install -r "$apk"
```

Open **Babywatch Vault Dev** en kies **Inloggen met Atomic**. Rond de koppeling af in de browser. Koppel de testtoestellen aan dezelfde testdrive via een geplakte uitnodiging. Zet Vault per toestel aan zoals hierboven. Sluit de dev-app, open hem opnieuw en kies **Nu synchroniseren**. Houd beide ontvangers offline terwijl de schrijver één slaapregel maakt en synchroniseert. Sluit daarna de schrijver, open de ontvangers één voor één en synchroniseer elk tweemaal. Op beide hoort precies één slaapregel te staan.

CI controleert met `aapt dump badging` de package-ID en de naam in beide APK's. De CI-dev-APK met loopbackadres dient alleen voor die bouwcontrole. De lokale integratietest gebruikt één tijdelijke HTTPS-provider voor het inlogscherm, de heropende sessies en de schrijver en twee ontvangende stores. Voer na `flutter pub get` in `app/` vanuit de reporoot `python3 scripts/test-vault-provider.py` uit met Flutter, Rust, OpenSSL en de Python-module `cryptography` geïnstalleerd. De fixture verzorgt de browsergoedkeuring en de Flutter-test simuleert de Android-sleutelopslag.
