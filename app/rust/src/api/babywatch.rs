//! De API die de Flutter-app ziet. Dunne laag over `babywatch_core`:
//! alle logica (slimme knoppen, behoefte-score, Atomic-sync) zit in de kern.

use babywatch_core::backend::{p2p, BabyNode, Config, Invite};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use babywatch_core::needs::{Basis, Need, NeedLevel};
use babywatch_core::{
    apply, button_faces, derive_status, insights, press, BabyEvent, ButtonAction, EventKind,
    SmartButton,
};
use flutter_rust_bridge::frb;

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

/// Zie [`BabyClient::atomic_info`].
pub struct AtomicInfo {
    pub agent: String,
    pub drive: String,
    pub baby: String,
    pub node_id: Option<String>,
    pub peers: Vec<PeerDto>,
}

pub struct PeerDto {
    pub node_id: String,
    pub name: String,
    pub live: bool,
    pub last_synced_ms: Option<i64>,
}

/// Wacht op de volgende wijziging in de store, los van [`BabyClient`] zodat
/// wachten nooit een tik blokkeert.
#[frb(opaque)]
pub struct ChangeWatcher {
    rx: tokio::sync::Mutex<tokio::sync::broadcast::Receiver<atomic_lib::db::DbEvent>>,
}

impl ChangeWatcher {
    /// `true` zodra er iets veranderde, `false` na `timeout_ms` zonder wijziging.
    pub async fn next(&self, timeout_ms: u32) -> bool {
        use tokio::sync::broadcast::error::RecvError;
        let mut rx = self.rx.lock().await;
        let wait = async {
            loop {
                match rx.recv().await {
                    Ok(_) | Err(RecvError::Lagged(_)) => return true,
                    Err(RecvError::Closed) => return false,
                }
            }
        };
        tokio::time::timeout(std::time::Duration::from_millis(timeout_ms as u64), wait)
            .await
            .unwrap_or(false)
    }
}

/// Naam en geboortedatum van de baby, gedeeld via de drive.
pub struct BabyInfo {
    pub name: String,
    pub birth_ms: Option<i64>,
}

/// Wat de app op het scherm zet. Staat los van de opslag en wordt nooit
/// vastgehouden over netwerk- of schijfwerk heen: het scherm wacht nooit.
struct Local {
    events: Vec<BabyEvent>,
    birth_ms: Option<i64>,
    /// Alleen direct na aanmaken of uitnodiging aannemen: de nieuwe agent-secret,
    /// zodat de app hem in de veilige opslag kan zetten.
    new_secret: Option<String>,
    /// Weggeswipete events, zodat "Ongedaan maken" ook in demo-modus werkt.
    removed: Vec<BabyEvent>,
}

/// Houdt de events van één baby bij. De data staat in een lokale Atomic-store
/// op dit apparaat en synct peer-to-peer met de andere apparaten van het gezin.
///
/// Alle methodes nemen `&self`: de brug houdt dan nooit een schrijfslot vast,
/// dus een synchrone aanroep vanuit het scherm (zoals [`Self::dashboard`])
/// kan nooit blijven hangen op een trage sync of opslag.
#[frb(opaque)]
pub struct BabyClient {
    backend: Option<Arc<BabyNode>>,
    local: Mutex<Local>,
}

fn err(e: impl ToString) -> String {
    e.to_string()
}

/// Opslagwerk mag nooit eindeloos duren; liever een foutmelding.
async fn limit<T>(secs: u64, f: impl std::future::Future<Output = T>) -> Result<T, String> {
    tokio::time::timeout(Duration::from_secs(secs), f)
        .await
        .map_err(|_| "duurde te lang".to_string())
}

impl BabyClient {
    fn new(backend: Option<BabyNode>, events: Vec<BabyEvent>, birth_ms: Option<i64>, new_secret: Option<String>) -> Self {
        BabyClient {
            backend: backend.map(Arc::new),
            local: Mutex::new(Local { events, birth_ms, new_secret, removed: vec![] }),
        }
    }

    fn local(&self) -> std::sync::MutexGuard<'_, Local> {
        self.local.lock().unwrap_or_else(|e| e.into_inner())
    }

    async fn online(backend: BabyNode, birth_ms: Option<i64>, new_secret: Option<String>) -> Result<BabyClient, String> {
        let client = BabyClient::new(Some(backend), vec![], birth_ms, new_secret);
        // Iroh start op de achtergrond: zonder netwerk opent de app gewoon
        // met wat er lokaal staat.
        let node = client.backend.clone().unwrap();
        tokio::spawn(async move {
            if let Err(e) = p2p::start(&node, "Telefoon").await {
                log::warn!("p2p start mislukt: {e}");
            }
        });
        client.refresh().await?;
        Ok(client)
    }

    /// Eerste apparaat van het gezin: maakt agent, drive, ontologie en baby
    /// aan in `data_dir`. Haal daarna de secret op met [`Self::take_new_secret`].
    pub async fn create_family(
        data_dir: String,
        agent_secret: Option<String>,
        parent_name: String,
        baby_name: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let (node, secret) =
            BabyNode::create_family_as(Path::new(&data_dir), agent_secret.as_deref(), &parent_name, &baby_name, birth_ms)
                .await
                .map_err(err)?;
        Self::online(node, birth_ms, Some(secret)).await
    }

    /// De andere ouder: neemt een uitnodigingslink aan.
    pub async fn accept_invite(
        data_dir: String,
        agent_secret: Option<String>,
        parent_name: String,
        invite_link: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let invite = Invite::parse(&invite_link).map_err(err)?;
        let (node, secret) = p2p::accept_invite_as(Path::new(&data_dir), agent_secret.as_deref(), &parent_name, &invite)
            .await
            .map_err(err)?;
        Self::online(node, birth_ms, Some(secret)).await
    }

    /// Een nieuw apparaat van een ouder die al in een gezin zit: zoekt met
    /// alleen de sleutel de andere apparaten van deze ouder op en haalt het
    /// gezin daar vandaan. Er moet één ervan online zijn.
    pub async fn restore_family(data_dir: String, agent_secret: String, birth_ms: Option<i64>) -> Result<BabyClient, String> {
        let node = limit(120, p2p::restore(Path::new(&data_dir), &agent_secret, "Telefoon"))
            .await?
            .map_err(err)?;
        Self::online(node, birth_ms, Some(agent_secret)).await
    }

    /// Een apparaat dat al is ingericht. Opent alleen de lokale store; de
    /// sync start daarna op de achtergrond.
    pub async fn open(
        data_dir: String,
        config_json: String,
        agent_secret: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let config: Config = serde_json::from_str(&config_json).map_err(err)?;
        let node = limit(15, BabyNode::open(Path::new(&data_dir), &agent_secret, config))
            .await?
            .map_err(err)?;
        Self::online(node, birth_ms, None).await
    }

    /// De agent-secret van een net aangemaakte ouder, één keer.
    #[frb(sync)]
    pub fn take_new_secret(&self) -> Option<String> {
        self.local().new_secret.take()
    }

    /// De te bewaren config (drive, baby, ontologie, peers). Geen geheimen.
    #[frb(sync)]
    pub fn config_json(&self) -> Option<String> {
        self.backend.as_ref().and_then(|b| serde_json::to_string(&b.config).ok())
    }

    /// Wat er onder de motorkap zit: agent, drive, node en verbonden
    /// apparaten. Voor het Atomic-scherm in de instellingen. Leeg in demo.
    #[frb(sync)]
    pub fn atomic_info(&self) -> Option<AtomicInfo> {
        let b = self.backend.as_ref()?;
        Some(AtomicInfo {
            agent: b.agent_subject().unwrap_or_default(),
            drive: b.config.drive.clone(),
            baby: b.config.baby.clone(),
            node_id: atomic_lib_node_id(),
            peers: p2p::peers(b)
                .into_iter()
                .map(|p| PeerDto { node_id: p.node_id, name: p.name, live: p.live, last_synced_ms: p.last_synced_ms })
                .collect(),
        })
    }

    /// Naam van de ouder op dit apparaat (de agent), voor de gedeelde
    /// Atomic-instellingen.
    #[frb(sync)]
    pub fn agent_name(&self) -> Option<String> {
        self.backend.as_ref()?.agent_name()
    }

    /// Hoe dit apparaat zich aan de andere apparaten voorstelt.
    #[frb(sync)]
    pub fn device_name(&self) -> String {
        match &self.backend {
            Some(b) => atomic_lib::sync::peer::effective_device_name(b.db()),
            None => String::new(),
        }
    }

    #[frb(sync)]
    pub fn set_device_name(&self, name: String) {
        if let Some(b) = &self.backend {
            atomic_lib::sync::peer::set_device_name(b.db(), &name);
        }
    }

    /// Een gekoppeld apparaat vergeten.
    #[frb(sync)]
    pub fn remove_peer(&self, node_id: String) {
        if let Some(b) = &self.backend {
            atomic_lib::sync::peer::remove_known_peer(b.db(), &node_id);
        }
    }

    /// Node-ID's van de apparaten die nu live verbonden zijn.
    #[frb(sync)]
    pub fn live_peer_ids(&self) -> Vec<String> {
        atomic_lib::sync::peer::live_peer_ids()
    }

    /// Het Iroh node-ID van deze telefoon, voor het horloge.
    #[frb(sync)]
    pub fn node_id(&self) -> Option<String> {
        atomic_lib_node_id()
    }

    /// Uitnodigingslink voor de andere ouder (ongeveer 1 kB; past in een QR-code).
    #[frb(sync)]
    pub fn invite_link(&self) -> Result<String, String> {
        let b = self.backend.as_ref().ok_or("maak eerst een gezin aan")?;
        Ok(p2p::invite(b).map_err(err)?.to_link())
    }

    /// Zonder gezin: alles blijft in het geheugen. Voor de eerste start en tests.
    #[frb(sync)]
    pub fn demo(now_ms: i64) -> BabyClient {
        const MIN: i64 = 60_000;
        let mk = |k: EventKind, id: &str, s: i64, e: Option<i64>| BabyEvent {
            id: id.into(),
            end_ms: e,
            ..BabyEvent::new(k, s)
        };
        BabyClient::new(
            None,
            vec![
                mk(EventKind::Feed, "f1", now_ms - 130 * MIN, Some(now_ms - 130 * MIN)),
                mk(EventKind::Sleep, "s1", now_ms - 200 * MIN, Some(now_ms - 150 * MIN)),
                mk(EventKind::Diaper, "d1", now_ms - 65 * MIN, Some(now_ms - 65 * MIN)),
                mk(EventKind::Sleep, "s2", now_ms - 45 * MIN, None),
            ],
            Some(now_ms - 6 * 7 * 24 * 60 * MIN),
            None,
        )
    }

    /// Een wachter op wijzigingen in de lokale store: eigen tikken, maar ook
    /// commits die live van de andere telefoon of het horloge binnenkomen.
    #[frb(sync)]
    pub fn watch_changes(&self) -> Option<ChangeWatcher> {
        let b = self.backend.as_ref()?;
        Some(ChangeWatcher { rx: tokio::sync::Mutex::new(b.db().subscribe_events()) })
    }

    /// Naam en geboortedatum van de baby uit de gedeelde drive (leeg in demo).
    pub async fn baby_info(&self) -> Option<BabyInfo> {
        let b = self.backend.clone()?;
        let (name, birth_ms) = limit(3, b.baby_info()).await.ok()?.ok()?;
        Some(BabyInfo { name, birth_ms })
    }

    /// Geboortedatum voor de richtwaarden (uit de drive of de instellingen).
    #[frb(sync)]
    pub fn set_birth_ms(&self, birth_ms: Option<i64>) {
        self.local().birth_ms = birth_ms;
    }

    /// Past naam en/of geboortedatum aan; synct naar de andere ouder.
    pub async fn set_baby(&self, name: Option<String>, birth_ms: Option<i64>) -> Result<(), String> {
        if birth_ms.is_some() {
            self.local().birth_ms = birth_ms;
        }
        let Some(b) = self.backend.clone() else { return Ok(()) };
        limit(5, b.set_baby(name.as_deref(), birth_ms)).await?.map_err(err)
    }

    /// Leest de events opnieuw uit de lokale store.
    pub async fn refresh(&self) -> Result<(), String> {
        let Some(b) = self.backend.clone() else { return Ok(()) };
        let events = limit(10, b.recent_events(300)).await?.map_err(err)?;
        self.local().events = events;
        Ok(())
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
                .map(|f| FaceDto {
                    button: button(f.button),
                    icon: f.icon,
                    elapsed: f.elapsed,
                    description: f.description,
                })
                .collect(),
            feed: need(&i.feed),
            sleep: need(&i.sleep),
            slept_last_6h_minutes: i.slept_last_6h_ms / 60_000,
            slept_last_24h_minutes: i.slept_last_24h_ms / 60_000,
            diaper_ago_minutes: i.diaper_ago_ms.map(|m| m / 60_000),
            events: events
                .into_iter()
                .take(50)
                .map(|e| EventDto {
                    id: e.id,
                    kind: kind(e.kind),
                    start_ms: e.start_ms,
                    end_ms: e.end_ms,
                    author: e.author,
                })
                .collect(),
            source: if self.backend.is_some() { "atomic" } else { "demo" }.into(),
        }
    }

    /// Past de tijden van een event aan (tik op een regel in de tijdlijn).
    /// Voor voeding en luier is begin gelijk aan eind; geef dan `end_ms: None`
    /// en het eind schuift mee. Het scherm ziet de nieuwe tijden meteen; lukt
    /// opslaan niet, dan gaan ze terug.
    pub async fn set_times(&self, id: String, start_ms: i64, end_ms: Option<i64>) -> Result<(), String> {
        let (before, send_end) = {
            let mut l = self.local();
            let Some(e) = l.events.iter_mut().find(|e| e.id == id) else { return Ok(()) };
            let before = e.clone();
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
            (before, if instant || end_ms.is_some() { end } else { None })
        };
        let Some(b) = self.backend.clone() else { return Ok(()) };
        let res = limit(10, b.set_times(&id, start_ms, send_end)).await.and_then(|r| r.map_err(err));
        if res.is_err() {
            let mut l = self.local();
            if let Some(e) = l.events.iter_mut().find(|e| e.id == id) {
                *e = before;
            }
        }
        res
    }

    /// Verwijdert een event (één swipe). Gaat naar de prullenbak van de drive,
    /// zodat [`Self::restore`] het terug kan zetten.
    pub async fn delete(&self, id: String) -> Result<(), String> {
        let event = {
            let mut l = self.local();
            let Some(pos) = l.events.iter().position(|e| e.id == id) else { return Ok(()) };
            l.events.remove(pos)
        };
        if let Some(b) = self.backend.clone() {
            let res = limit(10, b.delete_event(&id)).await.and_then(|r| r.map_err(err));
            if let Err(e) = res {
                let mut l = self.local();
                l.events.push(event);
                l.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
                return Err(e);
            }
        }
        self.local().removed.push(event);
        Ok(())
    }

    /// Ongedaan maken van [`Self::delete`].
    pub async fn restore(&self, id: String) -> Result<(), String> {
        let event = {
            let mut l = self.local();
            let Some(pos) = l.removed.iter().position(|e| e.id == id) else { return Ok(()) };
            l.removed.remove(pos)
        };
        if let Some(b) = self.backend.clone() {
            let res = limit(10, b.restore_event(&id)).await.and_then(|r| r.map_err(err));
            if let Err(e) = res {
                self.local().removed.push(event);
                return Err(e);
            }
        }
        let mut l = self.local();
        l.events.push(event);
        l.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        Ok(())
    }

    /// Eén tik op een slimme knop. Het scherm ziet hem meteen; daarna schrijft
    /// hij naar de lokale store en brengt de live-sync hem naar de andere
    /// apparaten. Mislukt het, dan gaat alles terug zoals het was.
    pub async fn press(&self, button: Button, now_ms: i64) -> Result<(), String> {
        let local_id = format!("local-{now_ms}");
        let (action, before) = {
            let mut l = self.local();
            let action = press(button.into(), &derive_status(&l.events), now_ms);
            let before = l.events.clone();
            let mut local = action.clone();
            if let ButtonAction::Create { event } = &mut local {
                event.id = local_id.clone();
            }
            apply(&mut l.events, &local);
            (action, before)
        };
        let Some(backend) = self.backend.clone() else { return Ok(()) };
        match limit(10, backend.perform(&action)).await.and_then(|r| r.map_err(err)) {
            Ok(Some(subject)) => {
                let mut l = self.local();
                if let Some(e) = l.events.iter_mut().find(|e| e.id == local_id) {
                    e.id = subject;
                }
                Ok(())
            }
            Ok(None) => Ok(()),
            Err(e) => {
                self.local().events = before;
                Err(e)
            }
        }
    }
}

fn atomic_lib_node_id() -> Option<String> {
    babywatch_core::backend::p2p::node_id()
}

/// Is dit een uitnodigingslink? (Voor de deep link, zonder iets te starten.)
#[frb(sync)]
pub fn is_invite_link(link: String) -> bool {
    Invite::parse(&link).is_ok()
}

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
    // Iroh en quinn loggen anders duizenden regels per seconde naar logcat.
    log::set_max_level(log::LevelFilter::Info);
}
