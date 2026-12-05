# Babywatch

Babytracking voor twee ouders met een Galaxy Watch. Op je pols zie je de tijd
en drie slimme knoppen: fles, maan of zon, en luier. Elke knop toont hoe lang
het geleden is en logt met één tik. Alles komt in je eigen Atomic Server.

- **Horloge:** watchface C2 (Watch Face Format): het camerabeeld van het
  bedje als achtergrond, de tijd, en drie ronde slimme knoppen. De ring rond
  elke knop loopt vol met de behoefte; vanaf 90% kleurt de hele knop. De
  knoppen tellen zelf door en een tik logt direct, met een trilling.
- **Telefoon:** Flutter-app (Android en iPhone) met dezelfde knoppen,
  behoeftemeters voor voeding en slaapje, slaap in de laatste 6 en 24 uur,
  een tijdlijn en de camera.
- **Camera:** de Reolink via Home Assistant, alleen lokaal, automatisch
  ingezoomd op het bedje.
- **Data:** een eigen `babytracking`-ontologie in Atomic Data. Elke log is
  een getekende commit van de ouder die hem invoerde.

## Opbouw

| Map | Wat | Taal |
| --- | --- | --- |
| `core/` | De kern: datamodel, slimme knoppen, behoefte-score, ontologie, Atomic-sync via `atomic_lib` | Rust |
| `app/` | Telefoon-app; praat met de kern via flutter_rust_bridge (`app/rust/`) | Flutter |
| `wear/app/` | Horloge-app: complicaties, tik-afhandeling, ontvangt de koppeling van de telefoon; praat met de kern via UniFFI | Kotlin |
| `wear/watchface/` | De watchface zelf, zonder code | WFF-XML |
| `homeassistant/` | Uitleg en voorbeeld-automation voor de camera | YAML |

Alle logica zit één keer in `core/`, zodat telefoon en horloge altijd
hetzelfde rekenen en Atomic-commits (Loro-updates) altijd kloppen.

## Slimme knoppen

| Knop | Toont | Tik |
| --- | --- | --- |
| Fles | tijd sinds de laatste voeding, ring = behoefte | "heeft nu gegeten" |
| Maan | slaapt al zo lang | "is nu wakker" |
| Zon | is al zo lang wakker, ring = behoefte aan slaapje | "slaapt nu" |
| Luier | tijd sinds de laatste verschoning | "nu verschoond" |

## Behoefte-score

Score = verstreken tijd gedeeld door verwachte tijd. Onder 0,6 is het rustig,
vanaf 0,6 binnenkort, vanaf 0,9 nu. De verwachte tijd is de mediaan van jullie
eigen laatste tussenpozen (3 dagen, minstens 5 metingen). Zijn er te weinig,
dan gebruikt hij richtwaarden per leeftijd (voeding 2,5 tot 4 uur, wakkertijd
45 minuten tot 4 uur). Een hulpmiddel, geen medisch advies. Zie
`core/src/needs.rs`.

## Inrichten

1. **Ontologie en baby aanmaken** op je Atomic Server:
   ```sh
   cd core
   BABYWATCH_SECRET=<agent-secret> cargo run -- setup https://jouw-server <parent-subject> "Naam" [geboorte-ms] > babywatch.json
   ```
   `babywatch.json` bevat de subjects van de ontologie en de baby, zonder secret.
2. **Telefoon:** plak `babywatch.json` en je eigen agent-secret in
   Instellingen. Elke ouder gebruikt een eigen agent, zodat je ziet wie wat logde.
   Opslaan stuurt de koppeling ook naar je horloge.
3. **Horloge:** installeer de horloge-app en de watchface, kies de
   Babywatch-watchface. De knoppen staan er al op.
4. **Camera:** zie `homeassistant/README.md`.

## Ontwikkelen

```sh
cd core && cargo test                       # kern
cd app/rust && cargo build                  # brug voor de Flutter-tests
cd app && flutter test                      # app, ook tegen de echte kern
cd wear && ./gradlew assembleDebug          # horloge (Android SDK, NDK en cargo-ndk nodig)
```

Na een wijziging in `app/rust/src/api/`: `flutter_rust_bridge_codegen generate`
in `app/`.

### Let op: loro vastgepind

`atomic_lib` 0.41.2 compileert niet met `loro` 1.20.0 (recursielimiet bij
`Send`). De lockfiles pinnen daarom `loro` 1.19.1. Bouw met `--locked`.
