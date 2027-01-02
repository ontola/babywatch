# Foutmeldingen en feedback

Beide komen aan in het project `babywatch` op onze eigen GlitchTip-server,
`monitor.ontola.io` (Hetzner, Duitsland). Meldingen blijven daar 90 dagen staan,
de titel van een issue hooguit 97 dagen na de laatste melding. Back-ups kunnen
verwijderde gegevens nog ongeveer drie weken bevatten.
GlitchTip spreekt het protocol van Sentry.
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

Feedback gaat als gewone melding met tag `soort=feedback` en een eigen
fingerprint: `Feedback (<scherm>)` als titel en de volledige tekst in
`extra.bericht`. Zet nooit tekst van de gebruiker in de titel: die staat in de
mailmelding, en die loopt via een maildienst in de VS. Losse feedback
(`captureFeedback`) bewaart GlitchTip wel, maar toont die nergens en mailt er
niet over.

## Bouwen

Het adres (DSN) staat in de code en is geen geheim: je kunt er alleen
meldingen heen sturen. `--dart-define=MOBILE_SENTRY_DSN=` zet alles uit.
Gebruik geen `--obfuscate` of `--split-debug-info`, anders zijn de regels in
GlitchTip niet leesbaar. Debugsymbolen uploaden is daarom niet nodig.

## Wat er nog buiten valt

Crashes in Kotlin of Rust die de hele app stoppen, en de horloge-app.

## Gecontroleerd

Op 1 en 2 januari 2027 kwamen een testfout en testmeldingen aan in GlitchTip, met de
volledige berichttekst en zonder fouttekst. Sinds 2 januari
geeft de server GlitchTip geen IP-adres meer door; een testmelding daarna had er
geen. Oudere meldingen hebben nog een ingekort adres (laatste deel op nul).

Oudere versies sturen nog naar Sentry: `ontola/babywatch` (VS) of, vanaf
27 december 2026, `ontola-eu/babywatch` (EU). Kijk daar dus ook zolang die nog
op toestellen staan.
