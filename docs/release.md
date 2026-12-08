# Release bouwen voor Google Play

## Uploadsleutel (eenmalig)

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

## Versienummers

Eén bron: `version:` in `app/pubspec.yaml`, bijvoorbeeld `1.0.0+3`.

| Pakket | versionName | versionCode |
| --- | --- | --- |
| Telefoon `nl.ontola.babywatch` | 1.0.0 | 3 |
| Horloge `nl.ontola.babywatch` | 1.0.0 | 2000003 |
| Watchface `nl.ontola.babywatch.watchface` | 1.0.0 | 3 |

Telefoon en horloge zijn hetzelfde package en dus één Play-listing; daarom
heeft het horloge een eigen reeks. Verhoog voor elke upload het buildnummer.

## Bouwen

```sh
cd app && flutter build appbundle --release
cd wear && ./gradlew :app:bundleRelease :watchface:bundleRelease
```

Uploaden: telefoon-AAB naar de telefoontrack, horloge-AAB naar de Wear
OS-track van dezelfde app, watchface-AAB naar de aparte watchface-app.
