//! Wat een gezin deelt en hoe je het terugvindt, zonder opslag: de config,
//! de uitnodiging en het teruglezen van de config uit de resources van een
//! gesynchroniseerde drive. Puur, zodat de telefoon (die zijn store via
//! atomic_store_flutter in Dart heeft) en het horloge hetzelfde doen.

use crate::mapping::IS_A;
use crate::ontology::{OntologyUrls, ONTOLOGY_SHORTNAME};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value as Json};

pub const URL_SHORTNAME: &str = "https://atomicdata.dev/properties/shortname";
pub const URL_NAME: &str = "https://atomicdata.dev/properties/name";
pub const URL_PROPERTIES: &str = "https://atomicdata.dev/properties/properties";
pub const URL_CLASSES: &str = "https://atomicdata.dev/properties/classes";
pub const CLASS_ONTOLOGY: &str = "https://atomicdata.dev/class/ontology";

/// Wat elk apparaat van het gezin deelt. Geen geheimen: de agent-secret gaat
/// apart, naar de veilige opslag.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Config {
    /// De drive met alle babydata.
    pub drive: String,
    /// Subject van de Baby-resource.
    pub baby: String,
    pub ontology: OntologyUrls,
    /// Iroh node-ID's van andere apparaten om mee te syncen.
    #[serde(default)]
    pub peers: Vec<String>,
}

/// Een uitnodiging voor de andere ouder. Bewust klein (ongeveer 1 kB), zodat hij
/// in een link en een QR-code past: alleen het getekende invite-token, het
/// apparaat dat hem kan inwisselen en de drive. De rest (baby, ontologie) staat
/// in de drive zelf en komt na het syncen mee.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Invite {
    #[serde(rename = "t")]
    pub token: String,
    /// Het apparaat dat de uitnodiging kan inwisselen.
    #[serde(rename = "n")]
    pub node_id: String,
    #[serde(rename = "d")]
    pub drive: String,
}

/// Linkvorm van een uitnodiging: `babywatch://join/<ticket>`.
pub const INVITE_LINK_PREFIX: &str = "babywatch://join/";

const NOT_AN_INVITE: &str = "Dit is geen geldige uitnodiging.";

impl Invite {
    /// Het ticket: base64url van de JSON, zonder opvulling.
    pub fn to_ticket(&self) -> String {
        use base64::Engine;
        base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(serde_json::to_vec(self).unwrap_or_default())
    }

    pub fn to_link(&self) -> String {
        format!("{INVITE_LINK_PREFIX}{}", self.to_ticket())
    }

    /// Leest een ticket, een volledige link (ook een https-link met het
    /// ticket na de laatste `/` of `#`), of de oude JSON-vorm.
    pub fn parse(input: &str) -> Result<Invite, String> {
        use base64::Engine;
        let s = input.trim();
        if s.starts_with('{') {
            return serde_json::from_str(s).map_err(|e| e.to_string());
        }
        let ticket = s.rsplit(['/', '#', '=']).next().unwrap_or(s);
        let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD
            .decode(ticket.trim_end_matches('='))
            .map_err(|_| NOT_AN_INVITE.to_string())?;
        serde_json::from_slice(&bytes).map_err(|_| NOT_AN_INVITE.to_string())
    }
}

fn str_of<'a>(r: &'a Map<String, Json>, prop: &str) -> Option<&'a str> {
    r.get(prop).and_then(Json::as_str)
}

fn subjects_of(r: &Map<String, Json>, prop: &str) -> Vec<String> {
    match r.get(prop) {
        Some(Json::Array(a)) => a.iter().filter_map(Json::as_str).map(str::to_string).collect(),
        Some(Json::String(s)) => vec![s.clone()],
        _ => vec![],
    }
}

fn is_a(r: &Map<String, Json>, class: &str) -> bool {
    subjects_of(r, IS_A).iter().any(|c| c == class)
}

/// Leest de config (ontologie en baby) terug uit de resources van een
/// gesynchroniseerde drive: JSON-AD-objecten met `@id`, zoals de kinderen van
/// de drive en van de ontologie. Zo hoeft een uitnodiging die niet mee te
/// sturen.
pub fn discover_config(drive: &str, resources: &[Map<String, Json>]) -> Result<Config, String> {
    let id = |r: &Map<String, Json>| str_of(r, "@id").unwrap_or_default().to_string();
    let onto = resources
        .iter()
        .find(|r| is_a(r, CLASS_ONTOLOGY) && str_of(r, URL_SHORTNAME) == Some(ONTOLOGY_SHORTNAME))
        .ok_or("De babydata is nog niet binnen. Probeer het zo opnieuw.")?;
    let mut urls = OntologyUrls { ontology: id(onto), ..Default::default() };
    for (list, out) in [(URL_PROPERTIES, &mut urls.properties), (URL_CLASSES, &mut urls.classes)] {
        for subject in subjects_of(onto, list) {
            if let Some(n) = resources.iter().find(|r| id(r) == subject).and_then(|r| str_of(r, URL_SHORTNAME)) {
                out.insert(n.to_string(), subject);
            }
        }
    }
    let baby_class = urls.class("baby").ok_or("De ontologie mist de class baby.")?.to_string();
    let baby = resources
        .iter()
        .find(|r| is_a(r, &baby_class))
        .ok_or("Geen baby gevonden in de gezinsdata.")?;
    Ok(Config { drive: drive.to_string(), baby: id(baby), ontology: urls, peers: vec![] })
}

/// Naam en geboortedatum uit de baby-resource (JSON-AD).
pub fn baby_info(baby: &Map<String, Json>, urls: &OntologyUrls) -> (String, Option<i64>) {
    let name = str_of(baby, URL_NAME).unwrap_or_default().to_string();
    let birth = urls.prop("birth-date").and_then(|p| baby.get(p)).and_then(|v| match v {
        Json::Number(n) => n.as_i64(),
        Json::String(s) => s.parse().ok(),
        _ => None,
    });
    (name, birth)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn obj(v: Json) -> Map<String, Json> {
        v.as_object().unwrap().clone()
    }

    #[test]
    fn finds_ontology_and_baby_in_a_drive() {
        let resources = vec![
            obj(json!({"@id": "atomic:onto", IS_A: [CLASS_ONTOLOGY], URL_SHORTNAME: "babytracking",
                URL_PROPERTIES: ["atomic:p-start", "atomic:p-birth"], URL_CLASSES: ["atomic:c-baby"]})),
            obj(json!({"@id": "atomic:p-start", URL_SHORTNAME: "start"})),
            obj(json!({"@id": "atomic:p-birth", URL_SHORTNAME: "birth-date"})),
            obj(json!({"@id": "atomic:c-baby", URL_SHORTNAME: "baby"})),
            obj(json!({"@id": "atomic:baby", IS_A: ["atomic:c-baby"], URL_NAME: "Mila", "atomic:p-birth": 1_700_000_000_000i64})),
        ];
        let c = discover_config("atomic:drive", &resources).unwrap();
        assert_eq!(c.baby, "atomic:baby");
        assert_eq!(c.ontology.prop("start"), Some("atomic:p-start"));
        assert_eq!(baby_info(&resources[4], &c.ontology), ("Mila".into(), Some(1_700_000_000_000)));
        assert!(discover_config("atomic:drive", &resources[1..]).is_err());
    }

    #[test]
    fn invite_round_trips() {
        let inv = Invite { token: "eyJhIjoxfQ".into(), node_id: "ab".repeat(32), drive: "atomic:s_x".into() };
        assert_eq!(Invite::parse(&inv.to_link()).unwrap(), inv);
        assert!(Invite::parse("onzin").is_err());
    }
}
