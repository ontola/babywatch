# Ontwerp: een telefoon als babyfoon

Status: ontwerp, nog geen code (2026-12-06).

## Wat het doet

Je legt een oude telefoon, of de telefoon van je partner of opa, naast het
bedje en zet Babywatch daar in **babyfoonstand**. Elk ander toestel van het
gezin kan dan:

- live **meeluisteren**, ook met het scherm uit en de telefoon in je zak;
- zien of het **stil** is of dat er **geluid** of **gehuil** is, en sinds wanneer;
- terugzien **hoe vaak en hoe lang** de baby huilde, in dezelfde tijdlijn als
  de huilsensor van de Reolink;
- **luid gewaarschuwd** worden als de babyfoon wegvalt.

Eerst alleen geluid. Beeld komt later en is een aparte beslissing (zie fase 4).

De babyfoon is een extra bron in het camera-overzicht, naast Reolink en Home
Assistant: een log-entry onder de drive, zodat elk toestel hem kent.

## Keuze: Opus over Iroh, geen WebRTC

Het eerdere advies was WebRTC voor de media. Voor alleen geluid kies ik toch
voor **Opus-pakketjes over de Iroh-verbinding die de app al heeft**.

| | Opus over Iroh | WebRTC (flutter_webrtc) |
| --- | --- | --- |
| Buiten het eigen wifi | Werkt meteen: zelfde gaatjes prikken en n0-relay als de sync | Heeft een TURN-server nodig bij strenge NAT, en dat is een server |
| Inloggen en rechten | Dezelfde AUTH als de sync: alleen agents die de drive mogen lezen | Eigen koppeling van DTLS aan de agent nodig |
| Achtergrond | Opname, codering en verzending in Rust; Dart regelt alleen aan en uit | Peerconnection leeft in de Flutter-plugin, lastiger met scherm uit |
| Omvang app | Een paar honderd kB (libopus) | Ongeveer 10 tot 20 MB per architectuur |
| Wat we zelf bouwen | Jitterbuffer, pakketverlies (Opus heeft PLC en FEC ingebouwd) | Niets |
| Echo-onderdrukking | Niet nodig: het geluid gaat één kant op | Ingebouwd, maar overbodig |

De doorslag: een babyfoon praat maar één kant op, mag 300 ms vertraging
hebben en heeft maar 24 kbit/s nodig. Dan is het lastige deel van WebRTC
(echo, tweerichtingsgesprek, bitrate-aanpassing voor video) overbodig, terwijl
het wel een tweede netwerkstack en een TURN-server meebrengt. Met Iroh blijft
er één verbinding, één rechtenmodel en geen server.

Voor **beeld** kan de afweging later anders uitvallen (zie fase 4).

## Hoe het werkt

### Rollen

- **Babyfoon**: het toestel bij het bedje. Neemt op, meet het geluidsniveau,
  herkent huilen, codeert naar Opus en verstuurt.
- **Luisteraar**: elk ander toestel van het gezin. Kan meeluisteren, of alleen
  het niveau en de meldingen volgen.

Meerdere luisteraars tegelijk mag. De babyfoon stuurt elk zijn eigen stroom
(bij 24 kbit/s is dat geen probleem).

### Een vreemde telefoon koppelen

1. Op de vreemde telefoon: Babywatch installeren en *Gebruik als babyfoon*
   kiezen.
2. Een ouder scant de QR met de bestaande gezinsuitnodiging. De babyfoon
   krijgt een eigen agent met de naam van het toestel ("Babyfoon opa").
3. Op het einde: *Stoppen en gezin vergeten* wist de lokale store en de
   sleutel. Ouders kunnen de agent ook zelf intrekken in het camera-overzicht.

De babyfoon hoeft niet de hele app te tonen: in babyfoonstand ziet het scherm
alleen een donker scherm met het niveau, de batterij en de knop om te stoppen.

### Verbinding

Een nieuw Iroh-protocol naast de sync, op hetzelfde endpoint:
ALPN `babywatch/monitor/1`. De luisteraar belt de babyfoon (het node-ID staat
in de log-entry). Per verbinding:

- **Stuurstroom** (betrouwbaar, bidirectioneel): eerst AUTH zoals bij de sync
  (getekend door de agent, gebonden aan `drive#nodeId`), daarna
  `luisteren aan/uit`, en elke seconde een **hartslag** van de babyfoon met
  niveau, toestand (stil, geluid, huilt), batterij, laden ja/nee en temperatuur.
- **Geluid** als QUIC-datagrammen (onbetrouwbaar, geen wachten op verloren
  pakketjes): per 20 ms een Opus-frame met volgnummer en tijdstempel, ongeveer
  60 bytes. Mono, 16 kHz, 24 kbit/s, FEC aan.

De babyfoon codeert alleen als minstens één luisteraar *luisteren aan* heeft.
Het niveau meten gaat altijd door. Dat spaart batterij en data: een luisteraar
die alleen het niveau volgt, kost bijna niets.

Verbruik bij meeluisteren: ongeveer 11 MB per uur per luisteraar, dus
ongeveer 100 MB per nacht. Op wifi verwaarloosbaar; over mobiel data even
melden.

### Waar de code komt

- **atomic_lib** (PR op atomic-server, generiek voor alle Atomic-apps): een
  manier om een extra ALPN aan te melden op het bestaande endpoint, plus een
  functie die een verbinding met een peer van de drive opent en de AUTH
  afhandelt. In Dart via atomic_store_flutter: *open een stroom naar peer X*,
  *stuur datagram*, *ontvang datagrammen*. Nu kent de Router alleen
  `atomic/1`.
- **babywatch core** (Rust): opname en weergave (cpal, AAudio op Android,
  CoreAudio op iOS), Opus (libopus), niveaumeting, huildetectie en de
  jitterbuffer (vast 200 ms, met Opus-PLC voor gaten).
- **app** (Dart): de glue tussen die twee (50 kleine pakketjes per seconde,
  makkelijk voor Dart), de schermen, en de foreground service.

Kanttekening: de Iroh-node zit in de native lib van atomic_store_flutter en de
audio in de babywatch-bridge, dus Dart zit ertussen en moet blijven draaien met
het scherm uit. Op Android gebeurt dat met een foreground service die de
Flutter-engine vasthoudt. Blijkt dat onbetrouwbaar, dan voegen we de twee
native libs samen (zoals op het horloge al gebeurt).

### Huildetectie

- **Fase 1, niveau.** Ruisvloer meten over de laatste minuten. Meer dan 15 dB
  erboven gedurende 3 seconden is *geluid*. Langer dan 10 seconden geluid met
  korte pauzes is *huilt*. Na 30 seconden stil is het weer *stil*. Eerlijk
  benoemen: dit is "geluid", geen echte huilherkenning.
- **Fase 3, model.** Een klein on-device model, bijvoorbeeld YAMNet
  (Apache 2.0, heeft de klasse "Baby cry, infant cry"), elke seconde op het
  laatste stuk geluid. Dat onderscheidt huilen van een dichtslaande deur of
  pratende ouders.

### Wat er in Atomic komt

Alleen toestandswijzigingen, nooit geluid of niveaus per seconde:

- `kind=monitor`: de babyfoon zelf (naam, node-ID, wie hem koppelde), in
  hetzelfde log als de camera's.
- `kind=cry`: een huilperiode met begin, einde, piekniveau en bron. Ook
  *geluid*-periodes, als je die wilt zien.
- `kind=monitor_lost`: periode dat de babyfoon niet bereikbaar was.

Zo synct de huilgeschiedenis vanzelf naar elk toestel, ook naar wie niet
luisterde, en kan `CryHistory` (nu alleen de HA-sensor) beide bronnen in
dezelfde tijdlijn tonen.

### Betrouwbaarheid

Een stille babyfoon is erger dan geen babyfoon. Daarom:

- **Geen hartslag 10 seconden lang**: de luisteraar geeft een luid alarm
  (Android-alarmkanaal, dus ook bij stil-modus), en het horloge trilt.
  Eén druk op *Ik weet het* zet het uit; zodra de babyfoon terug is, gaat
  een gewone melding af.
- **Babyfoon niet aan de lader of batterij onder 20%**: waarschuwing bij de
  luisteraars.
- **Microfoon kwijt** (telefoongesprek, andere app): de babyfoon meldt het in
  de hartslag, de luisteraar toont het meteen.
- **Babyfoonstand blijft aan** na een herstart van de app (onthouden, en bij
  Android-boot opnieuw starten als de gebruiker dat toestaat).
- Duidelijk in de app: dit is een hulpmiddel, geen medisch apparaat.

### Horloge

Het horloge luistert zelf mee, zonder de telefoon ertussen: het belt de
babyfoon over Iroh op hetzelfde kanaal (`babywatch/monitor/1`, via `AppLink`
in de Rust-kern), vraagt om geluid en speelt de µ-law af in een
voorgronddienst, dus ook met het scherm uit. Valt de hartslag 10 seconden
weg, dan trilt het horloge door tot je *Alarm uit* tikt of de babyfoon terug
is. Op dezelfde manier speelt het alleen het geluid van de camera af (RTSP of
HLS, video uitgeschakeld), met de wifi aangevraagd zolang je luistert.

## Fases

1. **Fundament (atomic-server-PR).** Extra ALPN op het endpoint, stroom met
   AUTH naar een peer van de drive, Dart-API. Test met twee nodes in de
   CLI van `core`.
2. **Meeluisteren.** Babyfoonstand en luisteren op Android, niveaumeter,
   stil/geluid, hartslag en verbindingsalarm, koppelen van een vreemde
   telefoon, `kind=monitor` in het camera-overzicht. Eerst testen op hetzelfde
   wifi, daarna via 4G (gaat via de n0-relay, zonder extra werk).
3. **Geschiedenis en meldingen.** Huilperiodes in het log, tijdlijn samen met
   de Reolink-sensor, melding *huilt* voor wie niet luistert, status en
   trilling op het horloge, iPhone als luisteraar en als babyfoon.
4. **Betere huilherkenning.** YAMNet op de babyfoon.
5. **Beeld (later, aparte beslissing).** Opties: H.264 via de hardware-encoder
   over een Iroh-stroom, of WebRTC met signalering over Iroh. Dan opnieuw
   afwegen, want bij video wegen bitrate-aanpassing en de TURN-vraag zwaarder.

## Risico's

- **Android doodt de babyfoon.** Xiaomi (MIUI/HyperOS) en Samsung stoppen
  achtergrondapps agressief. Nodig: foreground service van het type
  `microphone`, gestart vanuit het zichtbare scherm (verplicht sinds
  Android 14), uitzondering op batterijoptimalisatie, en op Xiaomi de
  autostart-toestemming. De wizard moet daar stap voor stap doorheen leiden.
  Het verbindingsalarm vangt het op, maar het moet zelden gebeuren.
- **Dart in de achtergrond.** Zie de kanttekening bij *Waar de code komt*.
- **Relay als het direct niet lukt.** Dan loopt het geluid via de n0-relay:
  meer vertraging en afhankelijk van een externe dienst. Zelf een iroh-relay
  draaien kan later, bijvoorbeeld naast atomic.place.
- **Warmte en batterij.** Een oude telefoon die een hele nacht opneemt en
  codeert, moet aan de lader. Scherm zwart, codering alleen als iemand
  luistert.
- **Valse alarmen.** Niveaudetectie reageert ook op een wasmachine of een
  pratende ouder. Daarom in fase 1 "geluid" noemen en drempels instelbaar
  maken.
- **Privacy.** Een microfoon die altijd openstaat in andermans telefoon.
  Alleen agents met leesrecht op de drive kunnen luisteren, het geluid wordt
  nergens opgeslagen, en de babyfoon toont altijd wie er meeluistert.
