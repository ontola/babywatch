#!/usr/bin/env python3
"""Bouwt de statische website uit templates/ en i18n/.

- templates/*.html: de opbouw van elke pagina, met {{sleutel}} op de plek van tekst.
- i18n/<taal>.json: alle teksten per taal. Een nieuwe taal toevoegen = en.json
  kopiëren naar bv. de.json, "_language" aanpassen en de teksten vertalen.
  Ontbreekt een sleutel, dan valt de site terug op het Engels.
- Teksten mogen {brand}, {publisher}, {publisher_url}, {contact} en {source_url}
  bevatten; die komen uit CONFIG hieronder.

Draai `python3 website/build.py`. De HTML komt in website/dist/ (niet
ingecheckt; de GitHub-workflow bouwt en publiceert hem).
"""
import json
import re
import shutil
from pathlib import Path

CONFIG = {
    "brand": "Babywatch",                      # werknaam, nog niet definitief
    "domain": "https://babywatch.ontola.io",
    "publisher": "Ontola B.V.",
    "publisher_url": "https://ontola.io",
    "source_url": "https://github.com/ontola/babywatch",
    "contact": "support@ontola.io",            # TODO: definitief supportadres
}
DEFAULT_LANG = "nl"      # staat in de root; andere talen in /<taal>/
FALLBACK_LANG = "en"

SRC = Path(__file__).parent
DIST = SRC / "dist"
PAGES = {"index.html": "home", "privacy.html": "privacy", "support.html": "support"}

# Echte screenshots in assets/screens/ (naam zonder extensie, vorm). Bijschrift: i18n-sleutel screens.<naam>.
SCREENS = [("tablet-landscape", "tablet"), ("phone-home", "phone"), ("phone-monitor", "phone"),
           ("watch", "watch"), ("analyse", "phone")]
# Foto's in assets/photos/. Bijschrift: i18n-sleutel photos.<naam>. Zie assets/photos/PROMPTS.md.
PHOTOS = ["nacht", "samen", "babyfoon"]


def load_langs():
    langs = {}
    for f in sorted((SRC / "i18n").glob("*.json")):
        data = json.loads(f.read_text(encoding="utf-8"))
        langs[data["_language"]["code"]] = data
    # standaardtaal eerst
    return dict(sorted(langs.items(), key=lambda kv: kv[0] != DEFAULT_LANG))


def find_asset(folder, name):
    for ext in ("webp", "jpg", "png"):
        if (SRC / "assets" / folder / f"{name}.{ext}").exists():
            return f"assets/{folder}/{name}.{ext}"
    return None


def fill(text):
    return re.sub(r"\{(\w+)\}", lambda m: CONFIG.get(m.group(1), m.group(0)), text)


class Translator:
    def __init__(self, langs, code):
        self.t, self.fb, self.code = langs[code], langs[FALLBACK_LANG], code

    def __call__(self, key):
        if key in self.t:
            return fill(self.t[key])
        if key in self.fb:
            print(f"  ! {self.code}: '{key}' ontbreekt, Engels gebruikt")
            return fill(self.fb[key])
        raise KeyError(key)


def gallery(tr, root):
    items = []
    for name, kind in SCREENS:
        src = find_asset("screens", name)
        if src:
            cap = tr(f"screens.{name}")
            items.append(f'<figure class="shot shot-{kind}"><img src="{root}{src}" alt="{cap}" loading="lazy">'
                         f'<figcaption>{cap}</figcaption></figure>')
    if not items:
        return ""
    return (f'<section id="screens"><div class="wrap"><h2>{tr("screens.title")}</h2>'
            f'<div class="gallery">{"".join(items)}</div></div></section>')


def photos(tr, root):
    items = []
    for name in PHOTOS:
        src = find_asset("photos", name)
        if src:
            items.append(f'<figure class="photo"><img src="{root}{src}" alt="" loading="lazy">'
                         f'<figcaption>{tr(f"photos.{name}")}</figcaption></figure>')
    if not items:
        return ""
    return f'<section class="photos"><div class="wrap"><div class="photo-grid">{"".join(items)}</div></div></section>'


def lang_prefix(code):
    return "" if code == DEFAULT_LANG else f"{code}/"


GITHUB_SVG = ('<svg viewBox="0 0 16 16" width="16" height="16" fill="currentColor" aria-hidden="true"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"/></svg>')


def layout(langs, code, file, page, body, tr):
    root = "" if code == DEFAULT_LANG else "../"
    home = "" if page == "home" else "index.html"
    current = ' aria-current="page"' if page == "support" else ""
    nav = (f'<a href="{home}#{tr("anchor.features")}" class="hide-sm">{tr("nav.features")}</a>'
           f'<a href="{home}#privacy" class="hide-sm">{tr("nav.privacy")}</a>'
           f'<a href="support.html"{current}>{tr("nav.support")}</a>'
           f'<a class="gh" href="{CONFIG["source_url"]}" title="GitHub">{GITHUB_SVG}<span>GitHub</span></a>')
    switch = "".join(
        f'<a class="lang" href="{root}{lang_prefix(c)}{file}" hreflang="{c}" lang="{c}">{l["_language"]["name"]}</a>'
        for c, l in langs.items() if c != code)
    dom = CONFIG["domain"]
    alternates = "\n".join(f'<link rel="alternate" hreflang="{c}" href="{dom}/{lang_prefix(c)}{file}">' for c in langs)
    title, desc = tr(f"meta.{page}.title"), tr(f"meta.{page}.description")
    return f"""<!DOCTYPE html>
<html lang="{code}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="{desc}">
<meta property="og:title" content="{title}">
<meta property="og:description" content="{desc}">
<meta property="og:image" content="{dom}/assets/icon.png">
<meta name="theme-color" content="#16191e">
<link rel="canonical" href="{dom}/{lang_prefix(code)}{file}">
{alternates}
<link rel="icon" href="{root}assets/favicon.png">
<link rel="apple-touch-icon" href="{root}assets/apple-touch-icon.png">
<link rel="stylesheet" href="{root}style.css">
<script defer src="https://stats.ontola.io/script.js" data-website-id="44300a40-cdd3-49e7-a589-c1082f635a83" data-domains="babywatch.ontola.io" data-exclude-search="true"></script>
</head>
<body>
<header class="site"><div class="wrap">
  <a class="brand" href="index.html"><img src="{root}assets/icon.png" alt="">{CONFIG["brand"]}</a>
  <nav>{nav}{switch}</nav>
</div></header>
<main>
{body}
</main>
<footer class="site"><div class="wrap">
  <span>&copy; 2026 {CONFIG["publisher"]}. {tr("footer.made_by")}</span>
  <nav><a href="privacy.html">{tr("footer.privacy")}</a><a href="support.html">{tr("footer.support")}</a><a href="{CONFIG["source_url"]}">GitHub</a></nav>
</div></footer>
</body>
</html>
"""


def main():
    langs = load_langs()
    if DIST.exists():
        shutil.rmtree(DIST)
    DIST.mkdir()
    shutil.copy(SRC / "style.css", DIST / "style.css")
    shutil.copytree(SRC / "assets", DIST / "assets", ignore=shutil.ignore_patterns("*.md"))
    (DIST / "CNAME").write_text(CONFIG["domain"].split("//", 1)[1] + "\n")
    for code in langs:
        tr = Translator(langs, code)
        root = "" if code == DEFAULT_LANG else "../"
        for file, page in PAGES.items():
            body = (SRC / "templates" / f"{page}.html").read_text(encoding="utf-8")
            body = body.replace("<!--gallery-->", gallery(tr, root)).replace("<!--photos-->", photos(tr, root))
            body = body.replace("{{root}}", root).replace("{{source_url}}", CONFIG["source_url"]).replace("{{github}}", GITHUB_SVG)
            body = re.sub(r"\{\{([\w.-]+)\}\}", lambda m: tr(m.group(1)), body)
            html = layout(langs, code, file, page, body, tr)
            if code == "nl":
                assert "—" not in html, f"em-dash in nl/{file}"
            out = DIST / lang_prefix(code) / file
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(html, encoding="utf-8")
        print(f"{code}: {len(PAGES)} pagina's")


if __name__ == "__main__":
    main()
