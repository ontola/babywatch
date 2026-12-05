# Camera via Home Assistant

Babywatch praat niet zelf met de Reolink-camera. Home Assistant doet dat al,
en de app haalt beelden op via de lokale HA-API. Dat werkt alleen thuis, en dat
is ook de bedoeling.

## Koppelen

Alleen de [Reolink-integratie](https://www.home-assistant.io/integrations/reolink/)
moet in HA staan. Daarna in de app: Instellingen, *Camera koppelen*:

1. **Zoeken.** De app vindt Home Assistant zelf op het thuiswifi (mDNS
   `_home-assistant._tcp`, plus `homeassistant.local:8123`). Een adres
   intypen kan nog als terugvaloptie.
2. **Inloggen.** Het gewone inlogscherm van HA opent in de app. Babywatch
   gebruikt de IndieAuth-flow van HA met een loopback-adres op de telefoon als
   `client_id` (met PKCE), en maakt daarna zelf een langlevend token
   "Babywatch" aan. Intrekken kan in je HA-profiel onder Beveiliging.
3. **Camera kiezen** op beeld. Heeft de camera huildetectie, dan zie je dat
   erbij staan.
4. **Uitsnede** op het bedje (zie hieronder).

Het token en de camera gaan daarna vanzelf mee naar het horloge.

## Huildetectie

Reolink-camera's met huildetectie krijgen in HA een `binary_sensor` (zoals
`binary_sensor.kinderkamer_baby_crying`). De app zoekt die bij de gekozen
camera. Huilt de baby, dan toont de telefoon bovenaan "Baby huilt" en krijgt
het camerabeeld op de watchface een rode rand.

De app ververst elke seconde een snapshot via `/api/camera_proxy/<entity>` en
toont alleen de uitsnede rond het bedje. HA gebruikt daarvoor de ingebouwde
[go2rtc](https://www.home-assistant.io/integrations/go2rtc/), dus er hoeft
niets extra's te draaien.

## Uitsnede

De eerste keer zoekt de app zelf het bedje: hij neemt zes snapshots en kijkt
waar steeds kleine bewegingen zijn (ademen, armpjes). Dat gebied, met marge, is
het voorstel. Daarna schuif en knijp je het kader bij. Er gaat geen beeld naar
de cloud.

## Meldingen (volgende stap)

Een automation in HA kan bij beweging of geluid een melding sturen naar de
HA-app op telefoon en horloge. Een voorbeeld staat in `automation.yaml`.
