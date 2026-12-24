# Babywatch via GitHub Actions

Open [Mobile stores](https://github.com/ontola/babywatch/actions/workflows/stores.yml)
op `main`. Kies één doel en een ongebruikt oplopend buildnummer van 1 t/m
1.999.999. Voor één release kun je hetzelfde nummer bij elk doel opgeven.
De workflow wijzigt de versie alleen in de tijdelijke checkout.

| Doel | App | Interne bestemming |
| --- | --- | --- |
| phone | nl.ontola.babywatch | Play, telefoon (arm64) |
| wear | nl.ontola.babywatch | Play, Wear OS (build + 2.000.000) |
| watchface | nl.ontola.babywatch.watchface | Play, eigen Wear OS-vermelding |
| ios | nl.ontola.babywatch | TestFlight |

1. `check` bouwt zonder distributiesleutels en uploadt niets. Bij Android mag de lokale debughandtekening hier nog worden gebruikt.
2. `sign` controleert de handtekening van de AAB of de identiteit en versie van de IPA. De ondertekende build blijft drie dagen als artifact beschikbaar. De repo is openbaar. Gebruik deze optie alleen voor deelbare builds.
3. `internal` bouwt opnieuw en uploadt direct. Deze optie publiceert geen productieversie. Na een geslaagde upload controleer je de verwerking, testgroep en installatie in de store. Kies een nieuw nummer voor iedere volgende upload.

## Eenmalige configuratie

Maak eerst de twee Play-vermeldingen en de Apple-app met bovenstaande ID’s aan.
Activeer de Wear OS-vormfactor. Gebruik voor de eerste Play-upload het
ondertekende pakket uit `sign` en rond de interne test en Play App Signing af.
Controleer de contactgegevens, screenshots, verklaringen en recensententoegang
aan de hand van [de conceptteksten](store-listing.md).

Beperk de GitHub-environments tot `main`. Gebruik voor `mobile-android` de
secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`
en `ANDROID_KEY_PASSWORD`. Gebruik voor beide Android-apps de bedoelde
uploadsleutel. De interne upload gebruikt `PLAY_SERVICE_ACCOUNT_JSON`
met testrechten voor uitsluitend deze apps.

Zet in `mobile-ios` de secrets `IOS_DISTRIBUTION_P12_BASE64`,
`IOS_DISTRIBUTION_P12_PASSWORD` en `IOS_APP_STORE_PROFILE_BASE64`.
Gebruik een App Store-profiel voor de hoofdapp. TestFlight gebruikt
`APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID` en
`APP_STORE_CONNECT_PRIVATE_KEY` (de volledige p8-tekst van een teamkey).
Gebruik base64 zonder regeleinden voor de binaire bestanden.
Het environment `mobile-checks` heeft geen sleutels nodig.

## Fouten in de telefoon-app

Stel `MOBILE_SENTRY_DSN` pas in na controle van de privacytekst en beide
winkelverklaringen. De bestaande concepten gaan uit van geen foutmeldingen.
Gebruik de publieke HTTPS-DSN van een eigen Sentry-project als Actions-variabele.
Leeg betekent uit. Bij inschakeling verstuurt de Flutter-app het fouttype,
regelnummer en bronbestand binnen de app, tijd, platform, app-ID en build.
De ontvangende dienst ziet ook het IP-adres van de verbinding.
Er gaan geen foutteksten, logboekgegevens, QR-codes of camerabeelden mee.

Controleer de eerste interne build op een testtelefoon met een synthetische
Flutter-fout en verifieer het project, de release en de melding aan het team.
De Kotlin-app op het horloge en native crashes vallen hier buiten.

## Handmatig bouwen voor Google Play

### Uploadsleutel (eenmalig)

Maak op de bouwmachine een uploadsleutel en bewaar het wachtwoord in je
wachtwoordmanager. Zet Play App Signing aan in de Play Console: Google houdt
de echte app-sleutel, de uploadsleutel is te vervangen als je hem kwijtraakt.

```sh
keytool -genkeypair -v -keystore C:\dev\babywatch-upload.jks -alias upload ^
  -keyalg RSA -keysize 4096 -validity 10000
```

Zet daarna `key.properties` in de root van de repo (staat in `.gitignore`):

```properties
storeFile=C:/dev/babywatch-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

De telefoon-app, de horloge-app en de watchface tekenen alle drie met deze
sleutel. Zonder `key.properties` tekent release met de debugsleutel, zodat
lokaal installeren blijft werken. De horloge-app en de telefoon-app moeten
met dezelfde sleutel getekend zijn, anders praten ze niet via de Wear Data Layer.

### Versienummers

Eén bron: `version:` in `app/pubspec.yaml`, bijvoorbeeld `1.0.0+3`.

| Pakket | versionName | versionCode |
| --- | --- | --- |
| Telefoon `nl.ontola.babywatch` | 1.0.0 | 3 |
| Horloge `nl.ontola.babywatch` | 1.0.0 | 2000003 |
| Watchface `nl.ontola.babywatch.watchface` | 1.0.0 | 3 |

Telefoon en horloge zijn hetzelfde package en dus één Play-listing; daarom
heeft het horloge een eigen reeks. Verhoog voor elke upload het buildnummer.

### Bouwen

```sh
cd app && flutter build appbundle --release
cd wear && ./gradlew :app:bundleRelease :watchface:bundleRelease
```

Uploaden: telefoon-AAB naar de telefoontrack, horloge-AAB naar de Wear
OS-track van dezelfde app, watchface-AAB naar de aparte watchface-app.
