# Store listing en formulieren

Concepten voor Google Play en de App Store. Uitgever: Ontola B.V. Gratis,
geen advertenties, geen in-app-aankopen, open source. Pas de naam aan zodra
die definitief is (in de stores bestaat al "BabyWatch Live").

Links:

- Website: https://babywatch.ontola.io
- Privacybeleid: https://babywatch.ontola.io/privacy.html (EN: /en/privacy.html)
- Support: https://babywatch.ontola.io/support.html
- Broncode: https://github.com/ontola/babywatch

## Google Play: teksten (nl-NL)

**App-naam (max 30):** Babywatch: babylog en babyfoon

**Korte beschrijving (max 80):**
Log voeding, slaap en luiers met één tik, op je telefoon en je Wear OS-horloge.

**Volledige beschrijving (max 4000):**

Babywatch is een babylogboek dat je vanaf je pols bijhoudt. Eén tik op het
horloge of de telefoon en het staat erin: fles, slaapje of luier. Elke knop
laat zien hoe lang het geleden is, en de ring eromheen loopt vol als het
bijna weer tijd is.

Op je horloge
• Een eigen wijzerplaat met de tijd en drie ronde knoppen
• Het camerabeeld van het bedje als achtergrond (optioneel)
• Een tegel voor wie zijn eigen wijzerplaat wil houden
• Meeluisteren met de babyfoon, ook met het scherm uit

Op je telefoon en tablet
• Dezelfde knoppen, plus een tijdlijn van vandaag
• Slaap in de laatste 6 en 24 uur, en een slaappatroon per dag
• Groei: gewicht, lengte en hoofdomtrek met WHO-groeicurves
• Babyfoon: maak van een oude telefoon een babyfoon, met alarm als de
  verbinding wegvalt
• Camera: je Reolink-camera of je camera in Home Assistant, live in de app,
  met een melding als de baby huilt
• Een widget met de drie knoppen op je startscherm

Samen met je partner
Nodig de andere ouder uit met een QR-code. Jullie telefoons en horloges
synchroniseren rechtstreeks met elkaar, ook zonder internet als jullie op
hetzelfde wifi zitten. Je ziet wie wat heeft gelogd.

Privé zonder account
Babywatch heeft geen account en geen server die jullie gegevens ziet. Alles
staat op jullie eigen apparaten en gaat end-to-end versleuteld van apparaat
naar apparaat. Geen reclame, geen tracking, geen abonnement. De app is open
source.

Babywatch is een hulpmiddel en geen medisch hulpmiddel. De "bijna tijd"-ring
is gebaseerd op jullie eigen ritme en algemene richtwaarden, niet op medisch
advies.

## Google Play: teksten (en-US)

**App name:** Babywatch: baby log & monitor

**Short description:**
Log feeds, sleep and diapers with one tap, on your phone and Wear OS watch.

**Full description:**

Babywatch is a baby log you keep from your wrist. One tap on your watch or
phone and it's logged: bottle, nap or diaper. Every button shows how long ago
it was, and the ring around it fills up as the next one gets close.

On your watch
• A watch face with the time and three round buttons
• The camera view of the crib as background (optional)
• A tile if you'd rather keep your own watch face
• Listen in on the baby monitor, even with the screen off

On your phone and tablet
• The same buttons, plus a timeline of today
• Sleep in the last 6 and 24 hours, and a daily sleep pattern
• Growth: weight, length and head circumference with WHO growth charts
• Baby monitor: turn an old phone into a baby monitor, with an alarm if the
  connection drops
• Camera: your Reolink or Home Assistant camera live in the app, with an
  alert when the baby cries
• A home screen widget with the three buttons

Together with your partner
Invite the other parent with a QR code. Your phones and watches sync directly
with each other, even without internet on the same Wi-Fi. You can see who
logged what.

Private, no account
Babywatch has no account and no server that sees your data. Everything stays
on your own devices and travels end-to-end encrypted between them. No ads, no
tracking, no subscription. The app is open source.

Babywatch is a helper, not a medical device. The "almost time" ring is based on
your own rhythm and general guidelines, not on medical advice.

## App Store (nl-NL)

**Naam**  
Babywatch: babylogboek

**Ondertitel**  
Voeding, slaap en luiers

**Zoekwoorden**  
baby,fles,luier,slapen,voeden,groei,gewicht,ouders,dagboek,tijdlijn

**Beschrijving**

Wanneer heeft je baby voor het laatst gedronken? Met één tik leg je een fles,
een slaapje of een schone luier vast. Op het beginscherm zie je meteen hoe
lang het geleden is. In de tijdlijn kijk je samen terug op de dag.

Bekijk hoeveel je baby sliep en houd gewicht, lengte en hoofdomtrek bij.
Koppel de telefoon van de andere ouder via een QR-code om samen hetzelfde
logboek te gebruiken. De gegevens staan op jullie gekoppelde apparaten.

Babywatch is een hulpmiddel voor ouders. De overzichten en groeicurves
geven geen medisch advies.

Gebruik voor iOS eigen beelden van de tijdlijn, de knoppen en het groeioverzicht
met fictieve gegevens. Controleer koppelen op twee iPhones vóór indiening.

## Watchface-listing (apart package nl.ontola.babywatch.watchface)

**Naam:** Babywatch wijzerplaat / Babywatch watch face

**Kort:** De tijd, je baby en drie knoppen om te loggen. Werkt met de Babywatch-app.
/ The time, your baby and three buttons to log. Works with the Babywatch app.

Beschrijving: noem dat de knoppen en het camerabeeld uit de Babywatch-app op
het horloge komen, en dat de wijzerplaat zonder die app alleen de tijd toont.

## Grafisch materiaal

| Wat | Formaat | Status |
| --- | --- | --- |
| App-icoon | 512x512 PNG | uit app-icoon.png (1024) te schalen |
| Feature graphic | 1024x500 | nog maken |
| Telefoon | 2 tot 8, 9:16 | 2 klaar (home, tijdlijn), nog camera, babyfoon, analyse, groei |
| Tablet 7" en 10" | minstens 1 per formaat | nog maken op de echte Tab S9+ |
| Wear OS | rond, min 384x384, 1:1 | watchface (watch8.png, oude versie), tegel, app |
| Watchface-listing | rond | zelfde als Wear OS |

## Interne builds met foutdiagnostiek

De privacyantwoorden hieronder gelden alleen met een lege `MOBILE_SENTRY_DSN`.
Bij een ingeschakelde DSN verstuurt de telefoon-app diagnostiek naar Sentry.
Controleer voor beide stores de categorieën voor crashgegevens en diagnostiek,
de verwerkersafspraken, IP-opslag en bewaartermijn. Werk ook de website bij.
Zie [de releasehandleiding](release.md).

## Data safety (Google Play)

Uitgangspunt: Play telt alleen gegevens die van het apparaat naar de
ontwikkelaar of een derde gaan. Sync gaat end-to-end versleuteld tussen de
eigen apparaten van de gebruiker; dat valt onder de uitzondering voor
end-to-end versleutelde overdracht. Ontola ontvangt niets.

| Vraag | Antwoord |
| --- | --- |
| Verzamelt of deelt de app gegevens van de vereiste typen? | Nee |
| Worden gegevens versleuteld tijdens overdracht? | Ja (QUIC/TLS via Iroh, HTTPS waar mogelijk) |
| Kunnen gebruikers vragen om verwijdering? | Ja, in de app: Instellingen, Alles wissen op deze telefoon |
| Onafhankelijk beveiligingsonderzoek | Nee |

Kanttekeningen om eerlijk te benoemen in het privacybeleid (staat er al):
de Iroh-relay en pkarr-discovery zien IP-adressen en publieke node-ID's,
geen inhoud. Home Assistant- en Reolink-gegevens blijven op het toestel.
Verandert er iets (crashrapportage, eigen server, analytics), dan moet dit
formulier opnieuw.

## App Store: privacylabel

"Data Not Collected". Zelfde redenering als hierboven.

## Inhoudsclassificatie (IARC)

Categorie: Hulpprogramma / productiviteit. Geen geweld, seks, gokken, drugs,
grof taalgebruik, gebruikersinteractie met onbekenden of locatie delen. Wel:
"gebruikers kunnen met elkaar communiceren?" Nee (alleen eigen gezin, geen
chat). Verwachte uitkomst: PEGI 3 / Everyone.

## Doelgroep en inhoud

- Doelgroep: 18 jaar en ouder (app voor ouders). Niet aantrekkelijk voor kinderen.
- Advertenties: nee.
- Overheids-app: nee. Financiële functies: nee.
- Gezondheid (Health apps declaration): ja, welzijn: babyverzorging, slaap
  en voeding bijhouden, groeicurves. Geen medisch hulpmiddel, geen
  diagnose of behandeling. Geen Health Connect.
- Nieuws-app: nee.

## Toestemmingsverklaringen (Play Console)

**Voorgronddienst, specialUse (SyncService):**
Houdt de peer-to-peer verbinding met het eigen Wear OS-horloge van de
gebruiker open, zodat een tik op het horloge direct op de telefoon en bij
de partner staat. Er is geen server; zonder deze dienst kan het horloge niet
syncen als de telefoon-app op de achtergrond staat. De gebruiker ziet een
vaste melding en kan het uitzetten.

**Voorgronddienst, microphone en mediaPlayback (MonitorService):**
Babyfoon. Een telefoon in de babykamer neemt geluid op en stuurt het naar de
telefoon van de ouder, die het afspeelt. Beide moeten doorgaan met het
scherm uit. Start alleen als de gebruiker de babyfoon aanzet; stopt met
één tik in de melding.

**USE_FULL_SCREEN_INTENT (AlarmActivity):**
Alarm van de babyfoon: als de verbinding met de babyfoon in de babykamer
wegvalt, of als de baby huilt, moet de ouder dat meteen merken, ook met het
toestel vergrendeld. Dit is een alarm dat de gebruiker zelf aanzet,
vergelijkbaar met een wekker. Kan altijd met één knop uit.

Video's: per verklaring een opname van 30 seconden via adb screenrecord.

## Notitie voor reviewers (App access)

Geen inlog nodig. Kies op het eerste scherm "Eerst rondkijken" voor
voorbeelddata, of maak een gezin aan (lokaal, zonder account).
De horloge-app werkt na koppelen via de telefoon (Instellingen, Horloge
koppelen). Camera en huilmeldingen vereisen een Reolink-camera of Home
Assistant op het lokale netwerk; zie de video [link]. De babyfoon vereist
twee telefoons; zie de video [link].
