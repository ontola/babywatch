//! De API die de Flutter-app ziet. Dunne laag over `babywatch_core`: alle
//! logica (slimme knoppen, behoefte-score, ontologie, uitnodiging) zit in de
//! kern. Puur: opslag en sync doet atomic_store_flutter in Dart. Deze laag
//! zegt wat er opgeslagen moet worden en rekent met wat de store teruggeeft.
//! Events zijn entries in het log van de baby (een ChatLog-pagina per dag,
//! `node.log` in atomic_store_flutter), als plat JSON-object.

use babywatch_core::family::{self, Config, Invite};
use babywatch_core::mapping::{day_page, event_to_entry, events_from_entries, legacy_entry};
use babywatch_core::needs::{Basis, Need, NeedLevel};
use babywatch_core::ontology::{self, CLASSES, PROPERTIES};
use babywatch_core::{
    already_reported, apply, button_faces, derive_status, insights, press, BabyEvent, ButtonAction, EventKind,
    SmartButton,
};
use flutter_rust_bridge::frb;
use serde_json::{Map, Value as Json};
use std::sync::Mutex;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Button {
    Feed,
    Sleep,
    Diaper,
}

impl From<Button> for SmartButton {
    fn from(b: Button) -> Self {
        match b {
            Button::Feed => SmartButton::Feed,
            Button::Sleep => SmartButton::Sleep,
            Button::Diaper => SmartButton::Diaper,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Level {
    Calm,
    Soon,
    Now,
    Asleep,
    Unknown,
}

#[derive(Debug, Clone)]
pub struct FaceDto {
    pub button: Button,
    /// "bottle", "moon", "sun" of "diaper".
    pub icon: String,
    pub elapsed: String,
    pub description: String,
}

#[derive(Debug, Clone)]
pub struct NeedDto {
    /// 0 tot 2; 1 is "nu verwacht".
    pub score: f64,
    pub level: Level,
    pub expected_minutes: i64,
    pub due_at_ms: Option<i64>,
    /// Waar komt de verwachting vandaan: eigen ritme of richtwaarde voor de leeftijd.
    pub from_history: bool,
}

#[derive(Debug, Clone)]
pub struct EventDto {
    pub id: String,
    /// "feed", "sleep" of "diaper".
    pub kind: String,
    pub start_ms: i64,
    pub end_ms: Option<i64>,
    pub author: Option<String>,
}

#[derive(Debug, Clone)]
pub struct Dashboard {
    pub faces: Vec<FaceDto>,
    pub feed: NeedDto,
    pub sleep: NeedDto,
    pub slept_last_6h_minutes: i64,
    pub slept_last_24h_minutes: i64,
    pub diaper_ago_minutes: Option<i64>,
    /// Nieuwste eerst.
    pub events: Vec<EventDto>,
    /// Waar staat de data: "atomic" (lokale store, peer-to-peer gesynct) of "demo".
    pub source: String,
}

/// Het datatype van een waarde om op te slaan.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ValueKind {
    Timestamp,
    Integer,
    Float,
    Boolean,
    Str,
    Markdown,
    /// Een link naar één resource.
    Url,
    /// Links naar resources.
    UrlArray,
}

/// Eén property om op te slaan. `json` is de waarde als JSON: een getal,
/// boolean, string, of een lijst strings bij [`ValueKind::UrlArray`].
#[derive(Debug, Clone, PartialEq)]
pub struct PropDto {
    pub property: String,
    pub kind: ValueKind,
    pub json: String,
}

impl PropDto {
    fn new(property: impl Into<String>, kind: ValueKind, value: Json) -> Self {
        PropDto { property: property.into(), kind, json: value.to_string() }
    }
}


/// Wat de store moet doen na een tik: een nieuwe entry toevoegen (`create`,
/// op dagpagina `page`), of entry `update_id` vervangen door `update`. De
/// velden zijn een JSON-object.
#[derive(Debug, Clone)]
pub struct PressPlan {
    /// Tijdelijk id van het nieuwe event op het scherm; geef het echte id
    /// terug met [`BabyModel::created`].
    pub local_id: String,
    pub create: Option<String>,
    pub page: String,
    pub update_id: Option<String>,
    pub update: Option<String>,
}

/// Een event van vóór het log (een eigen resource), om om te zetten: voeg
/// `fields_json` toe op pagina `page` met sleutel `key` en vernietig daarna
/// `subject`. Dezelfde sleutel op elk apparaat, dus twee telefoons die
/// tegelijk migreren maken één entry.
#[derive(Debug, Clone)]
pub struct LegacyEvent {
    pub subject: String,
    pub key: String,
    pub page: String,
    pub fields_json: String,
}

/// Naam en geboortedatum van de baby, gedeeld via de drive.
pub struct BabyInfo {
    pub name: String,
    pub birth_ms: Option<i64>,
}

pub struct InviteDto {
    pub token: String,
    pub node_id: String,
    pub drive: String,
}

pub struct PropertyPlan {
    pub shortname: String,
    pub datatype: String,
    pub description: String,
}

pub struct ClassPlan {
    pub shortname: String,
    pub description: String,
    /// Shortnames; zoek ze op in de net gemaakte properties, of met
    /// [`builtin_property`].
    pub requires: Vec<String>,
    pub recommends: Vec<String>,
}

/// De `babytracking`-ontologie, om in een nieuwe drive aan te maken.
pub struct OntologyPlan {
    pub shortname: String,
    pub description: String,
    pub properties: Vec<PropertyPlan>,
    pub classes: Vec<ClassPlan>,
}

fn level(l: NeedLevel) -> Level {
    match l {
        NeedLevel::Calm => Level::Calm,
        NeedLevel::Soon => Level::Soon,
        NeedLevel::Now => Level::Now,
        NeedLevel::Asleep => Level::Asleep,
        NeedLevel::Unknown => Level::Unknown,
    }
}

fn need(n: &Need) -> NeedDto {
    NeedDto {
        score: n.score as f64,
        level: level(n.level),
        expected_minutes: n.expected_ms / 60_000,
        due_at_ms: n.due_at,
        from_history: n.basis == Basis::History,
    }
}

fn button(b: SmartButton) -> Button {
    match b {
        SmartButton::Feed => Button::Feed,
        SmartButton::Sleep => Button::Sleep,
        SmartButton::Diaper => Button::Diaper,
    }
}

fn kind(k: EventKind) -> String {
    match k {
        EventKind::Feed => "feed",
        EventKind::Sleep => "sleep",
        EventKind::Diaper => "diaper",
    }
    .into()
}

fn json_object(s: &str) -> Option<Map<String, Json>> {
    match serde_json::from_str(s) {
        Ok(Json::Object(o)) => Some(o),
        _ => None,
    }
}

fn err(e: impl ToString) -> String {
    e.to_string()
}

/// Wat het scherm toont.
struct Local {
    events: Vec<BabyEvent>,
    birth_ms: Option<i64>,
    /// Weggeswipete events, zodat "Ongedaan maken" ze terug kan zetten.
    removed: Vec<BabyEvent>,
    /// Laatste keer dat deze ouder hier zelf slapen of wakker meldde, zie
    /// [`already_reported`].
    last_sleep_tap: Option<i64>,
}

/// De events van één baby en de rekenregels erop. Bewaart niets: de app leest
/// de events uit de store ([`Self::set_resources`]) en slaat op wat
/// [`Self::press`] en [`Self::set_times`] teruggeven.
///
/// Alle methodes zijn synchroon en snel; het scherm wacht nooit.
#[frb(opaque)]
pub struct BabyModel {
    config: Option<Config>,
    local: Mutex<Local>,
}

impl BabyModel {
    fn local(&self) -> std::sync::MutexGuard<'_, Local> {
        self.local.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn with(config: Option<Config>, events: Vec<BabyEvent>, birth_ms: Option<i64>) -> Self {
        BabyModel { config, local: Mutex::new(Local { events, birth_ms, removed: vec![], last_sleep_tap: None }) }
    }

    fn config(&self) -> Result<&Config, String> {
        self.config.as_ref().ok_or_else(|| "Maak eerst een gezin aan.".to_string())
    }

    fn prop(&self, shortname: &str) -> Result<String, String> {
        self.config()?
            .ontology
            .prop(shortname)
            .map(str::to_string)
            .ok_or_else(|| format!("De ontologie mist {shortname}."))
    }

    /// Een ingericht gezin: `config_json` zoals [`Self::config_json`] hem gaf.
    #[frb(sync)]
    pub fn open(config_json: String, birth_ms: Option<i64>) -> Result<BabyModel, String> {
        let config: Config = serde_json::from_str(&config_json).map_err(err)?;
        Ok(Self::with(Some(config), vec![], birth_ms))
    }

    /// Zonder gezin: voorbeelddata in het geheugen. Voor de eerste start en tests.
    #[frb(sync)]
    pub fn demo(now_ms: i64) -> BabyModel {
        const MIN: i64 = 60_000;
        let mk = |k: EventKind, id: &str, s: i64, e: Option<i64>| BabyEvent {
            id: id.into(),
            end_ms: e,
            ..BabyEvent::new(k, s)
        };
        Self::with(
            None,
            vec![
                mk(EventKind::Feed, "f1", now_ms - 130 * MIN, Some(now_ms - 130 * MIN)),
                mk(EventKind::Sleep, "s1", now_ms - 200 * MIN, Some(now_ms - 150 * MIN)),
                mk(EventKind::Diaper, "d1", now_ms - 65 * MIN, Some(now_ms - 65 * MIN)),
                mk(EventKind::Sleep, "s2", now_ms - 45 * MIN, None),
            ],
            Some(now_ms - 6 * 7 * 24 * 60 * MIN),
        )
    }

    #[frb(sync)]
    pub fn is_demo(&self) -> bool {
        self.config.is_none()
    }

    /// De te bewaren config (drive, baby, ontologie). Geen geheimen.
    #[frb(sync)]
    pub fn config_json(&self) -> Option<String> {
        self.config.as_ref().and_then(|c| serde_json::to_string(c).ok())
    }

    #[frb(sync)]
    pub fn drive(&self) -> Option<String> {
        self.config.as_ref().map(|c| c.drive.clone())
    }

    /// Subject van de baby; de events zijn zijn kinderen.
    #[frb(sync)]
    pub fn baby(&self) -> Option<String> {
        self.config.as_ref().map(|c| c.baby.clone())
    }

    /// De entries van het log van de baby zoals de store ze geeft (een
    /// JSON-lijst van objecten met `id`). De 300 nieuwste events blijven.
    #[frb(sync)]
    pub fn set_entries(&self, entries_json: String) {
        if self.config.is_none() {
            return;
        }
        let Ok(list) = serde_json::from_str::<Json>(&entries_json) else { return };
        let mut events = events_from_entries(&list);
        events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        events.truncate(300);
        let mut l = self.local();
        // Nog niet opgeslagen tikken blijven staan tot de store ze heeft.
        let pending: Vec<BabyEvent> = l.events.iter().filter(|e| e.id.starts_with("local-")).cloned().collect();
        events.extend(pending);
        events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        l.events = events;
    }

    /// Welke resources onder de baby nog oude events zijn (JSON-AD met `@id`),
    /// en hoe ze als entry terugkomen.
    #[frb(sync)]
    pub fn legacy_events(&self, resources: Vec<String>, utc_offset_minutes: i32) -> Vec<LegacyEvent> {
        let Some(config) = &self.config else { return vec![] };
        resources
            .iter()
            .filter_map(|r| json_object(r))
            .filter_map(|o| legacy_entry(&o, &config.ontology))
            .map(|l| LegacyEvent {
                page: day_page(l.start_ms, utc_offset_minutes),
                subject: l.subject,
                key: l.key,
                fields_json: l.fields.to_string(),
            })
            .collect()
    }

    /// Geboortedatum voor de richtwaarden (uit de drive of de instellingen).
    #[frb(sync)]
    pub fn set_birth_ms(&self, birth_ms: Option<i64>) {
        self.local().birth_ms = birth_ms;
    }

    #[frb(sync)]
    pub fn dashboard(&self, now_ms: i64) -> Dashboard {
        let (mut events, birth_ms) = {
            let l = self.local();
            (l.events.clone(), l.birth_ms)
        };
        let status = derive_status(&events);
        let i = insights(&events, birth_ms, now_ms);
        events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        Dashboard {
            faces: button_faces(&status, now_ms)
                .into_iter()
                .map(|f| FaceDto { button: button(f.button), icon: f.icon, elapsed: f.elapsed, description: f.description })
                .collect(),
            feed: need(&i.feed),
            sleep: need(&i.sleep),
            slept_last_6h_minutes: i.slept_last_6h_ms / 60_000,
            slept_last_24h_minutes: i.slept_last_24h_ms / 60_000,
            diaper_ago_minutes: i.diaper_ago_ms.map(|m| m / 60_000),
            // Alles wat de store gaf (de app vraagt de recentste ~300 op):
            // de hele log en de slaapanalyse rekenen ermee.
            events: events
                .into_iter()
                .map(|e| EventDto { id: e.id, kind: kind(e.kind), start_ms: e.start_ms, end_ms: e.end_ms, author: e.author })
                .collect(),
            source: if self.config.is_some() { "atomic" } else { "demo" }.into(),
        }
    }

    /// Eén tik op een slimme knop. Het scherm ziet hem meteen; sla daarna op
    /// wat het plan zegt. De auteur vult Atomic zelf in (de agent van deze
    /// ouder). `utc_offset_minutes` bepaalt de dagpagina. Een plan zonder
    /// `create` en `update_id` (buiten de demo): een ander toestel meldde
    /// hetzelfde net al, er verandert niets.
    #[frb(sync)]
    pub fn press(&self, button: Button, now_ms: i64, utc_offset_minutes: i32) -> Result<PressPlan, String> {
        let local_id = format!("local-{now_ms}");
        let mut l = self.local();
        let status = derive_status(&l.events);
        let duplicate = already_reported(button.into(), &status, l.last_sleep_tap, now_ms);
        if button == Button::Sleep {
            l.last_sleep_tap = Some(now_ms);
        }
        let mut action = press(button.into(), &status, now_ms);
        let mut plan = PressPlan {
            local_id: local_id.clone(),
            create: None,
            page: day_page(now_ms, utc_offset_minutes),
            update_id: None,
            update: None,
        };
        if duplicate {
            return Ok(plan);
        }
        if self.config.is_some() {
            match &action {
                ButtonAction::Create { event } => plan.create = Some(event_to_entry(event).to_string()),
                ButtonAction::Close { id, end_ms } => {
                    let Some(e) = l.events.iter().find(|e| &e.id == id) else {
                        return Err("Dit event staat niet meer in de lijst.".into());
                    };
                    let closed = BabyEvent { end_ms: Some(*end_ms), ..e.clone() };
                    plan.update_id = Some(id.clone());
                    plan.update = Some(event_to_entry(&closed).to_string());
                }
            }
        }
        if let ButtonAction::Create { event } = &mut action {
            event.id = local_id;
        }
        apply(&mut l.events, &action);
        Ok(plan)
    }

    /// Het nieuwe event van een tik staat in de store onder `subject` (het entry-id).
    #[frb(sync)]
    pub fn created(&self, local_id: String, subject: String) {
        if let Some(e) = self.local().events.iter_mut().find(|e| e.id == local_id) {
            e.id = subject;
        }
    }

    /// Een tik die niet opgeslagen kon worden: weer van het scherm.
    #[frb(sync)]
    pub fn forget(&self, local_id: String) {
        self.local().events.retain(|e| e.id != local_id);
    }

    /// Nieuwe tijden voor een event (tik op een regel in de tijdlijn). Voor
    /// voeding en luier is begin gelijk aan eind; geef dan `end_ms: None` en
    /// het eind schuift mee. Een slaap met `end_ms: None` loopt nog (ook als
    /// hij al een eind had). Het scherm ziet ze meteen; vervang de entry door
    /// de teruggegeven velden (bij een fout: lees de store opnieuw).
    #[frb(sync)]
    pub fn set_times(&self, id: String, start_ms: i64, end_ms: Option<i64>) -> Result<Option<String>, String> {
        let mut l = self.local();
        let Some(e) = l.events.iter_mut().find(|e| e.id == id) else { return Ok(None) };
        let instant = e.kind != EventKind::Sleep;
        let end = if instant { Some(start_ms) } else { end_ms };
        if let Some(end) = end {
            if end < start_ms {
                return Err("De eindtijd ligt voor de begintijd.".into());
            }
        }
        e.start_ms = start_ms;
        e.end_ms = end;
        let fields = event_to_entry(e).to_string();
        if !instant {
            // Zelf aangepast: deze ouder kent de stand, de volgende tik telt.
            l.last_sleep_tap = l.last_sleep_tap.max(Some(end.unwrap_or(start_ms)));
        }
        l.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        Ok(Some(fields))
    }

    /// Weggeswipet: meteen van het scherm.
    #[frb(sync)]
    pub fn remove_local(&self, id: String) {
        let mut l = self.local();
        if let Some(pos) = l.events.iter().position(|e| e.id == id) {
            let e = l.events.remove(pos);
            l.removed.push(e);
        }
    }

    /// Ongedaan maken van [`Self::remove_local`]. Geeft de velden terug om
    /// de entry onder hetzelfde id terug te zetten.
    #[frb(sync)]
    pub fn restore_local(&self, id: String) -> Option<String> {
        let mut l = self.local();
        let pos = l.removed.iter().position(|e| e.id == id)?;
        let e = l.removed.remove(pos);
        let fields = event_to_entry(&e).to_string();
        l.events.push(e);
        l.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        Some(fields)
    }

    /// Naam en geboortedatum uit de baby-resource (JSON-AD).
    #[frb(sync)]
    pub fn baby_info(&self, baby_json: String) -> Option<BabyInfo> {
        let config = self.config.as_ref()?;
        let (name, birth_ms) = family::baby_info(&json_object(&baby_json)?, &config.ontology);
        Some(BabyInfo { name, birth_ms })
    }

    /// Properties voor een nieuwe naam en/of geboortedatum van de baby.
    #[frb(sync)]
    pub fn baby_props(&self, name: Option<String>, birth_ms: Option<i64>) -> Vec<PropDto> {
        let mut out = vec![];
        if let Some(n) = name.filter(|n| !n.is_empty()) {
            out.push(PropDto::new(family::URL_NAME, ValueKind::Str, Json::from(n)));
        }
        if let (Some(b), Ok(p)) = (birth_ms, self.prop("birth-date")) {
            out.push(PropDto::new(p, ValueKind::Timestamp, Json::from(b)));
        }
        out
    }
}

/// De ontologie voor een nieuw gezin.
#[frb(sync)]
pub fn ontology_plan() -> OntologyPlan {
    OntologyPlan {
        shortname: ontology::ONTOLOGY_SHORTNAME.into(),
        description: "Babytracking: eten, slapen, luiers en de babycamera.".into(),
        properties: PROPERTIES
            .iter()
            .map(|p| PropertyPlan {
                shortname: p.shortname.into(),
                datatype: p.datatype.url().into(),
                description: p.description.into(),
            })
            .collect(),
        classes: CLASSES
            .iter()
            .map(|c| ClassPlan {
                shortname: c.shortname.into(),
                description: c.description.into(),
                requires: c.requires.iter().map(|s| s.to_string()).collect(),
                recommends: c.recommends.iter().map(|s| s.to_string()).collect(),
            })
            .collect(),
    }
}

/// Standaard Atomic-properties die de ontologie hergebruikt (name, description).
#[frb(sync)]
pub fn builtin_property(shortname: String) -> Option<String> {
    ontology::builtin_property(&shortname).map(str::to_string)
}

/// Leest de config terug uit de resources van een gesynchroniseerde drive
/// (de kinderen van de drive en van de ontologie, als JSON-AD met `@id`).
#[frb(sync)]
pub fn discover_config(drive: String, resources: Vec<String>) -> Result<String, String> {
    let objects: Vec<Map<String, Json>> = resources.iter().filter_map(|r| json_object(r)).collect();
    let config = family::discover_config(&drive, &objects)?;
    serde_json::to_string(&config).map_err(err)
}

/// Uitnodigingslink voor de andere ouder (ongeveer 1 kB; past in een QR-code).
#[frb(sync)]
pub fn invite_link(token: String, node_id: String, drive: String) -> String {
    Invite { token, node_id, drive }.to_link()
}

#[frb(sync)]
pub fn parse_invite(link: String) -> Result<InviteDto, String> {
    let i = Invite::parse(&link)?;
    Ok(InviteDto { token: i.token, node_id: i.node_id, drive: i.drive })
}

/// Is dit een uitnodigingslink? (Voor de deep link, zonder iets te starten.)
#[frb(sync)]
pub fn is_invite_link(link: String) -> bool {
    Invite::parse(&link).is_ok()
}

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
    log::set_max_level(log::LevelFilter::Info);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn family() -> BabyModel {
        let mut config = Config { drive: "atomic:drive".into(), baby: "atomic:baby".into(), ..Default::default() };
        for p in PROPERTIES {
            config.ontology.properties.insert(p.shortname.into(), format!("atomic:p-{}", p.shortname));
        }
        for c in CLASSES {
            config.ontology.classes.insert(c.shortname.into(), format!("atomic:c-{}", c.shortname));
        }
        BabyModel::open(serde_json::to_string(&config).unwrap(), None).unwrap()
    }

    #[test]
    fn a_tap_plans_an_entry_and_shows_at_once() {
        let m = family();
        // 2026-12-05 23:30 UTC: in Amsterdam al 6 december.
        let now = 1_796_513_400_000;
        let plan = m.press(Button::Feed, now, 60).unwrap();
        assert_eq!(plan.page, "2026-12-06");
        let fields: Json = serde_json::from_str(&plan.create.unwrap()).unwrap();
        assert_eq!(fields["kind"], "feed");
        assert_eq!(fields["start"], now);
        assert_eq!(m.dashboard(now).events[0].id, plan.local_id);
        m.created(plan.local_id, "atomic:page#k1".into());
        assert_eq!(m.dashboard(now).events[0].id, "atomic:page#k1");
    }

    #[test]
    fn entries_come_back_and_pending_taps_stay() {
        let m = family();
        let plan = m.press(Button::Diaper, 2_000_000, 0).unwrap();
        let stored = serde_json::json!([
            {"id": "atomic:p#a", "kind": "feed", "start": 1_000_000, "a": "did:ad:agent:anja"},
            {"id": "atomic:p#b", "kind": "unknown", "start": 1},
        ]);
        m.set_entries(stored.to_string());
        m.set_entries("geen json".into());
        let d = m.dashboard(2_000_000);
        let ids: Vec<String> = d.events.iter().map(|e| e.id.clone()).collect();
        assert_eq!(ids, vec![plan.local_id, "atomic:p#a".to_string()]);
        assert_eq!(d.events[1].author.as_deref(), Some("did:ad:agent:anja"));
    }

    #[test]
    fn closing_a_sleep_rewrites_its_entry() {
        let m = family();
        m.set_entries(serde_json::json!([{"id": "atomic:p#s", "kind": "sleep", "start": 1_000_000}]).to_string());
        let plan = m.press(Button::Sleep, 2_000_000, 0).unwrap();
        assert!(plan.create.is_none());
        assert_eq!(plan.update_id.as_deref(), Some("atomic:p#s"));
        let fields: Json = serde_json::from_str(&plan.update.unwrap()).unwrap();
        assert_eq!((fields["start"].as_i64(), fields["end"].as_i64()), (Some(1_000_000), Some(2_000_000)));
    }

    #[test]
    fn both_parents_reporting_awake_stays_awake() {
        const MIN: i64 = 60_000;
        let m = family();
        let entry = |end: Option<i64>| {
            let mut e = serde_json::json!({"id": "atomic:p#s", "kind": "sleep", "start": 0});
            if let Some(end) = end {
                e["end"] = end.into();
            }
            serde_json::json!([e]).to_string()
        };
        m.set_entries(entry(None));
        // De melding van de andere ouder komt binnen, daarna tikt deze ook.
        m.set_entries(entry(Some(58 * MIN)));
        let plan = m.press(Button::Sleep, 58 * MIN + 5_000, 0).unwrap();
        assert!(plan.create.is_none() && plan.update_id.is_none());
        let d = m.dashboard(59 * MIN);
        assert_eq!((d.events.len(), d.events[0].end_ms), (1, Some(58 * MIN)));
        // Toch weer in slaap: nog een tik telt gewoon.
        assert!(m.press(Button::Sleep, 59 * MIN, 0).unwrap().create.is_some());
        // En een eigen vergissing meteen terugdraaien ook.
        assert!(m.press(Button::Sleep, 59 * MIN + 5_000, 0).is_ok());
        assert!(m.dashboard(60 * MIN).events[0].end_ms.is_some());
    }

    #[test]
    fn a_stopped_sleep_can_go_on() {
        let m = family();
        m.set_entries(serde_json::json!([{"id": "atomic:p#s", "kind": "sleep", "start": 1_000_000, "end": 2_000_000}]).to_string());
        let fields: Json = serde_json::from_str(&m.set_times("atomic:p#s".into(), 1_000_000, None).unwrap().unwrap()).unwrap();
        assert!(fields.get("end").is_none());
        assert_eq!(m.dashboard(3_000_000).events[0].end_ms, None);
        // De knop sluit daarna weer dezelfde slaap.
        let plan = m.press(Button::Sleep, 4_000_000, 0).unwrap();
        assert_eq!(plan.update_id.as_deref(), Some("atomic:p#s"));
    }

    #[test]
    fn times_delete_and_undo() {
        let m = family();
        m.set_entries(serde_json::json!([{"id": "atomic:p#f", "kind": "feed", "start": 1_000, "ml": 80}]).to_string());
        let fields: Json = serde_json::from_str(&m.set_times("atomic:p#f".into(), 500, None).unwrap().unwrap()).unwrap();
        assert_eq!((fields["start"].as_i64(), fields["end"].as_i64(), fields["ml"].as_i64()), (Some(500), Some(500), Some(80)));
        m.remove_local("atomic:p#f".into());
        assert!(m.dashboard(1_000).events.is_empty());
        let back: Json = serde_json::from_str(&m.restore_local("atomic:p#f".into()).unwrap()).unwrap();
        assert_eq!(back["ml"], 80);
        assert_eq!(m.dashboard(1_000).events.len(), 1);
        assert!(m.restore_local("atomic:p#f".into()).is_none());
    }

    #[test]
    fn old_events_are_planned_for_migration() {
        let m = family();
        let old = serde_json::json!({
            "@id": "atomic:old",
            "https://atomicdata.dev/properties/isA": ["atomic:c-feed"],
            "atomic:p-start": 1_000_000,
        });
        let plans = m.legacy_events(vec![old.to_string(), "{}".into()], 0);
        assert_eq!(plans.len(), 1);
        assert_eq!(plans[0].subject, "atomic:old");
        assert_eq!(plans[0].page, "1970-01-01");
        assert_eq!(plans[0].key, m.legacy_events(vec![old.to_string()], 0)[0].key);
    }

    #[test]
    fn demo_plans_nothing_to_store() {
        let m = BabyModel::demo(10_000_000);
        let plan = m.press(Button::Feed, 10_000_000, 0).unwrap();
        assert!(plan.create.is_none() && plan.update_id.is_none());
        assert_eq!(m.dashboard(10_000_000).source, "demo");
    }

    #[test]
    fn invites_round_trip() {
        let link = invite_link("tok".into(), "node".into(), "atomic:drive".into());
        assert!(is_invite_link(link.clone()));
        let i = parse_invite(link).unwrap();
        assert_eq!((i.token, i.node_id, i.drive), ("tok".into(), "node".into(), "atomic:drive".into()));
    }
}
