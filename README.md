# Babywatch

Babytracking voor twee ouders met een Galaxy Watch. Op je pols zie je de tijd
en drie slimme knoppen: fles, maan of zon, en luier. Elke knop toont hoe lang
het geleden is en logt met één tik. Alles staat in Atomic Data, lokaal op elk
apparaat, en synct peer-to-peer. Er is geen server nodig.

Voor ouders die 's nachts willen loggen zonder hun telefoon te pakken, en die
de gegevens van hun kind liever niet bij een bedrijf bewaren. Gratis, zonder
account en zonder reclame.

Website: [babywatch.ontola.io](https://babywatch.ontola.io) ·
[Installeren](#installeren) · [Alternatieven](#alternatieven) ·
[Bug of idee melden](https://github.com/ontola/babywatch/issues)

> **Status:** in ontwikkeling. Babywatch staat nog niet in Google Play of de
> App Store.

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
- **Telefoon:** Flutter-app (Android, iPhone en Mac) met dezelfde knoppen,
  behoeftemeters voor voeding en slaapje, slaap in de laatste 6 en 24 uur,
  een tijdlijn en de camera. Onder Analyse staat Groei: gewicht, lengte en
  hoofdomtrek met de WHO-groeicurves (percentiel 3 tot 97, 0 tot 5 jaar).
  Metingen staan als entries in een eigen log in de gezinsdrive
  (`Babywatch-groei`), met de veldnamen uit de ontologie (`weight-g`,
  `length-mm`, `head-circumference-mm`), en syncen zoals de rest.
- **Camera:** een Reolink rechtstreeks of een camera via Home Assistant, alleen
  lokaal, automatisch ingezoomd op het bedje.
- **Babyfoon:** een reservetelefoon bij het bedje stuurt het geluid live en
  versleuteld naar telefoon, tablet en horloge. Huilt de baby of valt de
  verbinding weg, dan krijg je een melding.
- **Data:** een eigen `babytracking`-ontologie in Atomic Data. Elk apparaat
  (beide telefoons en beide horloges) heeft een eigen lokale store (`atomic_lib`
  met redb) en synct via Iroh rechtstreeks met de andere apparaten: op
  hetzelfde wifi via mDNS, anders via een Iroh-relay. Elke log is een getekende
  Loro-commit van de ouder die hem invoerde. Een altijd-aan node, zoals
  atomic.place, kan meedoen als extra peer, maar hoeft niet.

## Installeren

| Apparaat | Nu | Nodig |
| --- | --- | --- |
| Android-telefoon of -tablet | testversie, zie hieronder | 64-bits ARM (vrijwel elk recent toestel) |
| Wear OS-horloge | alleen zelf bouwen | Wear OS 5 voor de wijzerplaat |
| iPhone, Apple Watch | nog niet beschikbaar | |

Google Play komt eerst, voor telefoon, tablet en horloge. De iPhone volgt
later. Op [babywatch.ontola.io](https://babywatch.ontola.io) staat het zodra
het zover is.

### Testversie op je Android-telefoon

1. Log in op GitHub en open de laatste geslaagde
   [build van `main`](https://github.com/ontola/babywatch/actions/workflows/ci.yml?query=branch%3Amain+is%3Asuccess).
2. Download onderaan die pagina `phone-apk` en pak het zipbestand uit.
3. Open het APK-bestand op je telefoon en sta installeren uit deze bron toe.
4. Maak in de app een gezin aan, zie [Inrichten](#inrichten).

Dit is een testversie, geen officiële uitgave:

- **Je kunt hem niet bijwerken**, ook niet naar de latere Play-versie. Elke
  build heeft een andere sleutel, dus voor een nieuwere testversie moet je de
  app eerst verwijderen. Daarmee verdwijnt ook het logboek op dat toestel.
- **Het horloge werkt er niet mee samen.** De horloge-app moet met dezelfde
  sleutel zijn ondertekend als de telefoon-app. Bouw ze daarvoor samen op één
  computer, zie [Ontwikkelen](#ontwikkelen).

## Alternatieven

Babywatch is jong en nog niet in de winkels. Zoek je iets dat vandaag klaar is,
kijk dan hier (bekeken in december 2026):

| Product | Past goed als je | Verschil met Babywatch |
| --- | --- | --- |
| [Huckleberry](https://huckleberrycare.com/product/tracking) | slaapadvies en voorspelde slaapjes wilt | Meer begeleiding, deels betaald. Synct via hun dienst. Babywatch geeft geen slaapadvies. |
| [Baby Daybook](https://apps.apple.com/app/id1446283219) | veel soorten gegevens wilt bijhouden, zoals medicijnen, tandjes en mijlpalen, en als pdf wilt bewaren | Veel uitgebreider, met betaalde extra's. Heeft ook apps voor Apple Watch en [Wear OS](https://www.apkmirror.com/apk/baltapis/baby-daybook-newborn-tracker-wear-os/). |
| [Nara](https://apps.apple.com/us/app/1444639029) | een iPhone en Apple Watch hebt en met familie of oppas wilt delen | Werkt nu al op iPhone. Delen gaat via een Nara-account. |
| [Baby Buddy](https://github.com/babybuddy/babybuddy) | open source wilt en zelf een server draait | Een webapp op je eigen server. Babywatch heeft geen server nodig. |
| [Nanit](https://www.babylist.com/hello-baby/nanit-monitor-features) | camera en slaapanalyse in één pakket wilt kopen | Eigen camera, en een abonnement voor onder meer slaapregistratie. Babywatch gebruikt een camera of oude telefoon die je al hebt. |

Kies Babywatch als je een Wear OS-horloge hebt, op de wijzerplaat zelf wilt
loggen en alles op je eigen apparaten wilt houden. Kies iets anders als je een
iPhone gebruikt, slaapadvies zoekt of nu een app uit de winkel wilt.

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

## Foutmeldingen en feedback

Feedback en foutmeldingen (standaard uit) gaan naar Sentry, zonder gegevens
over kind, camera of gezin. Zie [docs/diagnostiek.md](docs/diagnostiek.md).

## Ontwikkelen

```sh
cd core && cargo test                       # kern
cd app/rust && cargo build                  # brug voor de Flutter-tests
cd app && flutter test                      # app, ook tegen de echte kern
cd wear && ./gradlew assembleDebug          # horloge (Android SDK, NDK en cargo-ndk nodig)
cd app && flutter build macos               # Mac-app (Xcode en CocoaPods nodig)
```

Na een wijziging in `app/rust/src/api/`: `flutter_rust_bridge_codegen generate`
in `app/`.

### Lokale builds heten "Babywatch (debug)"

Elke build zonder `key.properties` krijgt het ID `nl.ontola.babywatch.debug` en
"(debug)" in de naam. Zo'n build staat naast de echte app en heeft eigen
gegevens. Bouw de telefoon- en horloge-app op dezelfde computer: met
verschillende sleutels koppelen ze niet. De wijzerplaat toont alleen de
gegevens van de echte app.

Staat op een toestel al een build van deze computer als `nl.ontola.babywatch`,
werk die dan bij met `ORG_GRADLE_PROJECT_echtId=true` in de omgeving, voor
zowel de telefoon- als de horloge-app. Controleer het ID voor je installeert:
`aapt dump badging <apk>`.

### Let op: lockfile van atomic-server

De `loro`-versies in de lockfiles van `core/` en `app/rust/` staan vast op die
van atomic-server; andere versies passen niet altijd bij `atomic_lib`. Bouw
met `--locked`.

## Licentie

De code van Babywatch valt onder de [MIT-licentie](LICENSE). Bibliotheken die
de app gebruikt, houden hun eigen licentie. Let op: `atomic_lib` gebruikt
`evalexpr`, dat onder de AGPL-3.0 valt. Verspreid je een gebouwde app, houd dan
ook rekening met die voorwaarden.
