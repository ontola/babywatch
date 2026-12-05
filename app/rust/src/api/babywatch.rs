//! De API die de Flutter-app ziet. Dunne laag over `babywatch_core`: alle
//! logica (slimme knoppen, behoefte-score, ontologie, uitnodiging) zit in de
//! kern. Puur: opslag en sync doet atomic_store_flutter in Dart. Deze laag
//! zegt wat er opgeslagen moet worden (als properties) en rekent met wat de
//! store teruggeeft (als JSON-AD).

use babywatch_core::family::{self, Config, Invite};
use babywatch_core::mapping::{event_from_json_ad, event_to_props, PropValue};
use babywatch_core::needs::{Basis, Need, NeedLevel};
use babywatch_core::ontology::{self, CLASSES, PROPERTIES};
use babywatch_core::{
    apply, button_faces, derive_status, insights, press, BabyEvent, ButtonAction, EventKind,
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

fn prop_dto((property, v): (String, PropValue)) -> PropDto {
    let (kind, value) = match v {
        PropValue::Timestamp(t) => (ValueKind::Timestamp, Json::from(t)),
        PropValue::Integer(i) => (ValueKind::Integer, Json::from(i)),
        PropValue::Boolean(b) => (ValueKind::Boolean, Json::from(b)),
        PropValue::String(s) => (ValueKind::Str, Json::from(s)),
        PropValue::Markdown(s) => (ValueKind::Markdown, Json::from(s)),
        PropValue::Url(u) => (ValueKind::Url, Json::from(u)),
        PropValue::UrlArray(us) => (ValueKind::UrlArray, Json::from(us)),
    };
    PropDto::new(property, kind, value)
}

/// Wat de store moet doen na een tik: een nieuw event maken (`create`), of
/// een bestaand event (`update_id`) bijwerken met `update`.
#[derive(Debug, Clone)]
pub struct PressPlan {
    /// Tijdelijk id van het nieuwe event op het scherm; geef het subject
    /// terug met [`BabyModel::created`].
    pub local_id: String,
    pub create: Option<Vec<PropDto>>,
    pub update_id: Option<String>,
    pub update: Vec<PropDto>,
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
        BabyModel { config, local: Mutex::new(Local { events, birth_ms, removed: vec![] }) }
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

    /// De kinderen van de baby zoals de store ze heeft, als JSON-AD met `@id`.
    /// Andere resources worden overgeslagen; de 300 nieuwste events blijven.
    #[frb(sync)]
    pub fn set_resources(&self, resources: Vec<String>) {
        let Some(config) = &self.config else { return };
        let mut events: Vec<BabyEvent> = resources
            .iter()
            .filter_map(|r| json_object(r))
            .filter_map(|o| event_from_json_ad(&o, &config.ontology))
            .collect();
        events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        events.truncate(300);
        let mut l = self.local();
        // Nog niet opgeslagen tikken blijven staan tot de store ze heeft.
        let pending: Vec<BabyEvent> = l.events.iter().filter(|e| e.id.starts_with("local-")).cloned().collect();
        events.extend(pending);
        events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        l.events = events;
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
            events: events
                .into_iter()
                .take(50)
                .map(|e| EventDto { id: e.id, kind: kind(e.kind), start_ms: e.start_ms, end_ms: e.end_ms, author: e.author })
                .collect(),
            source: if self.config.is_some() { "atomic" } else { "demo" }.into(),
        }
    }

    /// Eén tik op een slimme knop. Het scherm ziet hem meteen; sla daarna op
    /// wat het plan zegt. `author` is de agent van deze ouder.
    #[frb(sync)]
    pub fn press(&self, button: Button, now_ms: i64, author: Option<String>) -> Result<PressPlan, String> {
        let local_id = format!("local-{now_ms}");
        let mut l = self.local();
        let mut action = press(button.into(), &derive_status(&l.events), now_ms);
        if let ButtonAction::Create { event } = &mut action {
            event.author = author;
        }
        let mut plan = PressPlan { local_id: local_id.clone(), create: None, update_id: None, update: vec![] };
        if let Some(config) = &self.config {
            match &action {
                ButtonAction::Create { event } => {
                    let props = event_to_props(event, &config.ontology, &config.baby).map_err(err)?;
                    plan.create = Some(props.into_iter().map(prop_dto).collect());
                }
                ButtonAction::Close { id, end_ms } => {
                    let end = config.ontology.prop("end").ok_or("De ontologie mist end.")?;
                    plan.update_id = Some(id.clone());
                    plan.update = vec![PropDto::new(end, ValueKind::Timestamp, Json::from(*end_ms))];
                }
            }
        }
        if let ButtonAction::Create { event } = &mut action {
            event.id = local_id;
        }
        apply(&mut l.events, &action);
        Ok(plan)
    }

    /// Het nieuwe event van een tik staat in de store onder `subject`.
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
    /// het eind schuift mee. Het scherm ziet ze meteen; sla de teruggegeven
    /// properties op (bij een fout: lees de store opnieuw).
    #[frb(sync)]
    pub fn set_times(&self, id: String, start_ms: i64, end_ms: Option<i64>) -> Result<Vec<PropDto>, String> {
        let start_prop = self.prop("start").ok();
        let end_prop = self.prop("end").ok();
        let mut l = self.local();
        let Some(e) = l.events.iter_mut().find(|e| e.id == id) else { return Ok(vec![]) };
        let instant = e.kind != EventKind::Sleep;
        let end = if instant { Some(start_ms) } else { end_ms.or(e.end_ms) };
        if let Some(end) = end {
            if end < start_ms {
                return Err("De eindtijd ligt voor de begintijd.".into());
            }
        }
        e.start_ms = start_ms;
        e.end_ms = end;
        l.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        let mut out = vec![];
        if let Some(p) = start_prop {
            out.push(PropDto::new(p, ValueKind::Timestamp, Json::from(start_ms)));
        }
        if let (Some(p), Some(end)) = (end_prop, if instant || end_ms.is_some() { end } else { None }) {
            out.push(PropDto::new(p, ValueKind::Timestamp, Json::from(end)));
        }
        Ok(out)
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

    /// Ongedaan maken van [`Self::remove_local`].
    #[frb(sync)]
    pub fn restore_local(&self, id: String) {
        let mut l = self.local();
        if let Some(pos) = l.removed.iter().position(|e| e.id == id) {
            let e = l.removed.remove(pos);
            l.events.push(e);
            l.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        }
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
    fn a_tap_plans_a_resource_and_shows_at_once() {
        let m = family();
        let plan = m.press(Button::Feed, 1_000_000, Some("atomic:agent:me".into())).unwrap();
        let props = plan.create.unwrap();
        assert!(props.contains(&PropDto::new(
            "https://atomicdata.dev/properties/parent",
            ValueKind::Url,
            Json::from("atomic:baby")
        )));
        assert!(props.contains(&PropDto::new("atomic:p-logged-by", ValueKind::Url, Json::from("atomic:agent:me"))));
        assert_eq!(m.dashboard(1_000_000).events[0].id, plan.local_id);
        m.created(plan.local_id, "atomic:feed1".into());
        assert_eq!(m.dashboard(1_000_000).events[0].id, "atomic:feed1");
    }

    #[test]
    fn events_come_back_from_json_ad_and_pending_taps_stay() {
        let m = family();
        let plan = m.press(Button::Diaper, 2_000_000, None).unwrap();
        let stored = serde_json::json!({
            "@id": "atomic:f",
            "https://atomicdata.dev/properties/isA": ["atomic:c-feed"],
            "atomic:p-start": 1_000_000,
        });
        m.set_resources(vec![stored.to_string(), "geen json".into()]);
        let ids: Vec<String> = m.dashboard(2_000_000).events.into_iter().map(|e| e.id).collect();
        assert_eq!(ids, vec![plan.local_id, "atomic:f".to_string()]);
    }

    #[test]
    fn closing_a_sleep_updates_its_end() {
        let m = family();
        let stored = serde_json::json!({
            "@id": "atomic:s",
            "https://atomicdata.dev/properties/isA": ["atomic:c-sleep"],
            "atomic:p-start": 1_000_000,
        });
        m.set_resources(vec![stored.to_string()]);
        let plan = m.press(Button::Sleep, 2_000_000, None).unwrap();
        assert!(plan.create.is_none());
        assert_eq!(plan.update_id.as_deref(), Some("atomic:s"));
        assert_eq!(plan.update, vec![PropDto::new("atomic:p-end", ValueKind::Timestamp, Json::from(2_000_000))]);
    }

    #[test]
    fn demo_plans_nothing_to_store() {
        let m = BabyModel::demo(10_000_000);
        let plan = m.press(Button::Feed, 10_000_000, None).unwrap();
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
