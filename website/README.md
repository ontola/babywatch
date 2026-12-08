# Website

Statische website, live op https://babywatch.ontola.io (GitHub Pages). Elke
push naar `main` die `website/` raakt, bouwt en publiceert hem via
`.github/workflows/website.yml`.

## Opbouw

| Pad | Wat |
| --- | --- |
| `i18n/<taal>.json` | Alle teksten, één bestand per taal. `nl` staat in de root, andere talen in `/<taal>/`. |
| `templates/*.html` | De opbouw van de pagina's, met `{{sleutel}}` waar tekst komt. |
| `build.py` | Bouwt `dist/`. Naam, domein, uitgever en contactadres staan bovenaan in `CONFIG`. |
| `assets/screens/` | Echte screenshots; verschijnen vanzelf in de galerij (lijst `SCREENS` in build.py). |
| `assets/photos/` | Foto's van mensen; zie `PROMPTS.md`. |

## Vertalen

1. Kopieer `i18n/en.json` naar bv. `i18n/de.json`.
2. Zet `_language` op `{"code": "de", "name": "Deutsch"}` en vertaal de waarden.
   Laat de sleutels, `{brand}`-achtige plaatshouders en HTML-tags staan.
3. Ontbrekende sleutels vallen terug op het Engels (build.py meldt welke).

Het formaat (platte JSON) werkt ook met vertaaltools als Weblate of Crowdin.

## Lokaal bekijken

```sh
python3 website/build.py
python3 -m http.server -d website/dist
```

In Nederlandse teksten nooit em-dashes; de build controleert dat.
