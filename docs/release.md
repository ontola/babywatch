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

## Interne test via Google Play (automatische updates)

`.github/workflows/play-internal.yml` bouwt bij elke push naar main en zet de
bundles op de interne testtrack: telefoon en tablet op `internal`, horloge
op de Wear OS-track `wear:qa`, de wijzerplaat op `internal` van zijn eigen
app. Testers (max. 100, toegevoegd in Play Console) krijgen updates vanzelf.
De versionCode is `<run-nummer>00` (horloge 2.000.000 hoger), dus altijd
hoger dan een handmatige build.

Eenmalig in Play Console:

1. Maak de apps `nl.ontola.babywatch` en `nl.ontola.babywatch.watchface` aan
   en zet onder Instellingen, Geavanceerd de Wear OS-vormfactor aan.
2. Upload de eerste bundle per app met de hand (een interne testrelease).
3. Maak in Google Cloud een serviceaccount, geef het in Play Console
   (Gebruikers en rechten) toegang tot beide apps met "Releases beheren"
   voor testtracks, en maak een JSON-sleutel.
4. Zet in GitHub (Settings, Secrets and variables, Actions):
   `PLAY_UPLOAD_KEYSTORE_BASE64` (`base64 -w0 babywatch-upload.jks`),
   `PLAY_UPLOAD_KEY_PROPERTIES` (key.properties) en
   `PLAY_SERVICE_ACCOUNT_JSON`.

## Overstappen van handmatig geïnstalleerd naar Play

Play tekent met de app-ondertekeningssleutel van Google; de toestellen hebben
nu builds met de debugsleutel van Mancave. Android weigert een update met een
andere handtekening, dus elk toestel moet één keer de handmatige versie
verwijderen. Daarmee verdwijnt de lokale opslag van dat toestel. Zo raak je
niets kwijt:

1. Doe één toestel tegelijk; de andere blijven online en hebben alles.
2. Kopieer op dat toestel eerst de geheime sleutel (Instellingen, Atomic Sync, Copy secret key) naar je wachtwoordmanager.
3. Verwijder de app, installeer hem via de testlink uit Play, kies
   "Inloggen met geheime sleutel". Het gezin komt via sync terug, met dezelfde ouder.
4. Horloge: app verwijderen, via Play installeren, op de telefoon opnieuw
   *Horloge koppelen*. Telefoon en horloge moeten allebei van Play komen,
   anders praten ze niet met elkaar (andere handtekening).

Daarna kan Mancave niet meer over de Play-versie heen installeren. Wil je dat
wel, geef Play dan bij het aanmaken je eigen app-ondertekeningssleutel (in
plaats van een door Google gemaakte) en teken de Mancave-builds daarmee.
