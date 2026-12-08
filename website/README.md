# Website

Statische website voor Babywatch (werknaam): landingspagina, privacybeleid en
support, in het Nederlands (`/`) en Engels (`/en/`). Geen build-tools nodig.

- Alle tekst staat in `build.py`. Naam, domein, uitgever en contactadres staan
  bovenaan als constanten. Aanpassen en daarna `python3 website/build.py`
  draaien maakt alle HTML opnieuw.
- Lokaal bekijken: `python3 -m http.server -d website` en open
  http://localhost:8000.
- Hosten kan op elke statische host (GitHub Pages, Netlify, Cloudflare Pages).
  Voor de stores zijn nodig: `privacy.html` (privacybeleid-URL) en
  `support.html` (support-URL).

Nog te kiezen: definitieve naam, domein, supportadres en prijs.
