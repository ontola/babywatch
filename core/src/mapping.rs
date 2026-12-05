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
}
