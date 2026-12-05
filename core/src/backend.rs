//! Praat met een Atomic Server via `atomic_lib`. Commits zijn Loro-updates;
//! `atomic_lib` bouwt en ondertekent die, wij leveren alleen de properties.

use crate::mapping::{event_to_props, events_from_body, PropValue, IS_A, PARENT};
use crate::model::{BabyEvent, ButtonAction, Millis};
use crate::ontology::{OntologyUrls, CLASSES, ONTOLOGY_SHORTNAME, PROPERTIES};
use atomic_lib::agents::Agent;
use atomic_lib::values::SubResource;
use atomic_lib::{Resource, Store, Storelike, Value};
use serde::{Deserialize, Serialize};

/// Een nieuwe resource zonder subject: de server geeft hem bij de genesis-commit
/// een `atomic:`-subject.
const NEW_SUBJECT: &str = "did:ad:placeholder";

const URL_SHORTNAME: &str = "https://atomicdata.dev/properties/shortname";
const URL_DESCRIPTION: &str = "https://atomicdata.dev/properties/description";
const URL_DATATYPE: &str = "https://atomicdata.dev/properties/datatype";
const URL_REQUIRES: &str = "https://atomicdata.dev/properties/requires";
const URL_RECOMMENDS: &str = "https://atomicdata.dev/properties/recommends";
const URL_PROPERTIES: &str = "https://atomicdata.dev/properties/properties";
const URL_CLASSES: &str = "https://atomicdata.dev/properties/classes";
const URL_NAME: &str = "https://atomicdata.dev/properties/name";
const CLASS_PROPERTY: &str = "https://atomicdata.dev/classes/Property";
const CLASS_CLASS: &str = "https://atomicdata.dev/classes/Class";
const CLASS_ONTOLOGY: &str = "https://atomicdata.dev/class/ontology";

/// Alles wat een apparaat nodig heeft om te loggen. Wordt na `setup` als JSON
/// op telefoon en horloge bewaard (de agent-secret in de veilige opslag).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Config {
    /// Bijvoorbeeld `https://atomic.example.nl`.
    pub server_url: String,
    /// Base64 agent-secret uit de Atomic-app (per ouder een eigen agent).
    pub agent_secret: String,
    /// Subject van de Baby-resource.
    pub baby: String,
    pub ontology: OntologyUrls,
}

#[derive(Debug, thiserror::Error)]
pub enum BackendError {
    #[error("Atomic: {0}")]
    Atomic(String),
    #[error(transparent)]
    Mapping(#[from] crate::mapping::MappingError),
    #[error("ongeldig antwoord van de server: {0}")]
    Body(String),
}

impl From<atomic_lib::errors::AtomicError> for BackendError {
    fn from(e: atomic_lib::errors::AtomicError) -> Self {
        BackendError::Atomic(e.to_string())
    }
}

pub type Result<T> = std::result::Result<T, BackendError>;

fn to_value(v: PropValue) -> Value {
    match v {
        PropValue::Timestamp(t) => Value::Timestamp(t),
        PropValue::Integer(i) => Value::Integer(i),
        PropValue::Boolean(b) => Value::Boolean(b),
        PropValue::String(s) => Value::String(s),
        PropValue::Markdown(s) => Value::Markdown(s),
        PropValue::Url(u) => Value::AtomicUrl(u.into()),
        PropValue::UrlArray(us) => {
            Value::ResourceArray(us.into_iter().map(|u| SubResource::Subject(u.into())).collect())
        }
    }
}

pub struct AtomicBackend {
    store: Store,
    agent: Agent,
    pub config: Config,
}

impl AtomicBackend {
    pub async fn connect(config: Config) -> Result<Self> {
        let store = Store::init().await?;
        store.set_base_url(config.server_url.trim_end_matches('/'));
        let agent = Agent::from_secret(&config.agent_secret)?;
        store.set_default_agent(agent.clone());
        Ok(AtomicBackend { store, agent, config })
    }

    /// Subject van de ingelogde ouder.
    pub fn agent_subject(&self) -> String {
        self.agent.subject.to_string()
    }

    async fn create(&self, props: Vec<(String, PropValue)>) -> Result<String> {
        let mut r = Resource::new(NEW_SUBJECT.into());
        for (p, v) in props {
            r.set_unsafe(p, to_value(v))?;
        }
        Ok(r.save_remote(&self.store).await?)
    }

    /// Slaat een nieuw event op en geeft het subject terug.
    pub async fn create_event(&self, event: &BabyEvent) -> Result<String> {
        let mut e = event.clone();
        e.author.get_or_insert_with(|| self.agent_subject());
        let props = event_to_props(&e, &self.config.ontology, &self.config.baby)?;
        self.create(props).await
    }

    /// Zet een eindtijd op een bestaand event (een slaap afsluiten).
    pub async fn close_event(&self, id: &str, end_ms: Millis) -> Result<()> {
        let end = self
            .config
            .ontology
            .prop("end")
            .ok_or_else(|| crate::mapping::MappingError::Missing("end".into()))?
            .to_string();
        let mut r = self.store.get_resource(&id.to_string().into()).await?;
        r.set_unsafe(end, Value::Timestamp(end_ms))?;
        r.save_remote(&self.store).await?;
        Ok(())
    }

    /// Voert een knopactie uit. Geeft het subject van een nieuw event terug.
    pub async fn perform(&self, action: &ButtonAction) -> Result<Option<String>> {
        match action {
            ButtonAction::Create { event } => Ok(Some(self.create_event(event).await?)),
            ButtonAction::Close { id, end_ms } => {
                self.close_event(id, *end_ms).await?;
                Ok(None)
            }
        }
    }

    /// De laatste events van deze baby, nieuwste eerst.
    pub async fn recent_events(&self, limit: usize) -> Result<Vec<BabyEvent>> {
        let start = self
            .config
            .ontology
            .prop("start")
            .ok_or_else(|| crate::mapping::MappingError::Missing("start".into()))?;
        let url = format!(
            "{}/query?property={}&value={}&sort_by={}&sort_desc=true&include_nested=true&page_size={}",
            self.config.server_url.trim_end_matches('/'),
            enc(PARENT),
            enc(&self.config.baby),
            enc(start),
            limit
        );
        let body = atomic_lib::client::fetch_body(&url, "application/ad+json", Some(&self.agent)).await?;
        let json: serde_json::Value =
            serde_json::from_str(&body).map_err(|e| BackendError::Body(e.to_string()))?;
        Ok(events_from_body(&json, &self.config.ontology))
    }

    /// Maakt de ontologie aan onder `parent` (bijvoorbeeld je drive) en geeft de
    /// subjects terug. Eenmalig, met `babywatch setup`.
    pub async fn setup_ontology(&self, parent: &str) -> Result<OntologyUrls> {
        let mut urls = OntologyUrls {
            ontology: self
                .create(vec![
                    (IS_A.into(), PropValue::UrlArray(vec![CLASS_ONTOLOGY.into()])),
                    (PARENT.into(), PropValue::Url(parent.into())),
                    (URL_SHORTNAME.into(), PropValue::String(ONTOLOGY_SHORTNAME.into())),
                    (
                        URL_DESCRIPTION.into(),
                        PropValue::Markdown("Babytracking: voedingen, slaap, luiers en de babycamera.".into()),
                    ),
                ])
                .await?,
            ..Default::default()
        };

        for p in PROPERTIES {
            let s = self
                .create(vec![
                    (IS_A.into(), PropValue::UrlArray(vec![CLASS_PROPERTY.into()])),
                    (PARENT.into(), PropValue::Url(urls.ontology.clone())),
                    (URL_SHORTNAME.into(), PropValue::String(p.shortname.into())),
                    (URL_DATATYPE.into(), PropValue::Url(p.datatype.url().into())),
                    (URL_DESCRIPTION.into(), PropValue::Markdown(p.description.into())),
                ])
                .await?;
            urls.properties.insert(p.shortname.into(), s);
        }

        for c in CLASSES {
            let resolve = |names: &[&str]| -> Vec<String> {
                names.iter().filter_map(|n| urls.prop(n).map(str::to_string)).collect()
            };
            let s = self
                .create(vec![
                    (IS_A.into(), PropValue::UrlArray(vec![CLASS_CLASS.into()])),
                    (PARENT.into(), PropValue::Url(urls.ontology.clone())),
                    (URL_SHORTNAME.into(), PropValue::String(c.shortname.into())),
                    (URL_DESCRIPTION.into(), PropValue::Markdown(c.description.into())),
                    (URL_REQUIRES.into(), PropValue::UrlArray(resolve(c.requires))),
                    (URL_RECOMMENDS.into(), PropValue::UrlArray(resolve(c.recommends))),
                ])
                .await?;
            urls.classes.insert(c.shortname.into(), s);
        }

        // Koppel alles aan de ontologie, zodat hij in de Atomic-browser leesbaar is.
        let mut onto = self.store.get_resource(&urls.ontology.clone().into()).await?;
        onto.set_unsafe(
            URL_PROPERTIES.into(),
            to_value(PropValue::UrlArray(urls.properties.values().cloned().collect())),
        )?;
        onto.set_unsafe(
            URL_CLASSES.into(),
            to_value(PropValue::UrlArray(urls.classes.values().cloned().collect())),
        )?;
        onto.save_remote(&self.store).await?;
        Ok(urls)
    }

    /// Maakt de Baby-resource aan.
    pub async fn create_baby(&self, parent: &str, name: &str, birth_ms: Option<Millis>) -> Result<String> {
        let class = self
            .config
            .ontology
            .class("baby")
            .ok_or_else(|| crate::mapping::MappingError::Missing("baby".into()))?;
        let mut props = vec![
            (IS_A.into(), PropValue::UrlArray(vec![class.into()])),
            (PARENT.into(), PropValue::Url(parent.into())),
            (URL_NAME.into(), PropValue::String(name.into())),
        ];
        if let (Some(b), Some(p)) = (birth_ms, self.config.ontology.prop("birth-date")) {
            props.push((p.into(), PropValue::Timestamp(b)));
        }
        self.create(props).await
    }
}

/// Minimale percent-encoding voor query-parameters.
fn enc(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{:02X}", b)),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    #[test]
    fn encodes_urls() {
        assert_eq!(super::enc("https://a.b/c?d"), "https%3A%2F%2Fa.b%2Fc%3Fd");
    }
}
