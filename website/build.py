#!/usr/bin/env python3
"""Bouwt de statische website (NL en EN) uit deze ene file.

Naam, domein of contactadres veranderen? Pas de constanten hieronder aan en
draai `python3 website/build.py`. Alle HTML-bestanden worden opnieuw gemaakt.
"""
from pathlib import Path

BRAND = "Babywatch"            # werknaam, nog niet definitief
DOMAIN = ""                    # bv. "https://babywatch.app" zodra gekozen
PUBLISHER = "Ontola B.V."
PUBLISHER_URL = "https://ontola.io"
SOURCE_URL = ""                # bv. "https://github.com/ontola/babywatch" zodra de repo openbaar is
CONTACT = "support@ontola.io"  # TODO: definitief supportadres
UPDATED_NL = "8 december 2026"
UPDATED_EN = "8 December 2026"

OUT = Path(__file__).parent

SRC_NL = f' <a href="{SOURCE_URL}">Bekijk de broncode</a>.' if SOURCE_URL else ""
SRC_EN = f' <a href="{SOURCE_URL}">View the source code</a>.' if SOURCE_URL else ""

# Iconen (eigen eenvoudige lijntekeningen, 24x24)
I = {
    "bottle": '<path d="M9 2h6M10 2v3l-2 3v12a2 2 0 0 0 2 2h4a2 2 0 0 0 2-2V8l-2-3V2M8 12h8M8 16h8"/>',
    "moon": '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/>',
    "sun": '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
    "diaper": '<path d="M3 7h18v3a9 9 0 0 1-18 0z"/><path d="M8 7v3a4 4 0 0 0 8 0V7"/>',
    "watch": '<circle cx="12" cy="12" r="6"/><path d="M9 6.5 10 2h4l1 4.5M9 17.5l1 4.5h4l1-4.5M12 9v3l2 1"/>',
    "phone": '<rect x="6" y="2" width="12" height="20" rx="2.5"/><path d="M11 18h2"/>',
    "tablet": '<rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M11 17h2"/>',
    "camera": '<rect x="2" y="6" width="14" height="12" rx="2"/><path d="m16 10 6-3v10l-6-3z"/>',
    "mic": '<rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v4"/>',
    "bell": '<path d="M6 8a6 6 0 0 1 12 0c0 7 3 8 3 8H3s3-1 3-8M10 20a2 2 0 0 0 4 0"/>',
    "sync": '<path d="M4 12a8 8 0 0 1 14-5.3L20 9M20 4v5h-5M20 12a8 8 0 0 1-14 5.3L4 15M4 20v-5h5"/>',
    "lock": '<rect x="4" y="10" width="16" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/>',
    "chart": '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
    "users": '<circle cx="9" cy="8" r="3.5"/><path d="M2 20a7 7 0 0 1 14 0M16 4.5a3.5 3.5 0 0 1 0 7M18 14a6 6 0 0 1 4 6"/>',
    "widget": '<rect x="3" y="3" width="8" height="8" rx="2"/><rect x="13" y="3" width="8" height="8" rx="2"/><rect x="3" y="13" width="8" height="8" rx="2"/><rect x="13" y="13" width="8" height="8" rx="2"/>',
}


def icon(name):
    return (f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" '
            f'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{I[name]}</svg>')


def ring(kind, ic, label, pct, big=False):
    cls = f"ring {kind}" + (" big" if big else "")
    return f'<div class="{cls}" style="--p:{pct}"><span>{icon(ic)}{label}</span></div>'


T = {
    "nl": {
        "lang": "nl",
        "root": "",
        "other": "en/",
        "other_label": "English",
        "nav": [("#functies", "Functies"), ("#privacy", "Privacy"), ("support.html", "Support")],
        "foot": [("privacy.html", "Privacybeleid"), ("support.html", "Support en contact")],
        "foot_by": f'Gemaakt door <a href="{PUBLISHER_URL}">{PUBLISHER}</a> in Nederland.',
        "title": f"{BRAND}: babylogboek voor je horloge, telefoon en tablet",
        "desc": f"{BRAND} houdt voeding, slaap en luiers bij met één tik op je horloge, telefoon of tablet. "
                "Met babyfoon, camerabeeld en huilmeldingen. Synct tussen ouders zonder server en zonder account.",
    },
    "en": {
        "lang": "en",
        "root": "../",
        "other": "../",
        "other_label": "Nederlands",
        "nav": [("#features", "Features"), ("#privacy", "Privacy"), ("support.html", "Support")],
        "foot": [("privacy.html", "Privacy policy"), ("support.html", "Support and contact")],
        "foot_by": f'Made by <a href="{PUBLISHER_URL}">{PUBLISHER}</a> in the Netherlands.',
        "title": f"{BRAND}: baby log for your watch, phone and tablet",
        "desc": f"{BRAND} tracks feeds, sleep and diapers with one tap on your watch, phone or tablet. "
                "With a baby monitor, camera view and cry alerts. Syncs between parents without a server or account.",
    },
}


def page(lang, path, title, desc, body, current=None):
    t = T[lang]
    r = t["root"]
    home = "index.html" if lang == "nl" else "index.html"
    nav = "".join(
        f'<a href="{(home if h.startswith("#") and current != "home" else "")}{h}"'
        f'{" aria-current=\"page\"" if h == current else ""}'
        f'{" class=\"hide-sm\"" if h.startswith("#") else ""}>{label}</a>'
        for h, label in t["nav"]
    )
    other_href = t["other"] + Path(path).name
    foot = "".join(f'<a href="{h}">{label}</a>' for h, label in t["foot"])
    canonical = f'<link rel="canonical" href="{DOMAIN}/{path}">' if DOMAIN else ""
    alt_path = (("en/" if lang == "nl" else "") + Path(path).name)
    alternate = f'<link rel="alternate" hreflang="{"en" if lang == "nl" else "nl"}" href="{DOMAIN}/{alt_path}">' if DOMAIN else ""
    return f"""<!DOCTYPE html>
<html lang="{t["lang"]}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="{desc}">
<meta property="og:title" content="{title}">
<meta property="og:description" content="{desc}">
<meta name="theme-color" content="#16191e">
{canonical}{alternate}
<link rel="icon" href="{r}assets/favicon.png">
<link rel="apple-touch-icon" href="{r}assets/apple-touch-icon.png">
<link rel="stylesheet" href="{r}style.css">
</head>
<body>
<header class="site"><div class="wrap">
  <a class="brand" href="index.html"><img src="{r}assets/icon.png" alt="">{BRAND}</a>
  <nav>{nav}<a class="lang" href="{other_href}" hreflang="{"en" if lang == "nl" else "nl"}">{t["other_label"]}</a></nav>
</div></header>
<main>
{body}
</main>
<footer class="site"><div class="wrap">
  <span>&copy; 2026 {PUBLISHER}. {t["foot_by"]}</span>
  <nav>{foot}</nav>
</div></footer>
</body>
</html>
"""


def devices(day, r=""):
    w = find_asset("screens", "watch")
    watch_img = f'<img class="watch-img" src="{r}{w}" alt="">' if w else ""
    return f"""
<div class="devices" aria-hidden="true">
  <div class="watch">
    {watch_img}
    <div class="crib"></div>
    <div class="time">14:33</div>
    <div class="date">{day}</div>
    <div class="buttons">
      {ring("food", "bottle", "2u 10m" if day.startswith("za") else "2h 10m", 72)}
      {ring("sleep", "moon", "45m", 40)}
      {ring("diaper", "diaper", "1u 5m" if day.startswith("za") else "1h 5m", 25)}
    </div>
  </div>
  <div class="phone">
    <div class="cam"></div>
    <div class="row"><b>{"Eten" if day.startswith("za") else "Feeding"}</b><i class="dots"></i>{ring("food", "bottle", "2u" if day.startswith("za") else "2h", 72)}</div>
    <div class="row"><b>{"Luier" if day.startswith("za") else "Diaper"}</b><i class="dots"></i>{ring("diaper", "diaper", "1u" if day.startswith("za") else "1h", 25)}</div>
    <div class="row"><b>{"Slapen" if day.startswith("za") else "Sleep"}</b><i class="dots"></i>{ring("sleep", "moon", "45m", 40)}</div>
  </div>
</div>"""


def find_asset(folder, name):
    for ext in ("webp", "jpg", "png"):
        p = OUT / "assets" / folder / f"{name}.{ext}"
        if p.exists():
            return f"assets/{folder}/{name}.{ext}"
    return None


# Echte screenshots: (bestandsnaam zonder extensie, NL-bijschrift, EN-bijschrift, vorm)
SCREENS = [
    ("tablet-landscape", "Tablet: camera groot naast de knoppen", "Tablet: large camera view next to the buttons", "tablet"),
    ("phone-home", "Telefoon: camera, knoppen en ritme", "Phone: camera, buttons and rhythm", "phone"),
    ("phone-monitor", "Babyfoon op je telefoon", "Baby monitor on your phone", "phone"),
    ("watch", "Wijzerplaat met het bedje als achtergrond", "Watch face with the crib as background", "watch"),
    ("analyse", "Analyse: slaap, eten en luiers per dag", "Insights: sleep, feeds and diapers per day", "phone"),
]

# Foto's van mensen (AI-gegenereerd mag): (bestandsnaam, NL-bijschrift, EN-bijschrift)
PHOTOS = [
    ("nacht", "Midden in de nacht, één tik op je pols.", "In the middle of the night, one tap on your wrist."),
    ("samen", "Jullie zien allebei hetzelfde, meteen.", "You both see the same thing, instantly."),
    ("babyfoon", "Een oude telefoon wordt de babyfoon.", "An old phone becomes the baby monitor."),
]


def gallery(lang, r):
    items = []
    for name, nl, en, kind in SCREENS:
        src = find_asset("screens", name)
        if src:
            cap = nl if lang == "nl" else en
            items.append(f'<figure class="shot shot-{kind}"><img src="{r}{src}" alt="{cap}" loading="lazy"><figcaption>{cap}</figcaption></figure>')
    if not items:
        return ""
    h = "Zo ziet het eruit" if lang == "nl" else "This is what it looks like"
    return f'\n<section id="screens"><div class="wrap"><h2>{h}</h2><div class="gallery">{"".join(items)}</div></div></section>\n'


def photos(lang, r):
    items = []
    for name, nl, en in PHOTOS:
        src = find_asset("photos", name)
        if src:
            cap = nl if lang == "nl" else en
            items.append(f'<figure class="photo"><img src="{r}{src}" alt="" loading="lazy"><figcaption>{cap}</figcaption></figure>')
    if not items:
        return ""
    return f'\n<section class="photos"><div class="wrap"><div class="photo-grid">{"".join(items)}</div></div></section>\n'


def arrange(body, lang):
    """Zet de secties van de homepage in de gewenste volgorde en wisselt de achtergrond af."""
    r = "" if lang == "nl" else "../"
    parts = body.split("\n<section")
    head, secs = parts[0], ["<section" + p for p in parts[1:]]
    hero, buttons, screens, monitor, privacy, faq = secs
    order = [hero, monitor, photos(lang, r), buttons, gallery(lang, r), screens, privacy, faq]
    out, n = [], 0
    for sec in order:
        if not sec.strip():
            continue
        sec = sec.strip().replace(' class="alt"', "", 1)
        if n % 2 == 1 and not sec.startswith('<section class="photos"'):
            sec = sec.replace("<section", '<section class="alt"', 1) if 'class="' not in sec.split(">", 1)[0] else sec
        out.append(sec)
        n += 1
    return head + "\n" + "\n\n".join(out)


def card(ic, title, text, kind=""):
    return f'<div class="card"><div class="icon {kind}">{icon(ic)}</div><h3>{title}</h3><p>{text}</p></div>'


# ---------------------------------------------------------------- NL
HOME_NL = f"""
<section class="hero"><div class="wrap">
  <div>
    <h1>Eén tik op je pols. Jullie weten allebei hoe het gaat.</h1>
    <p class="lead">{BRAND} houdt voeding, slaap en luiers bij voor twee ouders. Op je horloge, telefoon en tablet,
    met babyfoon en camerabeeld. Gratis en open source. Alles blijft bij jullie: geen account, geen server, geen reclame.</p>
    <div class="badges">
      <a class="btn" href="#functies">Bekijk de functies</a>
      <a class="btn ghost" href="privacy.html">Privacy</a>
    </div>
    <p class="soon">Binnenkort in Google Play voor Android en Wear OS. iPhone volgt.</p>
  </div>
  {devices("za 5 dec")}
</div></section>

<section id="functies" class="alt"><div class="wrap">
  <h2>Drie knoppen die meedenken</h2>
  <p class="section-lead">Elke knop laat zien hoe lang het geleden is en logt met één tik. De ring eromheen loopt vol
  naarmate het weer tijd wordt, op basis van jullie eigen ritme.</p>
  <div class="split">
    <div class="trio">
      {ring("food", "bottle", "2u 10m", 72, True)}
      {ring("sleep", "sun", "1u 20m", 55, True)}
      {ring("diaper", "diaper", "4u 30m", 92, True)}
    </div>
    <div class="legend">
      <div>{ring("food", "bottle", "", 72)}<span><b>Eten.</b> Tijd sinds de laatste voeding. Tik: heeft nu gegeten.</span></div>
      <div>{ring("sleep", "moon", "", 55)}<span><b>Slapen.</b> Maan als de baby slaapt, zon als die wakker is. Tik wisselt.</span></div>
      <div>{ring("diaper", "diaper", "", 92)}<span><b>Luier.</b> Tijd sinds de laatste verschoning. Tik: nu verschoond.</span></div>
    </div>
  </div>
</div></section>

<section><div class="wrap">
  <h2>Op elk scherm dat je bij de hand hebt</h2>
  <p class="section-lead">Midden in de nacht, met een baby op je arm. Daarom werkt {BRAND} overal hetzelfde, met dezelfde knoppen.</p>
  <div class="grid">
    {card("watch", "Wear OS-horloge en wijzerplaat", "Een echte wijzerplaat met de tijd, het camerabeeld van het bedje en de drie knoppen. Loggen zonder je telefoon te pakken, met een trilling als bevestiging.", "")}
    {card("phone", "Telefoon", "Tijdlijn van vandaag, behoeftemeters, slaap in de laatste 6 en 24 uur en een widget op je startscherm die direct logt.", "sleep")}
    {card("tablet", "Tablet", "Groot camerabeeld naast de knoppen en de tijdlijn. Handig op de commode of naast het bed.", "diaper")}
    {card("chart", "Inzicht in het ritme", "Zie wanneer de baby slaapt en eet over de dag, en hoe het ritme verandert. Een hulpmiddel, geen medisch advies.", "")}
    {card("users", "Samen met je partner", "Nodig de andere ouder uit met één uitnodiging. Jullie zien allebei alles meteen, en wie wat logde.", "sleep")}
    {card("widget", "Snel corrigeren", "Iets te vroeg getikt? Ongedaan maken, of de tijd met een paar tikken aanpassen.", "diaper")}
  </div>
</div></section>

<section class="alt"><div class="wrap">
  <div class="split">
    <div>
      <h2>Babyfoon, camera en huilmeldingen</h2>
      <p class="section-lead" style="margin-bottom:20px">Gebruik een oude telefoon als babyfoon en kijk mee via je eigen camera.</p>
      <ul>
        <li><b>Babyfoon:</b> zet een reservetelefoon bij het bedje. Luister mee op je telefoon, tablet of horloge.</li>
        <li><b>Camera:</b> koppel je Reolink-camera direct of via Home Assistant. De app vindt hem zelf, je hoeft geen adressen in te typen.</li>
        <li><b>Huilmeldingen:</b> hoort de camera of babyfoon huilen, dan krijg je een melding. Een alarm kun je altijd zien en uitzetten.</li>
        <li><b>Alleen thuis:</b> beeld en geluid gaan rechtstreeks tussen jullie apparaten en nooit langs ons.</li>
      </ul>
    </div>
    <div class="grid" style="grid-template-columns:1fr">
      {card("mic", "Babyfoon", "Geluid live en versleuteld van de babyfoon naar jullie apparaten. Je ziet meteen of de verbinding wegvalt.", "sleep")}
      {card("camera", "Camerabeeld", "Automatisch ingezoomd op het bedje, ook als achtergrond van je wijzerplaat.", "diaper")}
      {card("bell", "Meldingen", "Huilen, babyfoon kwijt of tijd voor de volgende voeding: je hoort het op tijd.", "")}
    </div>
  </div>
</div></section>

<section id="privacy"><div class="wrap">
  <div class="split">
    <div>
      <h2>Synchroniseert zonder server</h2>
      <p class="section-lead" style="margin-bottom:20px">Je gegevens staan op jullie eigen apparaten en nergens anders.</p>
      <ul>
        <li><b>Rechtstreeks:</b> telefoons, tablets en horloges praten direct met elkaar, versleuteld, met <a href="https://atomicdata.dev">Atomic Data</a> en <a href="https://iroh.computer">Iroh</a>.</li>
        <li><b>Thuis en onderweg:</b> op hetzelfde wifi vinden ze elkaar lokaal. Onderweg helpt een relay om de verbinding op te zetten, maar die kan niets lezen.</li>
        <li><b>Werkt offline:</b> tikken werkt altijd meteen. Zodra er verbinding is, loopt alles weer gelijk.</li>
        <li><b>Geen account:</b> geen e-mailadres, geen wachtwoord, geen tracking, geen advertenties.</li>
        <li><b>Open source:</b> iedereen kan nakijken wat de app doet.{SRC_NL}</li>
      </ul>
      <p><a href="privacy.html">Lees het privacybeleid</a></p>
    </div>
    <div class="sync-diagram" aria-hidden="true">
      <div class="node">{icon("phone")}<br>Telefoon ouder 1</div><div class="link">&harr;</div><div class="node">{icon("phone")}<br>Telefoon ouder 2</div>
      <div class="link">&varr;</div><div class="node">{icon("lock")}<br>end-to-end versleuteld</div><div class="link">&varr;</div>
      <div class="node">{icon("watch")}<br>Horloge</div><div class="link">&harr;</div><div class="node">{icon("tablet")}<br>Tablet</div>
    </div>
  </div>
</div></section>

<section class="alt"><div class="wrap narrow faq">
  <h2>Veelgestelde vragen</h2>
  <details><summary>Wat kost {BRAND}?</summary><p>Niets. {BRAND} is gratis en open source, zonder reclame, abonnement of in-app aankopen.{SRC_NL}</p></details>
  <details><summary>Welke apparaten werken?</summary><p>Android-telefoons en -tablets en horloges met Wear OS 5 of nieuwer, zoals de Galaxy Watch. Een iPhone-versie is in de maak.</p></details>
  <details><summary>Heb ik een camera of Home Assistant nodig?</summary><p>Nee. Het logboek en de horloge-knoppen werken zonder. Camera, babyfoon en huilmeldingen zijn extra.</p></details>
  <details><summary>Is het medisch advies?</summary><p>Nee. De ringen zijn een hulpmiddel op basis van jullie eigen ritme en algemene richtwaarden. Twijfel je, neem dan contact op met je consultatiebureau of huisarts.</p></details>
  <p style="margin-top:26px"><a href="support.html">Meer hulp en contact</a></p>
</div></section>
"""

PRIVACY_NL = f"""
<article class="prose"><div class="wrap narrow">
<h1>Privacybeleid</h1>
<p class="meta">{BRAND}, van {PUBLISHER}. Laatst bijgewerkt: {UPDATED_NL}.</p>

<div class="note"><b>Kort gezegd:</b> {BRAND} heeft geen account en geen eigen server. Wat je logt, staat op jullie eigen
apparaten en gaat versleuteld rechtstreeks van apparaat naar apparaat. Wij kunnen het niet zien. Er zit geen tracking,
geen analytics en geen reclame in de app. De app is open source, dus dit is na te kijken.</div>

<h2>Wie zijn wij</h2>
<p>{BRAND} is gemaakt door {PUBLISHER}, gevestigd in Nederland. Vragen over privacy kun je mailen naar
<a href="mailto:{CONTACT}">{CONTACT}</a>.</p>

<h2>Welke gegevens de app gebruikt</h2>
<table>
<tr><th>Gegevens</th><th>Waarvoor</th><th>Waar het staat</th></tr>
<tr><td>Wat je logt: voedingen, slaap, luiers en tijden</td><td>Het logboek, de knoppen en de ringen</td><td>Op jullie gekoppelde apparaten</td></tr>
<tr><td>Je voornaam, naam en geboortedatum van de baby</td><td>Weergave in de app en richtwaarden per leeftijd</td><td>Op jullie gekoppelde apparaten</td></tr>
<tr><td>Welk apparaat en welke ouder iets logde</td><td>Laten zien wie wat deed</td><td>Op jullie gekoppelde apparaten</td></tr>
<tr><td>Een sleutelpaar per ouder en per apparaat</td><td>Ondertekenen en versleutelen van de synchronisatie</td><td>In de beveiligde opslag van het apparaat</td></tr>
<tr><td>Toegang tot je camera of Home Assistant</td><td>Camerabeeld en huilmeldingen tonen</td><td>Alleen op het apparaat dat koppelde, en op je horloge</td></tr>
</table>
<p>Wij ontvangen geen van deze gegevens. We verzamelen geen gebruiksstatistieken, crashrapporten, advertentie-ID's of locatie.</p>

<h2>Synchronisatie tussen apparaten</h2>
<p>Jullie apparaten synchroniseren rechtstreeks met elkaar via <a href="https://iroh.computer">Iroh</a>. Elke verbinding
is end-to-end versleuteld en elke wijziging is ondertekend door de ouder die hem maakte.</p>
<ul>
<li>Op hetzelfde netwerk vinden apparaten elkaar lokaal (mDNS).</li>
<li>Om elkaar ook buitenshuis te vinden, publiceert elk apparaat zijn publieke sleutel en netwerkadres bij een
discovery-dienst. Daar staat geen informatie over je baby in.</li>
<li>Lukt een directe verbinding niet, dan gaat het versleutelde verkeer via een relayserver. Die ziet je IP-adres en
de publieke sleutel van je apparaat, maar kan de inhoud niet lezen en bewaart niets.</li>
<li>Je kunt zelf een eigen Atomic Server als extra apparaat toevoegen. Dan staan je gegevens ook op die server, onder jouw beheer.</li>
</ul>
<p>Tussen telefoon en horloge gebruikt de app ook de Wear OS-verbinding van Google om het horloge te koppelen.</p>

<h2>Camera, babyfoon en microfoon</h2>
<ul>
<li>Het camerabeeld komt rechtstreeks van je camera of Home Assistant op je eigen netwerk. Het gaat niet via ons.</li>
<li>De microfoon wordt alleen gebruikt als je een toestel als babyfoon aanzet. Het geluid gaat live en versleuteld naar
de apparaten van jullie gezin en wordt niet opgenomen of bewaard.</li>
<li>Huilmeldingen komen van je camera, Home Assistant of de babyfoon. Wat er in het logboek komt, is alleen dat en
wanneer er gehuild werd.</li>
</ul>

<h2>Rechten die de app vraagt</h2>
<table>
<tr><th>Recht</th><th>Waarom</th></tr>
<tr><td>Internet en netwerkstatus</td><td>Synchroniseren en camerabeeld ophalen</td></tr>
<tr><td>Lokaal netwerk (multicast)</td><td>Je andere apparaten, camera en Home Assistant thuis vinden</td></tr>
<tr><td>Microfoon</td><td>Alleen voor de babyfoon, als je die zelf aanzet</td></tr>
<tr><td>Meldingen, trillen en meldingen op volledig scherm</td><td>Huilmeldingen en alarmen die je niet mist</td></tr>
<tr><td>Voorgrondservice, actief houden en opstarten na herstart</td><td>De babyfoon en synchronisatie laten doorlopen als het scherm uit is</td></tr>
</table>

<h2>Bewaren en verwijderen</h2>
<p>Je gegevens blijven op je apparaat tot je ze verwijdert. Met <i>Alles wissen</i> in de instellingen, of door de app te
verwijderen, wis je alles op dat apparaat. Gegevens op de andere gekoppelde apparaten blijven daar staan tot je ze daar ook wist.</p>

<h2>Kinderen</h2>
<p>{BRAND} is bedoeld voor ouders en verzorgers. De app bevat gegevens over een baby, maar die blijven bij jullie en worden niet met ons of anderen gedeeld.</p>

<h2>Je rechten</h2>
<p>Onder de AVG heb je recht op inzage, correctie en verwijdering van je persoonsgegevens. Omdat wij je gegevens niet hebben,
regel je dit in de app zelf. Heb je een vraag of klacht, mail ons. Je kunt ook een klacht indienen bij de
<a href="https://autoriteitpersoonsgegevens.nl">Autoriteit Persoonsgegevens</a>.</p>

<h2>Wijzigingen</h2>
<p>Verandert dit beleid, dan passen we de datum bovenaan aan. Bij grote wijzigingen laten we het in de app weten.</p>
</div></article>
"""

SUPPORT_NL = f"""
<article class="prose"><div class="wrap narrow">
<h1>Support en contact</h1>
<p class="meta">Hulp nodig met {BRAND}? Hier vind je de meest gestelde vragen.</p>

<div class="note contact-card"><div class="icon">{icon("bell")}</div>
<div><b>Contact:</b> mail ons op <a href="mailto:{CONTACT}">{CONTACT}</a>. We reageren meestal binnen twee werkdagen.
Vermeld je toestel (bijvoorbeeld Galaxy S24 en Galaxy Watch) en de versie van de app.</div></div>

<h2>Aan de slag</h2>
<p><b>Gezin aanmaken.</b> Open de app op je telefoon, vul je naam en die van de baby in en tik op <i>Nieuw gezin aanmaken</i>.</p>
<p><b>Horloge koppelen.</b> Installeer {BRAND} op je Wear OS-horloge, kies de {BRAND}-wijzerplaat en tik in de app op je telefoon op <i>Horloge koppelen</i>.</p>
<p><b>De andere ouder uitnodigen.</b> Tik op <i>Andere ouder uitnodigen</i>. Je partner neemt de uitnodiging aan met {BRAND} op de eigen telefoon en koppelt daarna het eigen horloge.</p>
<p><b>Camera koppelen.</b> Tik op <i>Camera toevoegen</i>. De app zoekt je Reolink-camera of Home Assistant op het netwerk. Je logt in op het scherm van Home Assistant en kiest de camera op beeld.</p>
<p><b>Babyfoon.</b> Zet {BRAND} op een reservetelefoon in hetzelfde gezin en kies <i>Babyfoon</i>. Leg de telefoon bij het bedje, aan de oplader.</p>

<h2>Problemen oplossen</h2>
<div class="faq">
<details><summary>De andere telefoon of het horloge loopt niet gelijk</summary><p>Controleer of beide apparaten internet hebben. Thuis op hetzelfde wifi gaat het het snelst. In de instellingen zie je per apparaat wanneer het voor het laatst synchroniseerde. Helpt het niet, open de app op beide toestellen even.</p></details>
<details><summary>Het horloge zegt dat ik eerst moet koppelen</summary><p>Open {BRAND} op je telefoon en tik op <i>Horloge koppelen</i>. Telefoon en horloge moeten met elkaar verbonden zijn in de Galaxy Wearable- of Wear OS-app.</p></details>
<details><summary>Ik zie geen camerabeeld</summary><p>Het camerabeeld werkt via je eigen netwerk. Buitenshuis zie je het alleen als je Home Assistant van buitenaf bereikbaar is. Tik in de instellingen op <i>Opnieuw koppelen</i> als je wachtwoord of camera veranderd is.</p></details>
<details><summary>De babyfoon valt weg</summary><p>Houd de babyfoontelefoon aan de oplader en sluit batterijbesparing voor {BRAND} uit. Valt de verbinding weg, dan krijg je een melding.</p></details>
<details><summary>Ik heb iets verkeerd gelogd</summary><p>Tik op <i>Ongedaan maken</i> in de melding, of veeg het item in de lijst weg. Tijden pas je aan door op de tijd te tikken.</p></details>
<details><summary>Hoe verwijder ik al mijn gegevens?</summary><p>Ga naar Instellingen en kies <i>Alles wissen</i>. Doe dit op elk apparaat waar je de gegevens weg wilt hebben. Zie ook het <a href="privacy.html">privacybeleid</a>.</p></details>
</div>

<h2>Over {BRAND}</h2>
<p>{BRAND} is gemaakt door <a href="{PUBLISHER_URL}">{PUBLISHER}</a>, een klein Nederlands softwarebedrijf, door ouders die het zelf elke nacht gebruiken. {BRAND} geeft geen medisch advies. Maak je je zorgen over je baby, neem dan contact op met je consultatiebureau of huisarts.</p>
</div></article>
"""

# ---------------------------------------------------------------- EN
HOME_EN = f"""
<section class="hero"><div class="wrap">
  <div>
    <h1>One tap on your wrist. You both know how it's going.</h1>
    <p class="lead">{BRAND} tracks feeds, sleep and diapers for two parents. On your watch, phone and tablet,
    with a baby monitor and camera view. Free and open source. Everything stays with you: no account, no server, no ads.</p>
    <div class="badges">
      <a class="btn" href="#features">See the features</a>
      <a class="btn ghost" href="privacy.html">Privacy</a>
    </div>
    <p class="soon">Coming soon to Google Play for Android and Wear OS. iPhone to follow.</p>
  </div>
  {devices("Sat 5 Dec", "../")}
</div></section>

<section id="features" class="alt"><div class="wrap">
  <h2>Three buttons that think along</h2>
  <p class="section-lead">Each button shows how long it has been and logs with a single tap. The ring around it fills up
  as the next one approaches, based on your own baby's rhythm.</p>
  <div class="split">
    <div class="trio">
      {ring("food", "bottle", "2h 10m", 72, True)}
      {ring("sleep", "sun", "1h 20m", 55, True)}
      {ring("diaper", "diaper", "4h 30m", 92, True)}
    </div>
    <div class="legend">
      <div>{ring("food", "bottle", "", 72)}<span><b>Feeding.</b> Time since the last feed. Tap: just fed.</span></div>
      <div>{ring("sleep", "moon", "", 55)}<span><b>Sleep.</b> A moon while asleep, a sun while awake. Tap to switch.</span></div>
      <div>{ring("diaper", "diaper", "", 92)}<span><b>Diaper.</b> Time since the last change. Tap: just changed.</span></div>
    </div>
  </div>
</div></section>

<section><div class="wrap">
  <h2>On whatever screen is closest</h2>
  <p class="section-lead">In the middle of the night, with a baby on your arm. That's why {BRAND} works the same everywhere, with the same buttons.</p>
  <div class="grid">
    {card("watch", "Wear OS watch and watch face", "A real watch face with the time, the camera view of the crib and the three buttons. Log without reaching for your phone, with a buzz to confirm.", "")}
    {card("phone", "Phone", "Today's timeline, need meters, sleep in the last 6 and 24 hours, and a home screen widget that logs instantly.", "sleep")}
    {card("tablet", "Tablet", "A large camera view next to the buttons and the timeline. Handy on the changing table or by the bed.", "diaper")}
    {card("chart", "See the rhythm", "See when your baby sleeps and feeds through the day, and how the rhythm changes. A helping hand, not medical advice.", "")}
    {card("users", "Together with your partner", "Invite the other parent with a single invite. You both see everything instantly, and who logged what.", "sleep")}
    {card("widget", "Quick fixes", "Tapped too early? Undo it, or adjust the time with a few taps.", "diaper")}
  </div>
</div></section>

<section class="alt"><div class="wrap">
  <div class="split">
    <div>
      <h2>Baby monitor, camera and cry alerts</h2>
      <p class="section-lead" style="margin-bottom:20px">Turn an old phone into a baby monitor and watch through your own camera.</p>
      <ul>
        <li><b>Baby monitor:</b> put a spare phone by the crib. Listen in on your phone, tablet or watch.</li>
        <li><b>Camera:</b> connect your Reolink camera directly or through Home Assistant. The app finds it for you, no addresses to type.</li>
        <li><b>Cry alerts:</b> when the camera or monitor hears crying, you get a notification. An alarm is always visible and easy to stop.</li>
        <li><b>Stays at home:</b> video and audio go directly between your devices, never through us.</li>
      </ul>
    </div>
    <div class="grid" style="grid-template-columns:1fr">
      {card("mic", "Baby monitor", "Live, encrypted audio from the monitor to your devices. You'll know right away if the connection drops.", "sleep")}
      {card("camera", "Camera view", "Automatically zoomed in on the crib, even as the background of your watch face.", "diaper")}
      {card("bell", "Notifications", "Crying, monitor offline or time for the next feed: you'll hear about it in time.", "")}
    </div>
  </div>
</div></section>

<section id="privacy"><div class="wrap">
  <div class="split">
    <div>
      <h2>Syncs without a server</h2>
      <p class="section-lead" style="margin-bottom:20px">Your data lives on your own devices and nowhere else.</p>
      <ul>
        <li><b>Direct:</b> phones, tablets and watches talk to each other directly, encrypted, using <a href="https://atomicdata.dev">Atomic Data</a> and <a href="https://iroh.computer">Iroh</a>.</li>
        <li><b>At home and away:</b> on the same Wi-Fi they find each other locally. Away from home a relay helps set up the connection, but it can't read anything.</li>
        <li><b>Works offline:</b> tapping always works instantly. As soon as there's a connection, everything catches up.</li>
        <li><b>No account:</b> no email address, no password, no tracking, no ads.</li>
        <li><b>Open source:</b> anyone can check what the app does.{SRC_EN}</li>
      </ul>
      <p><a href="privacy.html">Read the privacy policy</a></p>
    </div>
    <div class="sync-diagram" aria-hidden="true">
      <div class="node">{icon("phone")}<br>Parent 1's phone</div><div class="link">&harr;</div><div class="node">{icon("phone")}<br>Parent 2's phone</div>
      <div class="link">&varr;</div><div class="node">{icon("lock")}<br>end-to-end encrypted</div><div class="link">&varr;</div>
      <div class="node">{icon("watch")}<br>Watch</div><div class="link">&harr;</div><div class="node">{icon("tablet")}<br>Tablet</div>
    </div>
  </div>
</div></section>

<section class="alt"><div class="wrap narrow faq">
  <h2>Frequently asked questions</h2>
  <details><summary>How much does {BRAND} cost?</summary><p>Nothing. {BRAND} is free and open source, with no ads, subscription or in-app purchases.{SRC_EN}</p></details>
  <details><summary>Which devices are supported?</summary><p>Android phones and tablets, and watches with Wear OS 5 or newer, such as the Galaxy Watch. An iPhone version is in the works.</p></details>
  <details><summary>Do I need a camera or Home Assistant?</summary><p>No. The log and the watch buttons work without them. Camera, baby monitor and cry alerts are extras.</p></details>
  <details><summary>Is this medical advice?</summary><p>No. The rings are a helping hand based on your own rhythm and general guidelines. If in doubt, contact your health visitor or doctor.</p></details>
  <p style="margin-top:26px"><a href="support.html">More help and contact</a></p>
</div></section>
"""

PRIVACY_EN = f"""
<article class="prose"><div class="wrap narrow">
<h1>Privacy policy</h1>
<p class="meta">{BRAND}, by {PUBLISHER}. Last updated: {UPDATED_EN}.</p>

<div class="note"><b>In short:</b> {BRAND} has no account and no server of its own. What you log stays on your own
devices and travels encrypted directly from device to device. We can't see it. The app has no tracking, no analytics
and no ads. The app is open source, so you can verify this.</div>

<h2>Who we are</h2>
<p>{BRAND} is made by {PUBLISHER}, based in the Netherlands. Privacy questions can be sent to
<a href="mailto:{CONTACT}">{CONTACT}</a>.</p>

<h2>What data the app uses</h2>
<table>
<tr><th>Data</th><th>Purpose</th><th>Where it's stored</th></tr>
<tr><td>What you log: feeds, sleep, diapers and times</td><td>The log, the buttons and the rings</td><td>On your linked devices</td></tr>
<tr><td>Your first name, the baby's name and date of birth</td><td>Shown in the app; age-based guidelines</td><td>On your linked devices</td></tr>
<tr><td>Which device and parent logged something</td><td>Showing who did what</td><td>On your linked devices</td></tr>
<tr><td>A key pair per parent and per device</td><td>Signing and encrypting the sync</td><td>In the device's secure storage</td></tr>
<tr><td>Access to your camera or Home Assistant</td><td>Showing the camera view and cry alerts</td><td>Only on the device that connected it, and your watch</td></tr>
</table>
<p>We receive none of this data. We don't collect usage statistics, crash reports, advertising IDs or location.</p>

<h2>Syncing between devices</h2>
<p>Your devices sync directly with each other using <a href="https://iroh.computer">Iroh</a>. Every connection is
end-to-end encrypted and every change is signed by the parent who made it.</p>
<ul>
<li>On the same network, devices find each other locally (mDNS).</li>
<li>To find each other away from home, each device publishes its public key and network address to a discovery
service. This contains no information about your baby.</li>
<li>If a direct connection isn't possible, the encrypted traffic goes through a relay server. It sees your IP address
and your device's public key, but can't read the content and stores nothing.</li>
<li>You can add your own Atomic Server as an extra device. Your data is then also stored on that server, under your control.</li>
</ul>
<p>Between phone and watch the app also uses Google's Wear OS connection to link the watch.</p>

<h2>Camera, baby monitor and microphone</h2>
<ul>
<li>The camera view comes directly from your camera or Home Assistant on your own network. It doesn't go through us.</li>
<li>The microphone is only used when you turn a device into a baby monitor. Audio is streamed live and encrypted to your
family's devices and is not recorded or stored.</li>
<li>Cry alerts come from your camera, Home Assistant or the baby monitor. Only the fact and time of crying is added to the log.</li>
</ul>

<h2>Permissions the app requests</h2>
<table>
<tr><th>Permission</th><th>Why</th></tr>
<tr><td>Internet and network state</td><td>Syncing and loading the camera view</td></tr>
<tr><td>Local network (multicast)</td><td>Finding your other devices, camera and Home Assistant at home</td></tr>
<tr><td>Microphone</td><td>Only for the baby monitor, when you turn it on</td></tr>
<tr><td>Notifications, vibration and full-screen alerts</td><td>Cry alerts and alarms you won't miss</td></tr>
<tr><td>Foreground service, wake lock and start after reboot</td><td>Keeping the baby monitor and sync running with the screen off</td></tr>
</table>

<h2>Retention and deletion</h2>
<p>Your data stays on your device until you delete it. Use <i>Erase everything</i> in the settings, or uninstall the app,
to delete everything on that device. Data on your other linked devices stays there until you delete it there too.</p>

<h2>Children</h2>
<p>{BRAND} is intended for parents and caregivers. The app holds information about a baby, but it stays with you and is not shared with us or anyone else.</p>

<h2>Your rights</h2>
<p>Under the GDPR you have the right to access, correct and delete your personal data. Since we don't hold your data,
you do this in the app itself. For questions or complaints, email us. You can also file a complaint with the Dutch
Data Protection Authority, the <a href="https://autoriteitpersoonsgegevens.nl/en">Autoriteit Persoonsgegevens</a>.</p>

<h2>Changes</h2>
<p>If this policy changes, we update the date at the top. For major changes we'll let you know in the app.</p>
</div></article>
"""

SUPPORT_EN = f"""
<article class="prose"><div class="wrap narrow">
<h1>Support and contact</h1>
<p class="meta">Need help with {BRAND}? Here are the most common questions.</p>

<div class="note contact-card"><div class="icon">{icon("bell")}</div>
<div><b>Contact:</b> email us at <a href="mailto:{CONTACT}">{CONTACT}</a>. We usually reply within two working days.
Please mention your devices (for example Galaxy S24 and Galaxy Watch) and the app version.</div></div>

<h2>Getting started</h2>
<p><b>Create a family.</b> Open the app on your phone, enter your name and the baby's, and tap <i>Create new family</i>.</p>
<p><b>Link your watch.</b> Install {BRAND} on your Wear OS watch, pick the {BRAND} watch face and tap <i>Link watch</i> in the phone app.</p>
<p><b>Invite the other parent.</b> Tap <i>Invite other parent</i>. Your partner accepts the invite with {BRAND} on their own phone, then links their own watch.</p>
<p><b>Connect a camera.</b> Tap <i>Add camera</i>. The app looks for your Reolink camera or Home Assistant on the network. You sign in on Home Assistant's own screen and pick the camera by its image.</p>
<p><b>Baby monitor.</b> Install {BRAND} on a spare phone in the same family and choose <i>Baby monitor</i>. Put the phone by the crib, plugged in.</p>

<h2>Troubleshooting</h2>
<div class="faq">
<details><summary>The other phone or the watch isn't up to date</summary><p>Check that both devices are online. It's fastest at home on the same Wi-Fi. Settings shows when each device last synced. If that doesn't help, open the app on both devices for a moment.</p></details>
<details><summary>The watch says I need to link it first</summary><p>Open {BRAND} on your phone and tap <i>Link watch</i>. Phone and watch must be connected in the Galaxy Wearable or Wear OS app.</p></details>
<details><summary>I don't see the camera view</summary><p>The camera view works over your own network. Away from home you'll only see it if your Home Assistant is reachable from outside. Tap <i>Reconnect</i> in the settings if your password or camera changed.</p></details>
<details><summary>The baby monitor keeps dropping</summary><p>Keep the monitor phone plugged in and exclude {BRAND} from battery optimisation. If the connection drops, you'll get a notification.</p></details>
<details><summary>I logged something by mistake</summary><p>Tap <i>Undo</i> in the notification, or swipe the item away in the list. Tap a time to change it.</p></details>
<details><summary>How do I delete all my data?</summary><p>Go to Settings and choose <i>Erase everything</i>. Do this on every device you want the data removed from. See also the <a href="privacy.html">privacy policy</a>.</p></details>
</div>

<h2>About {BRAND}</h2>
<p>{BRAND} is made by <a href="{PUBLISHER_URL}">{PUBLISHER}</a>, a small Dutch software company, by parents who use it every night. {BRAND} does not give medical advice. If you're worried about your baby, contact your health visitor or doctor.</p>
</div></article>
"""


def main():
    pages = [
        ("nl", "index.html", T["nl"]["title"], T["nl"]["desc"], HOME_NL, "home"),
        ("nl", "privacy.html", f"Privacybeleid | {BRAND}", f"Hoe {BRAND} met je gegevens omgaat: alles blijft op je eigen apparaten.", PRIVACY_NL, None),
        ("nl", "support.html", f"Support en contact | {BRAND}", f"Hulp bij {BRAND} en contact met {PUBLISHER}.", SUPPORT_NL, "support.html"),
        ("en", "en/index.html", T["en"]["title"], T["en"]["desc"], HOME_EN, "home"),
        ("en", "en/privacy.html", f"Privacy policy | {BRAND}", f"How {BRAND} handles your data: everything stays on your own devices.", PRIVACY_EN, None),
        ("en", "en/support.html", f"Support and contact | {BRAND}", f"Help with {BRAND} and contact with {PUBLISHER}.", SUPPORT_EN, "support.html"),
    ]
    for lang, path, title, desc, body, cur in pages:
        if cur == "home":
            body = arrange(body, lang)
        html = page(lang, path, title, desc, body, cur)
        if lang == "nl":
            assert "—" not in html, f"em-dash in {path}"
        (OUT / path).parent.mkdir(parents=True, exist_ok=True)
        (OUT / path).write_text(html, encoding="utf-8")
        print("wrote", path)


if __name__ == "__main__":
    main()
