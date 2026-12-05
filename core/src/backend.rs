//! Lokale Atomic-node per apparaat. Alles wordt eerst lokaal opgeslagen (een
//! redb-bestand) en daarna peer-to-peer gesynct via Iroh: telefoons en horloges
//! van het gezin praten rechtstreeks met elkaar. Een server is niet nodig; een
//! altijd-aan node zoals atomic.place kan gewoon als extra peer meedoen.
//!
//! Alle babydata staat in één eigen drive. Wie die drive kan lezen en schrijven
//! regelt Atomic zelf: de eigen apparaten van een ouder delen diens agent, de
//! andere ouder komt erbij met een uitnodiging (invite-token).

use crate::mapping::{event_from_json_ad, event_to_props, PropValue, IS_A, PARENT};
use crate::model::{BabyEvent, ButtonAction, Millis};
use crate::ontology::{OntologyUrls, CLASSES, ONTOLOGY_SHORTNAME, PROPERTIES};
use atomic_lib::agents::ForAgent;
use atomic_lib::commit::{Commit, CommitBuilder, CommitOpts};
use atomic_lib::storelike::Query;
use atomic_lib::values::SubResource;
use atomic_lib::{Db, Storelike, Value};
use serde::{Deserialize, Serialize};
use std::path::Path;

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
    pub fn parse(input: &str) -> Result<Invite> {
        use base64::Engine;
        let s = input.trim();
        if s.starts_with('{') {
            return serde_json::from_str(s).map_err(|e| BackendError::Other(e.to_string()));
        }
        let ticket = s.rsplit(['/', '#', '=']).next().unwrap_or(s);
        let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD
            .decode(ticket.trim_end_matches('='))
            .map_err(|_| BackendError::Other("Dit is geen geldige uitnodiging.".into()))?;
        serde_json::from_slice(&bytes).map_err(|_| BackendError::Other("Dit is geen geldige uitnodiging.".into()))
    }
}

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

/// Eén apparaat: lokale store plus de babyconfiguratie.
#[derive(Clone)]
pub struct BabyNode {
    db: Db,
    pub config: Config,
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
        let db = open_db(dir).await?;
        let (agent, _private) = db.setup(parent_name).await?;
        let secret = agent.build_secret()?;
        let drive = db.create_drive(&format!("Babywatch {baby_name}")).await?;
        // Alleen deze ouder mag lezen, niet iedereen (de standaard).
        let mut d = db.get_resource(&drive.as_str().into()).await?;
        d.set_unsafe(
            URL_READ.into(),
            Value::ResourceArray(vec![SubResource::Subject(agent.subject.clone())]),
        )?;
        d.save_locally(&db).await?;

        let mut node = BabyNode {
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
        Ok(BabyNode { db, config })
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
        BabyNode { db, config }
    }

    /// Opent een apparaat dat al eens gekoppeld is.
    pub async fn open(dir: &Path, agent_secret: &str, config: Config) -> Result<Self> {
        Self::join(dir, agent_secret, config).await
    }

    pub fn db(&self) -> &Db {
        &self.db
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

    /// Slaat een nieuw event op en geeft het subject terug.
    pub async fn create_event(&self, event: &BabyEvent) -> Result<String> {
        let mut e = event.clone();
        if e.author.is_none() {
            e.author = Some(self.agent_subject()?);
        }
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
        let mut r = self.db.get_resource(&id.to_string().into()).await?;
        r.set_unsafe(end, Value::Timestamp(end_ms))?;
        r.save_locally(&self.db).await?;
        Ok(())
    }

    /// Past begin- en eindtijd van een event aan. `end_ms: None` laat de eindtijd
    /// zoals hij is.
    pub async fn set_times(&self, id: &str, start_ms: Millis, end_ms: Option<Millis>) -> Result<()> {
        let prop = |n: &str| {
            self.config
                .ontology
                .prop(n)
                .map(str::to_string)
                .ok_or_else(|| crate::mapping::MappingError::Missing(n.into()))
        };
        let mut r = self.db.get_resource(&id.to_string().into()).await?;
        r.set_unsafe(prop("start")?, Value::Timestamp(start_ms))?;
        if let Some(end) = end_ms {
            r.set_unsafe(prop("end")?, Value::Timestamp(end))?;
        }
        r.save_locally(&self.db).await?;
        Ok(())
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

    /// Verwijdert een event: naar de prullenbak van de drive, zodat het met
    /// [`Self::restore_event`] terug kan. Synct als gewone commit.
    pub async fn delete_event(&self, id: &str) -> Result<()> {
        atomic_lib::trash::trash(&self.db, id, &self.config.drive).await?;
        Ok(())
    }

    /// Haalt een verwijderd event terug uit de prullenbak.
    pub async fn restore_event(&self, id: &str) -> Result<()> {
        atomic_lib::trash::restore(&self.db, id, &self.config.drive).await?;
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
        let start = self
            .config
            .ontology
            .prop("start")
            .ok_or_else(|| crate::mapping::MappingError::Missing("start".into()))?;
        let mut q = Query::new_prop_val(PARENT, &self.config.baby);
        q.value = Some(Value::AtomicUrl(self.config.baby.clone().into()));
        q.sort_by = Some(start.to_string());
        q.sort_desc = true;
        q.limit = Some(limit);
        q.include_nested = true;
        q.include_external = true;
        q.for_agent = ForAgent::Sudo;
        q.drive = Some(self.config.drive.as_str().into());
        let result = self.db.query(&q).await?;
        let mut events: Vec<BabyEvent> = result
            .resources
            .iter()
            .filter_map(|r| {
                let json = r.to_json_ad(None).ok()?;
                let mut obj: serde_json::Map<String, serde_json::Value> = serde_json::from_str(&json).ok()?;
                obj.insert("@id".into(), r.get_subject().to_string().into());
                event_from_json_ad(&obj, &self.config.ontology)
            })
            .collect();
        events.sort_by(|a, b| b.start_ms.cmp(&a.start_ms));
        Ok(events)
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
        Ok(id.to_string())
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
        let db = open_db(dir).await?;
        let (agent, _) = db.setup(parent_name).await?;
        let secret = agent.build_secret()?;
        let config = Config { drive: invite.drive.clone(), peers: vec![invite.node_id.clone()], ..Default::default() };
        let mut node = BabyNode { db, config };
        start(&node, parent_name).await?;
        let endpoint = peer::endpoint().ok_or("Iroh draait niet")?;
        atomic_lib::sync::invite::redeem_at(endpoint, node.db(), &invite.node_id, &invite.token)
            .await
            .map_err(|e| format!("uitnodiging: {e:?}"))?;
        node.db().set_active_drive(&node.config.drive)?;
        pair(&mut node, &invite.node_id.clone()).await?;
        node.discover_config().await?;
        Ok((node, secret))
    }
}
