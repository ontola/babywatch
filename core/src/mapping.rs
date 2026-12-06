//! Omzetten tussen [`BabyEvent`] en JSON-AD-properties. Puur, dus los te testen.

use crate::model::{BabyEvent, EventKind, FeedType};
use crate::ontology::OntologyUrls;
use serde_json::{Map, Value as Json};

pub const IS_A: &str = "https://atomicdata.dev/properties/isA";
pub const PARENT: &str = "https://atomicdata.dev/properties/parent";

/// Eén property-waarde die we naar Atomic schrijven.
#[derive(Debug, Clone, PartialEq)]
pub enum PropValue {
    Timestamp(i64),
    Integer(i64),
    Boolean(bool),
    String(String),
    Markdown(String),
    Url(String),
    UrlArray(Vec<String>),
}

fn kind_shortname(kind: EventKind) -> &'static str {
    match kind {
        EventKind::Feed => "feed",
        EventKind::Sleep => "sleep",
        EventKind::Diaper => "diaper",
    }
}

fn feed_type_str(t: FeedType) -> &'static str {
    match t {
        FeedType::BreastLeft => "breastleft",
        FeedType::BreastRight => "breastright",
        FeedType::Bottle => "bottle",
        FeedType::Solid => "solid",
    }
}

fn feed_type_parse(s: &str) -> Option<FeedType> {
    Some(match s {
        "breastleft" => FeedType::BreastLeft,
        "breastright" => FeedType::BreastRight,
        "bottle" => FeedType::Bottle,
        "solid" => FeedType::Solid,
        _ => return None,
    })
}

#[derive(Debug, thiserror::Error, PartialEq)]
pub enum MappingError {
    #[error("de ontologie mist {0}; draai eerst `babywatch setup`")]
    Missing(String),
}

fn need<'a>(o: Option<&'a str>, what: &str) -> Result<&'a str, MappingError> {
    o.ok_or_else(|| MappingError::Missing(what.to_string()))
}

/// De properties voor een nieuw event onder `baby`.
pub fn event_to_props(
    e: &BabyEvent,
    urls: &OntologyUrls,
    baby: &str,
) -> Result<Vec<(String, PropValue)>, MappingError> {
    let class = need(urls.class(kind_shortname(e.kind)), kind_shortname(e.kind))?;
    let p = |s: &str| need(urls.prop(s), s).map(str::to_string);
    let mut out = vec![
        (IS_A.to_string(), PropValue::UrlArray(vec![class.to_string()])),
        (PARENT.to_string(), PropValue::Url(baby.to_string())),
        (p("start")?, PropValue::Timestamp(e.start_ms)),
    ];
    if let Some(end) = e.end_ms {
        out.push((p("end")?, PropValue::Timestamp(end)));
    }
    if let Some(t) = e.feed_type {
        out.push((p("feed-type")?, PropValue::String(feed_type_str(t).into())));
    }
    if let Some(ml) = e.amount_ml {
        out.push((p("amount-ml")?, PropValue::Integer(ml)));
    }
    if let Some(w) = e.wet {
        out.push((p("wet")?, PropValue::Boolean(w)));
    }
    if let Some(d) = e.dirty {
        out.push((p("dirty")?, PropValue::Boolean(d)));
    }
    if let Some(n) = &e.note {
        out.push((p("description")?, PropValue::Markdown(n.clone())));
    }
    if let Some(a) = &e.author {
        out.push((p("logged-by")?, PropValue::Url(a.clone())));
    }
    Ok(out)
}

/// Leest een event uit een JSON-AD-object. Geeft `None` voor andere resources.
pub fn event_from_json_ad(obj: &Map<String, Json>, urls: &OntologyUrls) -> Option<BabyEvent> {
    let classes: Vec<&str> = obj.get(IS_A)?.as_array()?.iter().filter_map(Json::as_str).collect();
    let kind = [EventKind::Feed, EventKind::Sleep, EventKind::Diaper]
        .into_iter()
        .find(|k| urls.class(kind_shortname(*k)).is_some_and(|c| classes.contains(&c)))?;
    let get = |s: &str| urls.prop(s).and_then(|u| obj.get(u));
    let mut e = BabyEvent::new(kind, get("start")?.as_i64()?);
    e.id = obj.get("@id").and_then(Json::as_str).unwrap_or_default().to_string();
    e.end_ms = get("end").and_then(Json::as_i64);
    e.feed_type = get("feed-type").and_then(Json::as_str).and_then(feed_type_parse);
    e.amount_ml = get("amount-ml").and_then(Json::as_i64);
    e.wet = get("wet").and_then(Json::as_bool);
    e.dirty = get("dirty").and_then(Json::as_bool);
    e.note = get("description").and_then(Json::as_str).map(str::to_string);
    e.author = get("logged-by").and_then(Json::as_str).map(str::to_string);
    Some(e)
}

/// Haalt alle events uit een JSON-AD-antwoord: één resource, een lijst, of een
/// collectie met geneste members (zoals `/query?include_nested=true` teruggeeft).
pub fn events_from_body(body: &Json, urls: &OntologyUrls) -> Vec<BabyEvent> {
    const MEMBERS: &str = "https://atomicdata.dev/properties/collection/members";
    let mut out = vec![];
    let mut visit = |o: &Map<String, Json>| {
        if let Some(e) = event_from_json_ad(o, urls) {
            out.push(e);
        }
    };
    match body {
        Json::Array(items) => items.iter().filter_map(Json::as_object).for_each(&mut visit),
        Json::Object(o) => {
            if let Some(members) = o.get(MEMBERS).and_then(Json::as_array) {
                members.iter().filter_map(Json::as_object).for_each(&mut visit);
            } else {
                visit(o);
            }
        }
        _ => {}
    }
    out
}

// ── Log-entries ──
//
// Sinds 2026-12-06 is een event geen eigen resource meer maar een entry in het
// log van de baby: ChatLog-pagina's, één per dag (zie `atomic_lib::host::log`).
// Een entry is een plat JSON-object met korte veldnamen. `a` (auteur) en `c`
// (aangemaakt) vult Atomic zelf in; `t` is wat de Atomic-app als tekst toont.

/// Het label per soort, zoals de app ze toont.
pub fn kind_label(kind: EventKind) -> &'static str {
    match kind {
        EventKind::Feed => "Eten",
        EventKind::Sleep => "Slapen",
        EventKind::Diaper => "Luier",
    }
}

/// De velden van een event als log-entry.
pub fn event_to_entry(e: &BabyEvent) -> Json {
    let mut o = Map::new();
    o.insert("t".into(), kind_label(e.kind).into());
    o.insert("kind".into(), kind_shortname(e.kind).into());
    o.insert("start".into(), e.start_ms.into());
    if let Some(end) = e.end_ms {
        o.insert("end".into(), end.into());
    }
    if let Some(t) = e.feed_type {
        o.insert("ft".into(), feed_type_str(t).into());
    }
    if let Some(ml) = e.amount_ml {
        o.insert("ml".into(), ml.into());
    }
    if let Some(w) = e.wet {
        o.insert("wet".into(), w.into());
    }
    if let Some(d) = e.dirty {
        o.insert("dirty".into(), d.into());
    }
    if let Some(n) = &e.note {
        o.insert("note".into(), n.clone().into());
    }
    // Wie, wanneer en waarop: bij een nieuw event vult Atomic `a` en `c` zelf
    // in en zet het apparaat `d` en `dev`. Bij aanpassen of terugzetten
    // blijven ze zo staan.
    if let Some(a) = &e.author {
        o.insert("a".into(), a.clone().into());
    }
    if let Some(c) = e.created_ms {
        o.insert("c".into(), c.into());
    }
    if let Some(d) = &e.device {
        o.insert("d".into(), d.clone().into());
    }
    if let Some(k) = &e.device_kind {
        o.insert("dev".into(), k.clone().into());
    }
    Json::Object(o)
}

/// Hoeveel tekens van het node-ID een entry bewaart: genoeg om het apparaat
/// in de ledenlijst terug te vinden, zonder 64 tekens per entry.
pub const DEVICE_ID_LEN: usize = 16;

/// Het begin van een node-ID zoals een entry het bewaart.
pub fn short_device_id(node_id: &str) -> String {
    node_id.trim_start_matches("did:ad:node:").to_lowercase().chars().take(DEVICE_ID_LEN).collect()
}

/// Zet het apparaat waarop een nieuw event gelogd wordt in de velden.
pub fn with_device(mut fields: Json, node_id: Option<&str>, kind: Option<&str>) -> Json {
    if let Json::Object(o) = &mut fields {
        if let Some(id) = node_id.filter(|i| !i.is_empty()) {
            o.entry("d").or_insert_with(|| short_device_id(id).into());
        }
        if let Some(k) = kind {
            o.entry("dev").or_insert_with(|| k.into());
        }
    }
    fields
}

/// Een event uit een log-entry (velden plus `id`). `None` voor iets anders.
pub fn event_from_entry(o: &Map<String, Json>) -> Option<BabyEvent> {
    let kind = match o.get("kind")?.as_str()? {
        "feed" => EventKind::Feed,
        "sleep" => EventKind::Sleep,
        "diaper" => EventKind::Diaper,
        _ => return None,
    };
    let mut e = BabyEvent::new(kind, o.get("start")?.as_i64()?);
    e.id = o.get("id").and_then(Json::as_str).unwrap_or_default().to_string();
    e.end_ms = o.get("end").and_then(Json::as_i64);
    e.feed_type = o.get("ft").and_then(Json::as_str).and_then(feed_type_parse);
    e.amount_ml = o.get("ml").and_then(Json::as_i64);
    e.wet = o.get("wet").and_then(Json::as_bool);
    e.dirty = o.get("dirty").and_then(Json::as_bool);
    e.note = o.get("note").and_then(Json::as_str).map(str::to_string);
    e.author = o.get("a").and_then(Json::as_str).map(str::to_string);
    e.created_ms = o.get("c").and_then(Json::as_i64);
    e.device = o.get("d").and_then(Json::as_str).map(str::to_string);
    e.device_kind = o.get("dev").and_then(Json::as_str).map(str::to_string);
    Some(e)
}

/// Alle events uit een JSON-lijst van entries (zoals de store ze teruggeeft).
pub fn events_from_entries(entries: &Json) -> Vec<BabyEvent> {
    entries
        .as_array()
        .map(|a| a.iter().filter_map(Json::as_object).filter_map(event_from_entry).collect())
        .unwrap_or_default()
}

/// De naam van de dagpagina voor een tijdstip: de lokale datum
/// (`2026-12-06`), met `offset_minutes` het verschil met UTC.
pub fn day_page(ms: i64, offset_minutes: i32) -> String {
    let days = (ms + offset_minutes as i64 * 60_000).div_euclid(86_400_000);
    // Burgerlijke datum uit dagen sinds 1970-01-01 (Howard Hinnant).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    format!("{y:04}-{m:02}-{d:02}")
}

/// Een oud event (een eigen resource) omgezet naar een entry, voor de
/// migratie. De sleutel volgt uit het oude subject, zodat twee apparaten die
/// tegelijk migreren dezelfde entry maken in plaats van twee.
pub struct LegacyEntry {
    pub subject: String,
    pub key: String,
    pub fields: Json,
    pub start_ms: i64,
}

/// Leest een oud event (JSON-AD) als entry. `None` voor andere resources.
pub fn legacy_entry(obj: &Map<String, Json>, urls: &OntologyUrls) -> Option<LegacyEntry> {
    let e = event_from_json_ad(obj, urls)?;
    if e.id.is_empty() {
        return None;
    }
    let mut e = e;
    e.created_ms = Some(e.start_ms);
    let fields = event_to_entry(&e);
    // FNV-1a over het subject: stabiel op elk apparaat.
    let mut h: u32 = 0x811c_9dc5;
    for b in e.id.bytes() {
        h ^= b as u32;
        h = h.wrapping_mul(0x0100_0193);
    }
    Some(LegacyEntry { key: format!("{:x}-{h:08x}", e.start_ms.max(0)), subject: e.id, fields, start_ms: e.start_ms })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn urls() -> OntologyUrls {
        let mut u = OntologyUrls::default();
        for p in crate::ontology::PROPERTIES {
            u.properties.insert(p.shortname.into(), format!("atomic:p-{}", p.shortname));
        }
        for c in crate::ontology::CLASSES {
            u.classes.insert(c.shortname.into(), format!("atomic:c-{}", c.shortname));
        }
        u
    }

    #[test]
    fn roundtrip_sleep() {
        let u = urls();
        let mut e = BabyEvent::new(EventKind::Sleep, 1000);
        e.note = Some("in de wagen".into());
        let props = event_to_props(&e, &u, "atomic:baby").unwrap();
        assert!(props.contains(&(IS_A.into(), PropValue::UrlArray(vec!["atomic:c-sleep".into()]))));
        assert!(props.contains(&(PARENT.into(), PropValue::Url("atomic:baby".into()))));
        assert!(!props.iter().any(|(k, _)| k == "atomic:p-end"));

        let body = json!({
            "https://atomicdata.dev/properties/collection/members": [
                {"@id": "atomic:s1", IS_A: ["atomic:c-sleep"], "atomic:p-start": 1000,
                 "https://atomicdata.dev/properties/description": "in de wagen"},
                {"@id": "atomic:other", IS_A: ["https://atomicdata.dev/classes/Document"]}
            ]
        });
        let events = events_from_body(&body, &u);
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].id, "atomic:s1");
        assert!(events[0].is_open());
        assert_eq!(events[0].note.as_deref(), Some("in de wagen"));
    }

    #[test]
    fn missing_ontology_is_a_clear_error() {
        let e = BabyEvent::new(EventKind::Feed, 1);
        let err = event_to_props(&e, &OntologyUrls::default(), "b").unwrap_err();
        assert_eq!(err, MappingError::Missing("feed".into()));
    }

    #[test]
    fn entries_round_trip_and_stay_small() {
        let mut e = BabyEvent::new(EventKind::Feed, 1000);
        e.end_ms = Some(2000);
        e.amount_ml = Some(90);
        let fields = event_to_entry(&e);
        assert_eq!(fields["t"], json!("Eten"));
        let mut o = fields.as_object().unwrap().clone();
        o.insert("id".into(), json!("atomic:page#k"));
        o.insert("a".into(), json!("did:ad:agent:me"));
        let back = event_from_entry(&o).unwrap();
        assert_eq!(back.id, "atomic:page#k");
        assert_eq!(back.amount_ml, Some(90));
        assert_eq!(back.end_ms, Some(2000));
        assert_eq!(back.author.as_deref(), Some("did:ad:agent:me"));
        assert!(fields.to_string().len() < 80, "{fields}");
        assert_eq!(events_from_entries(&json!([o, {"kind": "other"}])).len(), 1);
    }

    #[test]
    fn who_when_and_device_survive_an_edit() {
        let e = BabyEvent::new(EventKind::Diaper, 1000);
        let node = "did:ad:node:ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef0123456789";
        let fields = with_device(event_to_entry(&e), Some(node), Some("watch"));
        assert_eq!(fields["d"], json!("abcdef0123456789"));
        assert_eq!(fields["dev"], json!("watch"));
        // Zoals de store hem teruggeeft: met auteur, aanmaaktijd en id.
        let mut o = fields.as_object().unwrap().clone();
        o.insert("id".into(), json!("atomic:page#k"));
        o.insert("a".into(), json!("did:ad:agent:joep"));
        o.insert("c".into(), json!(1234));
        let mut back = event_from_entry(&o).unwrap();
        assert_eq!(back.created_ms, Some(1234));
        assert_eq!(back.device.as_deref(), Some("abcdef0123456789"));
        assert_eq!(back.device_kind.as_deref(), Some("watch"));
        // Tijd aanpassen of na wegvegen terugzetten: alles blijft staan.
        back.start_ms = 2000;
        let again = event_to_entry(&back);
        assert_eq!(again["a"], json!("did:ad:agent:joep"));
        assert_eq!(again["c"], json!(1234));
        assert_eq!(again["d"], json!("abcdef0123456789"));
        assert_eq!(again["dev"], json!("watch"));
        // Een apparaat dat al in de velden staat wordt niet overschreven.
        let kept = with_device(again, Some("ffff"), Some("phone"));
        assert_eq!(kept["dev"], json!("watch"));
    }

    #[test]
    fn day_pages_follow_the_local_date() {
        // 2026-12-05 23:30 UTC is in Amsterdam (UTC+1) al 6 december.
        let t = 1_796_513_400_000;
        assert_eq!(day_page(t, 0), "2026-12-05");
        assert_eq!(day_page(t, 60), "2026-12-06");
        assert_eq!(day_page(0, 0), "1970-01-01");
        assert_eq!(day_page(951_782_400_000, 0), "2000-02-29");
    }

    #[test]
    fn legacy_events_get_a_stable_key() {
        let u = urls();
        let obj = json!({"@id": "atomic:old", IS_A: ["atomic:c-feed"], "atomic:p-start": 4096,
                          "atomic:p-logged-by": "did:ad:agent:joep"});
        let a = legacy_entry(obj.as_object().unwrap(), &u).unwrap();
        let b = legacy_entry(obj.as_object().unwrap(), &u).unwrap();
        assert_eq!(a.key, b.key);
        assert!(a.key.starts_with("1000-"), "{}", a.key);
        assert_eq!(a.subject, "atomic:old");
        assert_eq!(a.fields["a"], json!("did:ad:agent:joep"));
        assert_eq!(a.fields["c"], json!(4096));
        let other = json!({"@id": "atomic:old2", IS_A: ["atomic:c-feed"], "atomic:p-start": 4096});
        assert_ne!(legacy_entry(other.as_object().unwrap(), &u).unwrap().key, a.key);
    }
}
