//! Lokale Atomic-node per apparaat. Alles wordt eerst lokaal opgeslagen (een
//! redb-bestand) en daarna peer-to-peer gesynct via Iroh: telefoons en horloges
//! van het gezin praten rechtstreeks met elkaar. Een server is niet nodig; een
//! altijd-aan node zoals atomic.place kan gewoon als extra peer meedoen.
//!
//! Alle babydata staat in één eigen drive. Wie die drive kan lezen en schrijven
//! regelt Atomic zelf: de eigen apparaten van een ouder delen diens agent, de
//! andere ouder komt erbij met een uitnodiging (invite-token).

use crate::mapping::{day_page, event_to_entry, events_from_entries, legacy_entry, with_device, PropValue, IS_A, PARENT};
use crate::model::{BabyEvent, ButtonAction, Millis};
use crate::ontology::{OntologyUrls, CLASSES, ONTOLOGY_SHORTNAME, PROPERTIES};
use atomic_lib::agents::ForAgent;
use atomic_lib::commit::{Commit, CommitBuilder, CommitOpts};
use atomic_lib::storelike::Query;
use atomic_lib::values::SubResource;
use atomic_lib::{Db, Storelike, Value};
use std::path::Path;

/// Verschil met UTC in minuten, voor de dagpagina's. Zet hem bij het
/// opstarten met [`set_utc_offset_minutes`]; standaard UTC.
static UTC_OFFSET: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

pub fn set_utc_offset_minutes(minutes: i32) {
    UTC_OFFSET.store(minutes, std::sync::atomic::Ordering::Relaxed);
}

fn utc_offset_minutes() -> i32 {
    UTC_OFFSET.load(std::sync::atomic::Ordering::Relaxed)
}

/// Net verwijderde entries, voor ongedaan maken.
fn removed() -> std::sync::MutexGuard<'static, std::collections::HashMap<String, serde_json::Value>> {
    static REMOVED: std::sync::OnceLock<std::sync::Mutex<std::collections::HashMap<String, serde_json::Value>>> =
        std::sync::OnceLock::new();
    REMOVED.get_or_init(Default::default).lock().unwrap_or_else(|e| e.into_inner())
}

const URL_SHORTNAME: &str = "https://atomicdata.dev/properties/shortname";
const URL_DESCRIPTION: &str = "https://atomicdata.dev/properties/description";
const URL_DATATYPE: &str = "https://atomicdata.dev/properties/datatype";
const URL_REQUIRES: &str = "https://atomicdata.dev/properties/requires";
const URL_RECOMMENDS: &str = "https://atomicdata.dev/properties/recommends";
const URL_PROPERTIES: &str = "https://atomicdata.dev/properties/properties";
const URL_CLASSES: &str = "https://atomicdata.dev/properties/classes";
const URL_NAME: &str = "https://atomicdata.dev/properties/name";
const URL_READ: &str = "https://atomicdata.dev/properties/read";
const CLASS_PROPERTY: &str = "https://atomicdata.dev/classes/Property";
const CLASS_CLASS: &str = "https://atomicdata.dev/classes/Class";
const CLASS_ONTOLOGY: &str = "https://atomicdata.dev/class/ontology";
const CLASS_BOOKMARK: &str = "https://atomicdata.dev/class/Bookmark";
const URL_BOOKMARK_URL: &str = "https://atomicdata.dev/property/url";
/// Naam van de verwijzing naar de gezinsdrive in de privé drive van een ouder.
const FAMILY_POINTER: &str = "Babywatch-gezin";

pub use crate::family::{Config, Invite, INVITE_LINK_PREFIX};

#[derive(Debug, thiserror::Error)]
pub enum BackendError {
    #[error("Atomic: {0}")]
    Atomic(String),
    #[error(transparent)]
    Mapping(#[from] crate::mapping::MappingError),
    #[error("{0}")]
    Other(String),
}

impl From<atomic_lib::errors::AtomicError> for BackendError {
    fn from(e: atomic_lib::errors::AtomicError) -> Self {
        BackendError::Atomic(e.to_string())
    }
}

impl From<String> for BackendError {
    fn from(e: String) -> Self {
        BackendError::Other(e)
    }
}

impl From<&str> for BackendError {
    fn from(e: &str) -> Self {
        BackendError::Other(e.to_string())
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

/// Opent (of maakt) de lokale database in `dir`.
pub async fn open_db(dir: &Path) -> Result<Db> {
    // Eén handle per store per proces: een tweede open (hot restart van de
    // app, of een herstarte service op het horloge) krijgt dezelfde Db terug
    // in plaats van "already open in this process".
    static OPEN: tokio::sync::Mutex<Vec<(std::path::PathBuf, Db)>> = tokio::sync::Mutex::const_new(Vec::new());
    let mut open = OPEN.lock().await;
    if let Some((_, db)) = open.iter().find(|(d, _)| d == dir) {
        return Ok(db.clone());
    }
    let uploads = dir.join("uploads");
    std::fs::create_dir_all(&uploads).map_err(|e| e.to_string())?;
    let db = Db::init_redb_file(dir, None, &uploads).await?;
    open.push((dir.to_path_buf(), db.clone()));
    Ok(db)
}

/// De ouder op dit apparaat: een bestaande (uit een secret) of een nieuwe.
/// Zorgt in beide gevallen dat de privé drive er lokaal is; die is afgeleid
/// van de sleutel, dus op elk apparaat dezelfde.
async fn identity(db: &Db, agent_secret: Option<&str>, parent_name: &str) -> Result<(atomic_lib::agents::Agent, String)> {
    match agent_secret {
        Some(secret) => {
            let loaded = db.load_agent_from_secret(secret).await?;
            let home = db.ensure_private_drive().await?;
            db.set_active_drive(&home)?;
            Ok((loaded.agent, secret.to_string()))
        }
        None => {
            let (agent, _private) = db.setup(parent_name).await?;
            let secret = agent.build_secret()?;
            Ok((agent, secret))
        }
    }
}

/// Eén apparaat: lokale store plus de babyconfiguratie.
#[derive(Clone)]
pub struct BabyNode {
    db: Db,
    pub config: Config,
    /// Soort apparaat dat nieuwe events logt ("phone", "tablet", "watch"),
    /// voor "gelogd op" bij elke entry.
    pub device_kind: Option<String>,
}

impl BabyNode {
    /// Eerste apparaat van het gezin: maakt een agent, de babydrive, de
    /// ontologie en de baby. Geeft de node en de agent-secret terug.
    pub async fn create_family(
        dir: &Path,
        parent_name: &str,
        baby_name: &str,
        birth_ms: Option<Millis>,
    ) -> Result<(Self, String)> {
        Self::create_family_as(dir, None, parent_name, baby_name, birth_ms).await
    }

    /// Als [`Self::create_family`], maar met een bestaande ouder-identiteit
    /// (bijvoorbeeld van een Atomic-account) in plaats van een nieuwe.
    pub async fn create_family_as(
        dir: &Path,
        agent_secret: Option<&str>,
        parent_name: &str,
        baby_name: &str,
        birth_ms: Option<Millis>,
    ) -> Result<(Self, String)> {
        let db = open_db(dir).await?;
        let (agent, secret) = identity(&db, agent_secret, parent_name).await?;
        let drive = db.create_drive(&format!("Babywatch {baby_name}")).await?;
        // Alleen deze ouder mag lezen, niet iedereen (de standaard).
        let mut d = db.get_resource(&drive.as_str().into()).await?;
        d.set_unsafe(
            URL_READ.into(),
            Value::ResourceArray(vec![SubResource::Subject(agent.subject.clone())]),
        )?;
        d.save_locally(&db).await?;

        let mut node = BabyNode {
            device_kind: None,
            db,
            config: Config { drive: drive.clone(), ..Default::default() },
        };
        node.config.ontology = node.setup_ontology(&drive).await?;
        node.config.baby = node.create_baby(&drive, baby_name, birth_ms).await?;
        Ok((node, secret))
    }

    /// Nog een apparaat van dezelfde ouder (het horloge): zelfde agent, de
    /// data komt via sync binnen.
    pub async fn join(dir: &Path, agent_secret: &str, config: Config) -> Result<Self> {
        let db = open_db(dir).await?;
        db.load_agent_from_secret(agent_secret).await?;
        db.set_active_drive(&config.drive)?;
        Ok(BabyNode { db, config, device_kind: None })
    }

    /// Leest de config (ontologie en baby) uit een gesynchroniseerde drive.
    /// Zo hoeft een uitnodiging die niet mee te sturen.
    pub async fn discover_config(&mut self) -> Result<()> {
        let drive = self.config.drive.clone();
        let find = |prop: &str, value: Value| {
            let mut q = Query::new();
            q.property = Some(prop.to_string());
            q.value = Some(value);
            q.include_nested = true;
            q.include_external = true;
            q.for_agent = ForAgent::Sudo;
            q.drive = Some(drive.as_str().into());
            q
        };
        let shortname = |r: &atomic_lib::Resource| r.get(URL_SHORTNAME).ok().map(|v| v.to_string());
        let ontologies = self
            .db
            .query(&find(IS_A, Value::AtomicUrl(CLASS_ONTOLOGY.into())))
            .await?;
        let onto = ontologies
            .resources
            .into_iter()
            .find(|r| shortname(r).as_deref() == Some(ONTOLOGY_SHORTNAME))
            .ok_or("De babydata is nog niet binnen. Probeer het zo opnieuw.")?;
        let mut urls = OntologyUrls { ontology: onto.get_subject().to_string(), ..Default::default() };
        for (list, out) in [(URL_PROPERTIES, &mut urls.properties), (URL_CLASSES, &mut urls.classes)] {
            if let Ok(v) = onto.get(list) {
                for subject in v.to_subjects(None).unwrap_or_default() {
                    if let Ok(r) = self.db.get_resource(&subject.as_str().into()).await {
                        if let Some(n) = shortname(&r) {
                            out.insert(n, subject.to_string());
                        }
                    }
                }
            }
        }
        let baby_class = urls.class("baby").ok_or("De ontologie mist de class baby.")?.to_string();
        let babies = self
            .db
            .query(&find(IS_A, Value::AtomicUrl(baby_class.into())))
            .await?;
        let baby = babies.resources.first().ok_or("Geen baby gevonden in de gezinsdata.")?;
        self.config.baby = baby.get_subject().to_string();
        self.config.ontology = urls;
        Ok(())
    }

    /// Op een store die al open is, zoals de `AtomicNode` van atomic_kotlin
    /// op het horloge. Agent, drive en peers regelt die node zelf.
    pub fn from_db(db: Db, config: Config) -> Self {
        BabyNode { db, config, device_kind: None }
    }

    /// Opent een apparaat dat al eens gekoppeld is.
    pub async fn open(dir: &Path, agent_secret: &str, config: Config) -> Result<Self> {
        Self::join(dir, agent_secret, config).await
    }

    pub fn db(&self) -> &Db {
        &self.db
    }

    /// De eigen, privé drive van deze ouder (afgeleid van de sleutel), als
    /// die op dit apparaat staat.
    fn home(&self) -> Option<String> {
        let home = self.db.private_drive_subject().ok()?;
        self.db.has_stored_resource(&home.as_str().into()).then_some(home)
    }

    /// Welke gezinsdrive de verwijzing in de privé drive `home` noemt.
    async fn family_pointer(db: &Db, home: &str) -> Option<String> {
        let mut q = Query::new();
        q.property = Some(IS_A.to_string());
        q.value = Some(Value::AtomicUrl(CLASS_BOOKMARK.into()));
        q.include_nested = true;
        q.include_external = true;
        q.for_agent = ForAgent::Sudo;
        q.drive = Some(home.into());
        let found = db.query(&q).await.ok()?;
        found.resources.into_iter().find_map(|r| {
            let name = r.get(URL_NAME).ok()?.to_string();
            (name == FAMILY_POINTER).then(|| r.get(URL_BOOKMARK_URL).ok().map(|v| v.to_string()))?
        })
    }

    /// Zet in de privé drive van deze ouder een verwijzing naar de
    /// gezinsdrive. Daarmee vindt een nieuw apparaat met dezelfde sleutel
    /// het gezin terug. Doet niets als die er al staat.
    pub async fn remember_family(&self) -> Result<()> {
        let Some(home) = self.home() else { return Ok(()) };
        if self.config.drive.is_empty() {
            return Ok(());
        }
        if Self::family_pointer(&self.db, &home).await.as_deref() == Some(self.config.drive.as_str()) {
            return Ok(());
        }
        self.db
            .create_resource(
                CLASS_BOOKMARK,
                &home,
                FAMILY_POINTER,
                Some(vec![(URL_BOOKMARK_URL, Value::String(self.config.drive.clone()))]),
            )
            .await?;
        Ok(())
    }

    /// Subject van de ouder die op dit apparaat logt.
    /// Naam van de ouder (de agent van dit apparaat).
    pub fn agent_name(&self) -> Option<String> {
        self.db.get_default_agent().ok()?.name
    }

    pub fn agent_subject(&self) -> Result<String> {
        Ok(self.db.get_default_agent()?.subject.to_string())
    }

    async fn create(&self, props: Vec<(String, PropValue)>) -> Result<String> {
        let agent = self.db.get_default_agent()?;
        let mut builder = CommitBuilder::new("placeholder".into());
        for (p, v) in props {
            builder.set(p, to_value(v));
        }
        let commit = Commit::create_did(builder, &agent, &self.db).await?;
        let subject = commit.subject.to_string();
        let opts = CommitOpts {
            validate_signature: true,
            validate_timestamp: false,
            validate_rights: false,
            update_index: true,
            ..CommitOpts::no_validations_no_index()
        };
        self.db.apply_commit(commit, &opts).await?;
        Ok(subject)
    }

    fn runtime(&self) -> atomic_lib::runtime::AtomicNode {
        atomic_lib::runtime::AtomicNode::from_db(self.db.clone())
    }

    /// De velden van entry `id` zoals ze nu zijn.
    async fn entry(&self, id: &str) -> Result<serde_json::Value> {
        let (page, key) = id.rsplit_once('#').ok_or_else(|| format!("Geen entry-id: {id}"))?;
        let mut r = self.db.get_resource(&page.to_string().into()).await?;
        let v = r.live_doc()?.get_entry(key).ok_or_else(|| format!("Entry {id} bestaat niet (meer)"))?;
        let mut json = serde_json::to_value(v).map_err(|e| e.to_string())?;
        if let serde_json::Value::Object(o) = &mut json {
            o.insert("id".into(), id.into());
        }
        Ok(json)
    }

    /// Slaat een nieuw event op, als entry op de dagpagina van zijn begintijd,
    /// en geeft het id (`<pagina>#<sleutel>`) terug. De auteur is de agent van
    /// dit apparaat; ook het apparaat zelf komt erbij.
    pub async fn create_event(&self, event: &BabyEvent) -> Result<String> {
        let page = day_page(event.start_ms, utc_offset_minutes());
        let fields = with_device(
            event_to_entry(event),
            atomic_lib::sync::peer::get_node_id(),
            self.device_kind.as_deref(),
        );
        Ok(atomic_lib::host::log::append_log_entry(
            &self.runtime(),
            &atomic_lib::host::NoPush,
            &self.config.baby,
            &fields,
            Some(&page),
            None,
        )
        .await?)
    }

    async fn rewrite(&self, id: &str, change: impl FnOnce(&mut BabyEvent)) -> Result<()> {
        let mut obj = self.entry(id).await?;
        let o = obj.as_object_mut().ok_or("Entry is geen object")?;
        let mut e = crate::mapping::event_from_entry(o).ok_or("Entry is geen babyevent")?;
        change(&mut e);
        atomic_lib::host::log::put_log_entry(&self.runtime(), &atomic_lib::host::NoPush, id, &event_to_entry(&e))
            .await?;
        Ok(())
    }

    /// Zet een eindtijd op een bestaand event (een slaap afsluiten).
    pub async fn close_event(&self, id: &str, end_ms: Millis) -> Result<()> {
        self.rewrite(id, |e| e.end_ms = Some(end_ms)).await
    }

    /// Past begin- en eindtijd van een event aan. `end_ms: None` laat de eindtijd
    /// zoals hij is.
    pub async fn set_times(&self, id: &str, start_ms: Millis, end_ms: Option<Millis>) -> Result<()> {
        self.rewrite(id, |e| {
            e.start_ms = start_ms;
            if end_ms.is_some() {
                e.end_ms = end_ms;
            }
        })
        .await
    }

    /// Naam en geboortedatum van de baby, uit de gedeelde drive. Zo zien
    /// beide ouders hetzelfde, ook wie via een uitnodiging meedoet.
    pub async fn baby_info(&self) -> Result<(String, Option<Millis>)> {
        let r = self.db.get_resource(&self.config.baby.clone().into()).await?;
        let name = r.get(URL_NAME).map(|v| v.to_string()).unwrap_or_default();
        let birth = self
            .config
            .ontology
            .prop("birth-date")
            .and_then(|p| r.get(p).ok())
            .and_then(|v| match v {
                Value::Timestamp(t) => Some(*t),
                _ => v.to_string().parse().ok(),
            });
        Ok((name, birth))
    }

    /// Past naam en/of geboortedatum van de baby aan in de gedeelde drive.
    pub async fn set_baby(&self, name: Option<&str>, birth_ms: Option<Millis>) -> Result<()> {
        let mut r = self.db.get_resource(&self.config.baby.clone().into()).await?;
        if let Some(n) = name.filter(|n| !n.is_empty()) {
            r.set_unsafe(URL_NAME.into(), Value::String(n.into()))?;
        }
        if let (Some(b), Some(p)) = (birth_ms, self.config.ontology.prop("birth-date")) {
            r.set_unsafe(p.into(), Value::Timestamp(b))?;
        }
        r.save_locally(&self.db).await?;
        Ok(())
    }

    /// Verwijdert een event. [`Self::restore_event`] zet het terug onder
    /// hetzelfde id, zolang dit proces draait.
    pub async fn delete_event(&self, id: &str) -> Result<()> {
        let fields = self.entry(id).await?;
        removed().insert(id.to_string(), fields);
        atomic_lib::host::log::remove_log_entry(&self.runtime(), &atomic_lib::host::NoPush, id).await?;
        Ok(())
    }

    /// Zet een verwijderd event terug.
    pub async fn restore_event(&self, id: &str) -> Result<()> {
        let fields = removed().remove(id).ok_or("Dit event is niet net verwijderd.")?;
        atomic_lib::host::log::put_log_entry(&self.runtime(), &atomic_lib::host::NoPush, id, &fields).await?;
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

    /// De laatste events van deze baby uit de lokale store, nieuwste eerst.
    pub async fn recent_events(&self, limit: usize) -> Result<Vec<BabyEvent>> {
        let entries = atomic_lib::host::log::recent_log_entries(&self.db, &self.config.baby, limit).await?;
        let mut events = events_from_entries(&serde_json::Value::Array(entries));
        events.sort_by(|a, b| b.start_ms.cmp(&a.start_ms));
        Ok(events)
    }

    /// Een event zoals vóór het log: een eigen resource. Alleen om de migratie te testen.
    #[doc(hidden)]
    pub async fn create_legacy_event(&self, event: &BabyEvent) -> Result<String> {
        let props = crate::mapping::event_to_props(event, &self.config.ontology, &self.config.baby)?;
        self.create(props).await
    }

    /// Zet events van vóór het log (elk een eigen resource onder de baby) om
    /// naar entries en ruimt de oude resources op. Twee apparaten die dit
    /// tegelijk doen maken dezelfde entries. Geeft het aantal omgezette events.
    pub async fn migrate_legacy_events(&self) -> Result<usize> {
        let mut q = Query::new_prop_val(PARENT, &self.config.baby);
        q.include_external = true;
        q.for_agent = ForAgent::Sudo;
        q.drive = Some(self.config.drive.as_str().into());
        let found = self.db.query(&q).await?;
        let mut n = 0;
        for subject in &found.subjects {
            let Ok(r) = self.db.get_resource(subject).await else { continue };
            let Ok(json) = r.to_json_ad(None) else { continue };
            let Ok(mut obj) = serde_json::from_str::<serde_json::Map<String, serde_json::Value>>(&json) else {
                continue;
            };
            obj.insert("@id".into(), subject.to_string().into());
            let Some(old) = legacy_entry(&obj, &self.config.ontology) else { continue };
            atomic_lib::host::log::append_log_entry(
                &self.runtime(),
                &atomic_lib::host::NoPush,
                &self.config.baby,
                &old.fields,
                Some(&day_page(old.start_ms, utc_offset_minutes())),
                Some(&old.key),
            )
            .await?;
            let mut r = r;
            r.destroy(&self.db).await?;
            n += 1;
        }
        Ok(n)
    }

    /// Maakt de ontologie aan in de drive en geeft de subjects terug.
    async fn setup_ontology(&self, parent: &str) -> Result<OntologyUrls> {
        let mut urls = OntologyUrls {
            ontology: self
                .create(vec![
                    (IS_A.into(), PropValue::UrlArray(vec![CLASS_ONTOLOGY.into()])),
                    (PARENT.into(), PropValue::Url(parent.into())),
                    (URL_SHORTNAME.into(), PropValue::String(ONTOLOGY_SHORTNAME.into())),
                    (
                        URL_DESCRIPTION.into(),
                        PropValue::Markdown("Babytracking: eten, slapen, luiers en de babycamera.".into()),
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
        let mut onto = self.db.get_resource(&urls.ontology.clone().into()).await?;
        onto.set_unsafe(
            URL_PROPERTIES.into(),
            to_value(PropValue::UrlArray(urls.properties.values().cloned().collect())),
        )?;
        onto.set_unsafe(
            URL_CLASSES.into(),
            to_value(PropValue::UrlArray(urls.classes.values().cloned().collect())),
        )?;
        onto.save_locally(&self.db).await?;
        Ok(urls)
    }

    async fn create_baby(&self, parent: &str, name: &str, birth_ms: Option<Millis>) -> Result<String> {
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

/// Peer-to-peer: Iroh starten, peers onthouden en syncen. Eén node per proces
/// (atomic_lib houdt het endpoint globaal bij).
pub mod p2p {
    use super::*;
    use atomic_lib::sync::peer;

    /// Eén bekend of live verbonden apparaat, voor het Atomic-scherm.
    #[derive(Debug, Clone)]
    pub struct PeerStatus {
        pub node_id: String,
        pub name: String,
        pub live: bool,
        pub last_synced_ms: Option<i64>,
    }

    /// Bekende apparaten plus wie er nu live verbonden is.
    pub fn peers(node: &BabyNode) -> Vec<PeerStatus> {
        let live = peer::live_peer_ids();
        let mut out: Vec<PeerStatus> = peer::get_known_peers(node.db())
            .into_iter()
            .map(|k| PeerStatus {
                live: live.iter().any(|l| *l == k.node_id),
                name: peer::live_peer_name(&k.node_id).unwrap_or(k.name),
                last_synced_ms: k.last_synced,
                node_id: k.node_id,
            })
            .collect();
        for l in live {
            if !out.iter().any(|p| p.node_id == l) {
                out.push(PeerStatus {
                    name: peer::live_peer_name(&l).unwrap_or_default(),
                    node_id: l,
                    live: true,
                    last_synced_ms: None,
                });
            }
        }
        out
    }

    /// Het node-ID van dit apparaat, als Iroh draait.
    pub fn node_id() -> Option<String> {
        peer::get_node_id().map(str::to_string)
    }

    /// Start de Iroh-node van dit apparaat. Daarna verbindt atomic_lib zelf
    /// met bekende peers en pusht het elke lokale wijziging live door.
    /// Geeft het (vaste) node-ID terug.
    pub async fn start(node: &BabyNode, device_name: &str) -> Result<String> {
        if let Some(id) = peer::get_node_id() {
            return Ok(id.to_string());
        }
        peer::set_device_name(node.db(), device_name);
        let (id, router) = peer::start(node.db().clone()).await.map_err(|e| e.to_string())?;
        // De router moet blijven leven; atomic_lib bewaart zelf een kloon.
        std::mem::forget(router);
        for p in &node.config.peers {
            peer::add_known_peer_for_drive(node.db(), p, "", &node.config.drive);
        }
        if let Err(e) = node.remember_family().await {
            log::warn!("verwijzing naar het gezin niet bewaard: {e}");
        }
        announce(node, id.to_string());
        Ok(id.to_string())
    }

    /// Meldt via de pkarr-relay dat dit apparaat de privé drive en de
    /// gezinsdrive heeft. Zo vindt een nieuw apparaat van dezelfde ouder
    /// (na inloggen) dit apparaat. Elk half uur opnieuw.
    fn announce(node: &BabyNode, id: String) {
        let drives: Vec<String> =
            [node.home(), Some(node.config.drive.clone())].into_iter().flatten().filter(|d| !d.is_empty()).collect();
        tokio::spawn(async move {
            loop {
                for d in &drives {
                    if let Err(e) = atomic_lib::discovery::publish_node_id(d, &id).await {
                        log::warn!("aanmelden bij de relay mislukt: {e}");
                    }
                }
                tokio::time::sleep(std::time::Duration::from_secs(30 * 60)).await;
            }
        });
    }

    /// Een nieuw apparaat van een ouder die al in een gezin zit: met alleen
    /// de sleutel (agent-secret) zoekt het de andere apparaten van deze ouder
    /// op, haalt de privé drive op, leest daarin welk gezin het is en synct
    /// dat. Lukt alleen als er een ander apparaat van deze ouder online is.
    pub async fn restore(dir: &Path, agent_secret: &str, device_name: &str) -> Result<BabyNode> {
        let db = open_db(dir).await?;
        db.load_agent_from_secret(agent_secret).await?;
        let home = db.private_drive_subject()?;
        // Eerst zoeken, dan pas Iroh starten: zonder treffer blijft dit
        // apparaat schoon en kan het daarna nog een nieuw gezin maken.
        let found = atomic_lib::discovery::resolve_other_node_ids(&home, node_id().as_deref())
            .await
            .unwrap_or_default();
        if found.is_empty() {
            return Err("Geen ander apparaat van je gevonden. Open Babywatch op een telefoon waar je al in het gezin zit en probeer het opnieuw.".into());
        }
        let mut node = BabyNode { db, config: Config::default(), device_kind: None };
        start(&node, device_name).await?;
        let me = node_id();
        let ids: Vec<String> = found.into_iter().filter(|id| Some(id) != me.as_ref()).collect();
        let mut family = None;
        for id in &ids {
            match peer::sync_drive_with_peer_outcome(id, &home, node.db()).await {
                Ok(_) => {
                    family = BabyNode::family_pointer(node.db(), &home).await;
                    if family.is_some() {
                        break;
                    }
                }
                Err(e) => log::warn!("privé drive niet van {id}: {e}"),
            }
        }
        let drive = family.ok_or("Je andere apparaten zijn niet bereikbaar of weten nog niet welk gezin het is. Werk Babywatch daar bij, open de app en probeer het opnieuw.")?;
        node.config.drive = drive;
        node.db().set_active_drive(&node.config.drive)?;
        let mut synced = false;
        for id in ids.clone() {
            match pair(&mut node, &id).await {
                Ok(n) => {
                    log::info!("gezin van {id}: {n} resources");
                    synced = true
                }
                Err(e) => log::warn!("gezin niet van {id}: {e}"),
            }
        }
        if !synced {
            return Err("Het gezin is gevonden, maar syncen lukte niet. Probeer het zo opnieuw.".into());
        }
        // De drive komt soms in delen binnen: blijf even syncen tot de baby er is.
        let mut tries = 0;
        loop {
            match node.discover_config().await {
                Ok(()) => break,
                Err(e) if tries >= 10 => return Err(e),
                Err(_) => {
                    tries += 1;
                    tokio::time::sleep(std::time::Duration::from_secs(2)).await;
                    sync_now(&node).await;
                }
            }
        }
        announce(&node, me.unwrap_or_default());
        Ok(node)
    }

    /// Voegt een apparaat toe en synct er meteen mee. Geeft het aantal
    /// binnengehaalde resources terug.
    pub async fn pair(node: &mut BabyNode, peer_node_id: &str) -> Result<usize> {
        peer::add_known_peer_for_drive(node.db(), peer_node_id, "", &node.config.drive);
        if !node.config.peers.iter().any(|p| p == peer_node_id) {
            node.config.peers.push(peer_node_id.to_string());
        }
        let out = peer::sync_drive_with_peer_outcome(peer_node_id, &node.config.drive, node.db()).await?;
        Ok(out.count)
    }

    /// Synct nu met alle bekende peers die bereikbaar zijn.
    pub async fn sync_now(node: &BabyNode) -> usize {
        let mut n = 0;
        for p in &node.config.peers {
            if let Ok(c) = peer::sync_drive_with_peer_if_needed(p, &node.config.drive, node.db()).await {
                n += c;
            }
        }
        n
    }

    /// Een uitnodiging voor de andere ouder (schrijfrechten, 7 dagen geldig).
    pub fn invite(node: &BabyNode) -> Result<Invite> {
        let agent = node.db().get_default_agent()?;
        let expires = atomic_lib::utils::now() + 7 * 24 * 3600 * 1000;
        let token = atomic_lib::invite_token::InviteToken::new(node.config.drive.clone(), true, expires, &agent, None)?
            .encode()?;
        let node_id = peer::get_node_id().ok_or("start eerst de p2p-node")?.to_string();
        Ok(Invite { token, node_id, drive: node.config.drive.clone() })
    }

    /// De andere ouder: eigen agent maken, uitnodiging inwisselen bij het
    /// apparaat van de uitnodiger en de drive syncen.
    pub async fn accept_invite(dir: &Path, parent_name: &str, invite: &Invite) -> Result<(BabyNode, String)> {
        accept_invite_as(dir, None, parent_name, invite).await
    }

    /// Als [`accept_invite`], met een bestaande ouder-identiteit.
    pub async fn accept_invite_as(
        dir: &Path,
        agent_secret: Option<&str>,
        parent_name: &str,
        invite: &Invite,
    ) -> Result<(BabyNode, String)> {
        let db = open_db(dir).await?;
        let (_agent, secret) = identity(&db, agent_secret, parent_name).await?;
        let config = Config { drive: invite.drive.clone(), peers: vec![invite.node_id.clone()], ..Default::default() };
        let mut node = BabyNode { db, config, device_kind: None };
        start(&node, parent_name).await?;
        let endpoint = peer::endpoint().ok_or("Iroh draait niet")?;
        atomic_lib::sync::invite::redeem_at(&endpoint, node.db(), &invite.node_id, &invite.token)
            .await
            .map_err(|e| format!("uitnodiging: {e:?}"))?;
        node.db().set_active_drive(&node.config.drive)?;
        pair(&mut node, &invite.node_id.clone()).await?;
        node.discover_config().await?;
        Ok((node, secret))
    }
}
