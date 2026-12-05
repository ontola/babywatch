# Camera via Home Assistant

Babywatch praat niet zelf met de Reolink-camera. Home Assistant doet dat al,
en de app haalt beelden op via de lokale HA-API. Dat werkt alleen thuis, en dat
is ook de bedoeling.

## Wat je nodig hebt

1. De [Reolink-integratie](https://www.home-assistant.io/integrations/reolink/)
   met je camera erin. Die levert een `camera.`-entity, bijvoorbeeld
   `camera.kinderkamer_fluent`, plus sensoren voor beweging (en bij sommige
   modellen geluid of huilen).
2. Een long-lived access token: in HA via je profiel, tabblad Beveiliging,
   onderaan "Langlevende toegangstokens".
3. In de Babywatch-app onder Instellingen: het HA-adres
   (bijvoorbeeld `http://homeassistant.local:8123`), het token en de entity.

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
