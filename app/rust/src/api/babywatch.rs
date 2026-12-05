//! De API die de Flutter-app ziet. Dunne laag over `babywatch_core`:
//! alle logica (slimme knoppen, behoefte-score, Atomic-sync) zit in de kern.

use babywatch_core::backend::{p2p, BabyNode, Config, Invite};
use std::path::Path;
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

/// Houdt de events van één baby bij. De data staat in een lokale Atomic-store
/// op dit apparaat en synct peer-to-peer met de andere apparaten van het gezin.
#[frb(opaque)]
pub struct BabyClient {
    backend: Option<BabyNode>,
    events: Vec<BabyEvent>,
    birth_ms: Option<i64>,
    /// Alleen direct na aanmaken of uitnodiging aannemen: de nieuwe agent-secret,
    /// zodat de app hem in de veilige opslag kan zetten.
    new_secret: Option<String>,
    /// Weggeswipete events, zodat "Ongedaan maken" ook in demo-modus werkt.
    removed: Vec<BabyEvent>,
}

fn err(e: impl ToString) -> String {
    e.to_string()
}

impl BabyClient {
    async fn online(backend: BabyNode, birth_ms: Option<i64>, new_secret: Option<String>) -> Result<BabyClient, String> {
        p2p::start(&backend, "Telefoon").await.map_err(err)?;
        let mut client = BabyClient { backend: Some(backend), events: vec![], birth_ms, new_secret, removed: vec![] };
        client.refresh().await?;
        Ok(client)
    }

    /// Eerste apparaat van het gezin: maakt agent, drive, ontologie en baby
    /// aan in `data_dir`. Haal daarna de secret op met [`Self::take_new_secret`].
    pub async fn create_family(
        data_dir: String,
        parent_name: String,
        baby_name: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let (node, secret) = BabyNode::create_family(Path::new(&data_dir), &parent_name, &baby_name, birth_ms)
            .await
            .map_err(err)?;
        Self::online(node, birth_ms, Some(secret)).await
    }

    /// De andere ouder: neemt een uitnodigingslink aan.
    pub async fn accept_invite(
        data_dir: String,
        parent_name: String,
        invite_link: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let invite = Invite::parse(&invite_link).map_err(err)?;
        let (node, secret) = p2p::accept_invite(Path::new(&data_dir), &parent_name, &invite)
            .await
            .map_err(err)?;
        Self::online(node, birth_ms, Some(secret)).await
    }

    /// Een apparaat dat al is ingericht.
    pub async fn open(
        data_dir: String,
        config_json: String,
        agent_secret: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let config: Config = serde_json::from_str(&config_json).map_err(err)?;
        let node = BabyNode::open(Path::new(&data_dir), &agent_secret, config).await.map_err(err)?;
        Self::online(node, birth_ms, None).await
    }

    /// De agent-secret van een net aangemaakte ouder, één keer.
    #[frb(sync)]
    pub fn take_new_secret(&mut self) -> Option<String> {
        self.new_secret.take()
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

    /// Koppelt een ander apparaat (op node-ID) en synct meteen.
    pub async fn pair(&mut self, node_id: String) -> Result<u32, String> {
        let b = self.backend.as_mut().ok_or("demo-modus heeft geen gezin")?;
        let n = p2p::pair(b, &node_id).await.map_err(err)?;
        self.refresh().await?;
        Ok(n as u32)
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
        BabyClient {
            backend: None,
            new_secret: None,
            removed: vec![],
            birth_ms: Some(now_ms - 6 * 7 * 24 * 60 * MIN),
            events: vec![
                mk(EventKind::Feed, "f1", now_ms - 130 * MIN, Some(now_ms - 130 * MIN)),
                mk(EventKind::Sleep, "s1", now_ms - 200 * MIN, Some(now_ms - 150 * MIN)),
                mk(EventKind::Diaper, "d1", now_ms - 65 * MIN, Some(now_ms - 65 * MIN)),
                mk(EventKind::Sleep, "s2", now_ms - 45 * MIN, None),
            ],
        }
    }

    /// Een wachter op wijzigingen in de lokale store: eigen tikken, maar ook
    /// commits die live van de andere telefoon of het horloge binnenkomen.
    #[frb(sync)]
    pub fn watch_changes(&self) -> Option<ChangeWatcher> {
        let b = self.backend.as_ref()?;
        Some(ChangeWatcher { rx: tokio::sync::Mutex::new(b.db().subscribe_events()) })
    }

    /// Naam en geboortedatum van de baby uit de gedeelde drive (leeg in demo).
    pub async fn baby_info(&mut self) -> Option<BabyInfo> {
        let b = self.backend.as_ref()?;
        let (name, birth_ms) = b.baby_info().await.ok()?;
        if self.birth_ms.is_none() {
            self.birth_ms = birth_ms;
        }
        Some(BabyInfo { name, birth_ms })
    }

    /// Past naam en/of geboortedatum aan; synct naar de andere ouder.
    pub async fn set_baby(&mut self, name: Option<String>, birth_ms: Option<i64>) -> Result<(), String> {
        if birth_ms.is_some() {
            self.birth_ms = birth_ms;
        }
        let Some(b) = &self.backend else { return Ok(()) };
        b.set_baby(name.as_deref(), birth_ms).await.map_err(err)
    }

    pub async fn refresh(&mut self) -> Result<(), String> {
        if let Some(b) = &self.backend {
            self.events = b.recent_events(300).await.map_err(|e| e.to_string())?;
        }
        Ok(())
    }

    #[frb(sync)]
    pub fn dashboard(&self, now_ms: i64) -> Dashboard {
        let status = derive_status(&self.events);
        let i = insights(&self.events, self.birth_ms, now_ms);
        let mut events = self.events.clone();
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
    /// en het eind schuift mee.
    pub async fn set_times(&mut self, id: String, start_ms: i64, end_ms: Option<i64>) -> Result<(), String> {
        let Some(e) = self.events.iter_mut().find(|e| e.id == id) else { return Ok(()) };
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
        let send_end = if instant || end_ms.is_some() { end } else { None };
        if let Some(b) = &self.backend {
            if let Err(err) = b.set_times(&id, start_ms, send_end).await {
                if let Some(e) = self.events.iter_mut().find(|e| e.id == id) {
                    *e = before;
                }
                return Err(err.to_string());
            }
        }
        self.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        Ok(())
    }

    /// Verwijdert een event (één swipe). Gaat naar de prullenbak van de drive,
    /// zodat [`Self::restore`] het terug kan zetten.
    pub async fn delete(&mut self, id: String) -> Result<(), String> {
        let Some(pos) = self.events.iter().position(|e| e.id == id) else { return Ok(()) };
        let event = self.events.remove(pos);
        if let Some(b) = &self.backend {
            if let Err(e) = b.delete_event(&id).await {
                self.events.insert(pos, event);
                return Err(e.to_string());
            }
        }
        self.removed.push(event);
        Ok(())
    }

    /// Ongedaan maken van [`Self::delete`].
    pub async fn restore(&mut self, id: String) -> Result<(), String> {
        let Some(pos) = self.removed.iter().position(|e| e.id == id) else { return Ok(()) };
        let event = self.removed.remove(pos);
        if let Some(b) = &self.backend {
            b.restore_event(&id).await.map_err(err)?;
        }
        self.events.push(event);
        self.events.sort_by_key(|e| std::cmp::Reverse(e.start_ms));
        Ok(())
    }

    /// Eén tik op een slimme knop. Schrijft naar de lokale store; de live-sync
    /// brengt het naar de andere apparaten. Mislukt het, dan blijft alles zoals het was.
    pub async fn press(&mut self, button: Button, now_ms: i64) -> Result<(), String> {
        let action = press(button.into(), &derive_status(&self.events), now_ms);
        let before = self.events.clone();
        let mut local = action.clone();
        if let ButtonAction::Create { event } = &mut local {
            event.id = format!("local-{now_ms}");
        }
        apply(&mut self.events, &local);

        let Some(backend) = &self.backend else { return Ok(()) };
        match backend.perform(&action).await {
            Ok(Some(subject)) => {
                if let Some(e) = self.events.iter_mut().find(|e| e.id == format!("local-{now_ms}")) {
                    e.id = subject;
                }
                Ok(())
            }
            Ok(None) => Ok(()),
            Err(err) => {
                self.events = before;
                Err(err.to_string())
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
