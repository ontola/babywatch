//! De `babytracking`-ontologie: welke Classes en Properties Babywatch in
//! Atomic Data gebruikt.
//!
//! De definities staan hier als data, zodat `babywatch setup` ze op een
//! Atomic Server kan aanmaken. De subjects die de server teruggeeft komen in
//! [`OntologyUrls`] terecht en worden in de app-configuratie bewaard.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub const ONTOLOGY_SHORTNAME: &str = "babytracking";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Datatype {
    Timestamp,
    Integer,
    Float,
    Boolean,
    String,
    Markdown,
    AtomicUrl,
}

impl Datatype {
    pub fn url(self) -> &'static str {
        match self {
            Datatype::Timestamp => "https://atomicdata.dev/datatypes/timestamp",
            Datatype::Integer => "https://atomicdata.dev/datatypes/integer",
            Datatype::Float => "https://atomicdata.dev/datatypes/float",
            Datatype::Boolean => "https://atomicdata.dev/datatypes/boolean",
            Datatype::String => "https://atomicdata.dev/datatypes/string",
            Datatype::Markdown => "https://atomicdata.dev/datatypes/markdown",
            Datatype::AtomicUrl => "https://atomicdata.dev/datatypes/atomicURL",
        }
    }
}

pub struct PropertyDef {
    pub shortname: &'static str,
    pub datatype: Datatype,
    pub description: &'static str,
}

pub struct ClassDef {
    pub shortname: &'static str,
    pub description: &'static str,
    pub requires: &'static [&'static str],
    pub recommends: &'static [&'static str],
}

pub const PROPERTIES: &[PropertyDef] = &[
    PropertyDef { shortname: "start", datatype: Datatype::Timestamp, description: "Wanneer het begon (of gebeurde, bij een moment zoals een luier)." },
    PropertyDef { shortname: "end", datatype: Datatype::Timestamp, description: "Wanneer het eindigde. Leeg bij een slaap die nog loopt." },
    PropertyDef { shortname: "feed-type", datatype: Datatype::String, description: "Soort voeding: breastleft, breastright, bottle of solid." },
    PropertyDef { shortname: "amount-ml", datatype: Datatype::Integer, description: "Hoeveelheid in milliliter, bij flesvoeding." },
    PropertyDef { shortname: "wet", datatype: Datatype::Boolean, description: "De luier was nat." },
    PropertyDef { shortname: "dirty", datatype: Datatype::Boolean, description: "De luier was vies." },
    PropertyDef { shortname: "logged-by", datatype: Datatype::AtomicUrl, description: "De agent (ouder) die dit event logde." },
    PropertyDef { shortname: "birth-date", datatype: Datatype::Timestamp, description: "Geboortedatum en -tijd van de baby." },
    PropertyDef { shortname: "crop-x", datatype: Datatype::Float, description: "Linkerkant van de camera-uitsnede, als fractie (0 tot 1) van de beeldbreedte." },
    PropertyDef { shortname: "crop-y", datatype: Datatype::Float, description: "Bovenkant van de camera-uitsnede, als fractie van de beeldhoogte." },
    PropertyDef { shortname: "crop-width", datatype: Datatype::Float, description: "Breedte van de camera-uitsnede, als fractie van de beeldbreedte." },
    PropertyDef { shortname: "crop-height", datatype: Datatype::Float, description: "Hoogte van de camera-uitsnede, als fractie van de beeldhoogte." },
    PropertyDef { shortname: "weight-g", datatype: Datatype::Integer, description: "Gewicht van de baby in gram, bij een groeimeting." },
    PropertyDef { shortname: "length-mm", datatype: Datatype::Integer, description: "Lengte van de baby in millimeter (liggend gemeten tot 2 jaar), bij een groeimeting." },
    PropertyDef { shortname: "head-circumference-mm", datatype: Datatype::Integer, description: "Hoofdomtrek van de baby in millimeter, bij een groeimeting." },
    PropertyDef { shortname: "sex", datatype: Datatype::String, description: "Geslacht van de baby voor de groeicurves: female of male." },
    PropertyDef { shortname: "camera-entity", datatype: Datatype::String, description: "Home Assistant entity-id van de camera, bijvoorbeeld camera.kinderkamer." },
];

pub const CLASSES: &[ClassDef] = &[
    ClassDef { shortname: "baby", description: "Een baby die gevolgd wordt. Alle events hangen hieronder.", requires: &["name"], recommends: &["birth-date", "sex"] },
    ClassDef { shortname: "feed", description: "Een voeding.", requires: &["start"], recommends: &["end", "feed-type", "amount-ml", "description", "logged-by"] },
    ClassDef { shortname: "sleep", description: "Een slaap. Zonder eind loopt hij nog.", requires: &["start"], recommends: &["end", "description", "logged-by"] },
    ClassDef { shortname: "diaper", description: "Een luierverschoning.", requires: &["start"], recommends: &["wet", "dirty", "description", "logged-by"] },
    ClassDef { shortname: "measurement", description: "Een groeimeting: gewicht, lengte en/of hoofdomtrek op een moment. De app bewaart metingen als entries in het groeilog van het gezin, met deze shortnames als veldnamen.", requires: &["start"], recommends: &["weight-g", "length-mm", "head-circumference-mm", "description", "logged-by"] },
    ClassDef { shortname: "camera", description: "Een camera bij de baby, met de uitsnede die op het bedje inzoomt.", requires: &["camera-entity"], recommends: &["crop-x", "crop-y", "crop-width", "crop-height"] },
];

/// Standaard Atomic-properties die we hergebruiken in plaats van ze opnieuw te definiëren.
pub fn builtin_property(shortname: &str) -> Option<&'static str> {
    match shortname {
        "name" => Some("https://atomicdata.dev/properties/name"),
        "description" => Some("https://atomicdata.dev/properties/description"),
        _ => None,
    }
}

/// De subjects van de ontologie op de server van de gebruiker.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct OntologyUrls {
    pub ontology: String,
    /// shortname -> subject
    pub properties: BTreeMap<String, String>,
    /// shortname -> subject
    pub classes: BTreeMap<String, String>,
}

impl OntologyUrls {
    pub fn prop(&self, shortname: &str) -> Option<&str> {
        builtin_property(shortname).or_else(|| self.properties.get(shortname).map(String::as_str))
    }

    pub fn class(&self, shortname: &str) -> Option<&str> {
        self.classes.get(shortname).map(String::as_str)
    }

    /// Controleert of elke property en class uit de definitie een subject heeft.
    pub fn missing(&self) -> Vec<String> {
        let mut out = vec![];
        for p in PROPERTIES {
            if !self.properties.contains_key(p.shortname) {
                out.push(format!("property {}", p.shortname));
            }
        }
        for c in CLASSES {
            if !self.classes.contains_key(c.shortname) {
                out.push(format!("class {}", c.shortname));
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_class_field_is_defined() {
        for c in CLASSES {
            for p in c.requires.iter().chain(c.recommends.iter()) {
                let known = PROPERTIES.iter().any(|d| d.shortname == *p) || builtin_property(p).is_some();
                assert!(known, "class {} noemt onbekende property {}", c.shortname, p);
            }
        }
    }

    #[test]
    fn shortnames_are_unique() {
        let mut seen = std::collections::HashSet::new();
        for p in PROPERTIES {
            assert!(seen.insert(p.shortname), "dubbele property {}", p.shortname);
        }
    }
}
