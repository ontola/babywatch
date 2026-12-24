# Foutmeldingen en feedback

Beide komen aan in het Sentry-project `ontola/babywatch` (opslag in de VS).
De code staat in `app/lib/feedback/`. We gebruiken bewust geen Sentry-SDK: die
verzamelt uit zichzelf toestelgegevens, logregels en schermnamen.

| | Feedback | Foutmelding |
| --- | --- | --- |
| Wanneer | De gebruiker tikt op Versturen | Bij een fout, als de schakelaar aan staat (standaard uit) |
| Waar in de app | Instellingen, Feedback; en het scherm als de app niet start | Instellingen, Privacy |
| Inhoud | Bericht, eventueel e-mailadres, schermnaam | Soort fout, functie, bestand en regel in de code |
| Ook altijd | Versie, build, platform, `debug` of `production` | Idem |

Nooit: de tekst van een fout (daarin kunnen namen en camera-adressen staan),
het logboek, beeld, geluid, sleutels, apparaat-ID's of logregels. Voeg je iets
toe, pas dan ook het feedbackscherm, het privacybeleid (`website/i18n/`) en
[store-listing.md](store-listing.md) aan.

Fouten in een timer herhalen zich: dezelfde fout gaat één keer per start weg,
met hooguit tien fouten per start.

## Bouwen

Het adres (DSN) staat in de code en is geen geheim: je kunt er alleen
meldingen heen sturen. `--dart-define=MOBILE_SENTRY_DSN=` zet alles uit.
Gebruik geen `--obfuscate` of `--split-debug-info`, anders zijn de regels in
Sentry niet leesbaar.

## Wat er nog buiten valt

Crashes in Kotlin of Rust die de hele app stoppen, en de horloge-app.

## Gecontroleerd

Op 24 december 2026 zijn een testfout en een testmelding aangekomen, zonder
fouttekst, IP-adres of land. Sentry zette één testmelding automatisch bij spam:
kijk bij Feedback dus ook in de map Spam, of zet het spamfilter uit in de
projectinstellingen.
