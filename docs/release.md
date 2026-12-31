# Releasehandleiding

Hoe Babywatch van een commit op `main` bij testers en later in de winkels
komt. Kanalen: Google Play interne test (nu), Google Play productie en
App Store (later).

Een release doorloopt altijd deze fasen, en elke fase is pas klaar als hij
bewezen is:

1. **CI groen** op de commit.
2. **Artefact gebouwd en ondertekend** met de uploadsleutel (niet de debugsleutel).
3. **Geüpload** naar het juiste kanaal.
4. **Beschikbaar** in dat kanaal: Play Console toont de release als
   beschikbaar voor testers. Een geslaagde upload bewijst dat nog niet.
5. **Geïnstalleerd en gecontroleerd** op een echt toestel (rooktest hieronder).

Play internal, Play productie en TestFlight zijn verschillende kanalen; een
release in het ene zegt niets over het andere.

## Accounts en geheimen

Babywatch gebruikt de bestaande accounts van Ontola: de Play Console waarin
ook atomic.place staat en het Apple-team Argu B.V. Er komen geen nieuwe
ontwikkelaarsaccounts bij. Accounts en sleutels zijn van Ontola, niet van
een persoon.

| Geheim | Waar het gebruikt wordt | Hoofdkopie |
| --- | --- | --- |
| Inlog Play Console en App Store Connect | mensen, met MFA | Proton Pass, kluis App stores |
| Uploadsleutel `babywatch-upload.jks` + wachtwoorden | GitHub Environment `play` | Proton Pass, kluis Machines Babywatch |
| JSON-sleutel van het Play-serviceaccount | GitHub Environment `play` | Proton Pass, kluis Machines Babywatch |

Regels: nooit een geheim in git, chat, issues of logs. CI krijgt geheimen
alleen via de GitHub Environment `play`, die alleen vanaf `main` mag
draaien, niet via secrets op repo-niveau. Gelekt of vermoedelijk gelekt:
meteen vervangen (uploadsleutel: via Play Console, "Request upload key reset").

## Eenmalig: Google Play inrichten

### 1. Kies de app-ondertekeningssleutel

Een keuze die je daarna lastig terugdraait. Bij een nieuwe app kun je in Play
Console, vóór de eerste release naar open test of productie, met "Change key"
je eigen sleutel geven in plaats van er een door Google te laten maken. Een
eigen sleutel moet RSA 2048 bits of meer zijn; raak je hem kwijt, dan kan
Google hem niet resetten
([Play Console Help](https://support.google.com/googleplay/android-developer/answer/9842756?hl=en)).

| Keuze | Opnieuw installeren nu? | Nadelen |
| --- | --- | --- |
| A. Google maakt de sleutel (aanbevolen) | Ja, één keer per toestel | Geen |
| B. De huidige debugsleutel van de bouwmachine | Nee | Niet doen, zie hieronder |

Waarom niet B: Play weigert bundles die met een debugsleutel getekend zijn, en
waarschijnlijk ook de debugsleutel als app-sleutel. Lukt het toch, dan staat de
sleutel met het standaardwachtwoord `android` zonder back-up op één machine:
wie dat bestand heeft kan updates maken die Android als echte Babywatch-update
accepteert, en raakt het kwijt, dan kan de app nooit meer bijgewerkt worden.
Een sleutelwissel achteraf geldt alleen voor installaties op Android 17 en
nieuwer.

Lokale builds hebben sinds de overstap een eigen applicationId (zie
"Lokale builds naast de Play-versie"), dus met keuze A hoeft niemand meer
over de Play-versie heen te installeren.

### 2. Uploadsleutel maken

```sh
keytool -genkeypair -v -keystore babywatch-upload.jks -alias upload \
  -keyalg RSA -keysize 4096 -validity 10000 -storetype PKCS12
```

Zet het bestand en beide wachtwoorden meteen in Proton Pass. Voor een
handmatige release komt naast de repo een `key.properties` (staat in `.gitignore`):

```properties
storeFile=/pad/naar/babywatch-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

Telefoon, horloge en wijzerplaat tekenen alle drie met deze sleutel; telefoon
en horloge moeten dezelfde sleutel hebben, anders praten ze niet via de Wear
Data Layer. Zonder `key.properties` tekent een lokale release met de
debugsleutel; de Play-workflow controleert dat geen bundle met de debugsleutel
getekend is en stopt dan.

### 3. Apps aanmaken in Play Console

1. Maak `nl.ontola.babywatch` aan (telefoon, tablet en horloge, één listing)
   en zet onder Test and release, Advanced settings, Form factors Wear OS aan.
2. Maak `nl.ontola.babywatch.watchface` aan (de wijzerplaat, eigen listing).
3. Upload per app de eerste bundle met de hand als interne testrelease. De API
   accepteert uploads voor een nieuwe app vaak pas daarna. Bouwen: zie
   "Handmatig bouwen".
4. Voeg onder Testing, Internal testing de testers toe (maximaal 100) en
   kopieer de opt-in-link.

### 4. CI koppelen

1. Geef het bestaande Play-serviceaccount van Ontola in Play Console (Users
   and permissions) toegang tot beide apps, met "Release to testing tracks".
2. Maak in GitHub (Settings, Environments) de environment `play` aan, met
   als deployment branch alleen `main`, en zet daarin:
   - `PLAY_UPLOAD_KEYSTORE_BASE64`: `base64 -w0 babywatch-upload.jks` (Mac: `base64 -i babywatch-upload.jks`)
   - `PLAY_UPLOAD_KEY_PROPERTIES`: de inhoud van key.properties (de regel
     `storeFile` mag weg)
   - `PLAY_SERVICE_ACCOUNT_JSON`
3. Draai de workflow "Google Play interne test" met de hand en loop daarna
   "Release controleren" hieronder door.

## Interne test: elke push naar main

`.github/workflows/play-internal.yml` bouwt bij elke push naar `main` die
`app/`, `core/` of `wear/` raakt, en zet de bundles op de interne testtrack:

| Bundle | Package | Track |
| --- | --- | --- |
| Telefoon en tablet | `nl.ontola.babywatch` | `internal` |
| Horloge | `nl.ontola.babywatch` | `wear:internal` (interne test van de Wear OS-track) |
| Wijzerplaat | `nl.ontola.babywatch.watchface` | `wear:internal` |

De workflow controleert ook dat geen bundle met de debugsleutel getekend is,
dat alle 64-bit bibliotheken 16 KB-pagina's ondersteunen (verplicht in Play) en zet versie, commit en kanaal in de
samenvatting van de run. Testers krijgen updates vanzelf via de Play Store.

## Versienummers

`version:` in `app/pubspec.yaml` (bijvoorbeeld `1.0.0+3`) geeft de
versionName. De versionCode:

| Build | Telefoon | Horloge | Wijzerplaat |
| --- | --- | --- | --- |
| Handmatig | buildnummer (3) | 2.000.000 + buildnummer | buildnummer |
| CI | `<run-nummer>00` | 2.000.000 + `<run-nummer>00` | `<run-nummer>00` |

Telefoon en horloge zijn één package, dus het horloge heeft een eigen reeks.
CI-nummers liggen altijd boven de handmatige.

## Release controleren

Per release, in deze volgorde:

1. De workflowrun is groen; noteer versie, versionCode en commit uit de samenvatting.
2. Play Console toont de release bij Internal testing als beschikbaar, voor
   beide apps en de Wear OS-track.
3. Op een testtoestel toont de Play Store de update; installeer hem.
4. Rooktest op telefoon en horloge: de app opent met het gezin, een tik op
   de fles staat binnen een minuut op het horloge (en andersom), de camera
   toont beeld, en de wijzerplaat toont de drie knoppen.

Leg een release naar productie vast als GitHub-release met versie,
commit, kanaal, uitkomst van de rooktest en eventuele bijzonderheden.

## Terugdraaien

Play kan een versie niet terugzetten naar een lagere versionCode. Herstel is:

- **Interne test:** de vorige goede commit opnieuw door de workflow halen
  (Actions, Run workflow, op die commit of na een revert op `main`). Die
  krijgt een hoger run-nummer en dus een hogere versionCode.
- **Productie, gefaseerd:** de uitrol pauzeren in Play Console (Halt rollout),
  daarna een herstelde build uitrollen.

## Lokale builds naast de Play-versie

Een build van een ontwikkelmachine heeft een andere handtekening dan de
Play-versie. Daarom krijgt elke build zonder `key.properties` een eigen
identiteit (komt met PR 17):

| | Play | Lokaal |
| --- | --- | --- |
| Telefoon en horloge | `nl.ontola.babywatch` | `nl.ontola.babywatch.debug`, "Babywatch (debug)" |
| iPhone | `nl.ontola.babywatch` | `nl.ontola.babywatch.debug` (Debug en Profile) |

Beide staan naast elkaar op een toestel. Een lokale telefoon-app praat alleen
met een lokale horloge-app. De wijzerplaat haalt zijn knoppen nog uit
`nl.ontola.babywatch` en werkt dus alleen met de echte app.

Tot de overstap naar Play draaien de gezinstoestellen nog een handmatige
`nl.ontola.babywatch`. Bijwerken zonder een tweede, lege app: bouw telefoon
en horloge met `ORG_GRADLE_PROJECT_echtId=true`, controleer met
`aapt dump badging` dat het ID `nl.ontola.babywatch` is en installeer met
`adb install -r`.

## Overstappen van de oude handmatige installaties

Toestellen met een handmatig geïnstalleerde `nl.ontola.babywatch` (debugsleutel)
kunnen niet door Play worden bijgewerkt. Per toestel één keer. Sla geen stap over, anders raak je het gezin op dat toestel kwijt:

0. Controleer eerst dat de Play-versie dezelfde Iroh-versie heeft als de
   toestellen (`core/Cargo.lock`). Oude en nieuwe versies syncen niet met elkaar.
1. Doe één toestel tegelijk. De geheime sleutel haalt het gezin alleen terug als
   een ander toestel van *dezelfde* ouder het gezin heeft en online is. Heeft de
   ouder geen tweede toestel, dan is een nieuwe uitnodiging van de andere ouder nodig.
2. Kopieer eerst de geheime sleutel (Instellingen, Atomic Sync, Copy secret key)
   naar Proton Pass.
3. Verwijder de app, installeer hem via de opt-in-link uit Play en kies
   "Inloggen met geheime sleutel". Het gezin komt via sync terug, met dezelfde ouder.
4. Horloge: app verwijderen, via Play installeren, op de telefoon opnieuw
   *Horloge koppelen* en de wijzerplaat opnieuw kiezen.

## Handmatig bouwen

```sh
cd app && flutter build appbundle --release
cd wear && ./gradlew :app:bundleRelease :watchface:bundleRelease
```

## iPhone (later)

Volgt dezelfde fasen, met TestFlight als testkanaal. Ondertekenen gaat in CI
op een macOS-runner met de gedeelde App Store Connect-sleutel en het gedeelde
distributiecertificaat van het team, zoals `flutter/ios/testflight.py` in
atomic-server. CI trekt nooit zelf een certificaat in. Een Mac met Xcode is
alleen nodig om lokaal te testen.
