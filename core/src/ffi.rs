//! Kotlin-API voor het horloge, via UniFFI. Zelfde gedrag als de Flutter-brug:
//! de watchface roept `dashboard` aan voor de complicaties en `press` bij een tik.

use crate::backend::{p2p, BabyNode, Config};
use crate::needs::NeedLevel;
use crate::{apply, button_faces, derive_status, insights, press, BabyEvent, ButtonAction, SmartButton};
use std::sync::Arc;
use tokio::sync::Mutex;


#[derive(Debug, Clone, Copy, uniffi::Enum)]
pub enum WatchButton {
    Feed,
    Sleep,
    Diaper,
}

#[derive(Debug, Clone, Copy, uniffi::Enum)]
pub enum WatchLevel {
    Calm,
    Soon,
    Now,
    Asleep,
    Unknown,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct WatchFace {
    pub button: WatchButton,
    /// "bottle", "moon", "sun" of "diaper".
    pub icon: String,
    pub elapsed: String,
    pub description: String,
    /// Moment waarop de teller begint, zodat de complicatie zelf kan doortellen
    /// zonder dat de app wakker hoeft te worden.
    pub since_ms: Option<i64>,
    /// 0 tot 2, voor de ring rond de knop.
    pub need_score: f64,
    pub need_level: WatchLevel,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct WatchDashboard {
    pub faces: Vec<WatchFace>,
    pub slept_last_6h_minutes: i64,
    pub slept_last_24h_minutes: i64,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct WatchSync {
    pub live_peers: u32,
    pub node_id: String,
}

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum WatchError {
    #[error("{msg}")]
    Failed { msg: String },
}

fn fail(e: impl ToString) -> WatchError {
    WatchError::Failed { msg: e.to_string() }
}

fn level(l: NeedLevel) -> WatchLevel {
    match l {
        NeedLevel::Calm => WatchLevel::Calm,
        NeedLevel::Soon => WatchLevel::Soon,
        NeedLevel::Now => WatchLevel::Now,
        NeedLevel::Asleep => WatchLevel::Asleep,
        NeedLevel::Unknown => WatchLevel::Unknown,
    }
}

/// De kern van dit proces, zodra die draait.
static CORE: Mutex<Option<Arc<WatchCore>>> = Mutex::const_new(None);

/// Na zo lang is een schone luier echt aan de beurt (ring vol).
pub const DIAPER_FULL_MS: i64 = 5 * 60 * 60 * 1000;

struct Inner {
    backend: BabyNode,
    events: Vec<BabyEvent>,
}

#[derive(uniffi::Object)]
pub struct WatchCore {
    inner: Mutex<Inner>,
    birth_ms: Option<i64>,
}

#[uniffi::export(async_runtime = "tokio")]
impl WatchCore {
    /// Opent de lokale store van het horloge in `data_dir` en start Iroh. De
    /// config (met het node-ID van de telefoon in `peers`) en de agent-secret
    /// komen via de Wear Data Layer van de telefoon.
    #[uniffi::constructor]
    pub async fn connect(
        data_dir: String,
        config_json: String,
        agent_secret: String,
        birth_ms: Option<i64>,
    ) -> Result<Arc<Self>, WatchError> {
        // Eén kern per proces: de store en de Iroh-node blijven open zodra ze
        // gestart zijn. Een tweede `connect` (na een herstart van de service,
        // of een afgebroken eerste poging) krijgt dezelfde kern terug, anders
        // botst hij op "store is already open". De start loopt als eigen taak,
        // zodat een geannuleerde aanroeper hem niet halverwege afbreekt.
        let task = tokio::spawn(async move {
            let mut slot = CORE.lock().await;
            let config: Config = serde_json::from_str(&config_json).map_err(fail)?;
            if let Some(core) = slot.as_ref() {
                let mut inner = core.inner.lock().await;
                for p in &config.peers {
                    if !inner.backend.config.peers.contains(p) {
                        atomic_lib::sync::peer::add_known_peer_for_drive(
                            inner.backend.db(),
                            p,
                            "",
                            &inner.backend.config.drive,
                        );
                        inner.backend.config.peers.push(p.clone());
                    }
                }
                p2p::sync_now(&inner.backend).await;
                inner.events = inner.backend.recent_events(300).await.map_err(fail)?;
                return Ok(core.clone());
            }
            let backend = BabyNode::open(std::path::Path::new(&data_dir), &agent_secret, config)
                .await
                .map_err(fail)?;
            p2p::start(&backend, "Horloge").await.map_err(fail)?;
            let core = Arc::new(WatchCore {
                inner: Mutex::new(Inner { backend, events: Vec::new() }),
                birth_ms,
            });
            *slot = Some(core.clone());
            let mut inner = core.inner.lock().await;
            p2p::sync_now(&inner.backend).await;
            inner.events = inner.backend.recent_events(300).await.map_err(fail)?;
            drop(inner);
            Ok(core)
        });
        task.await.map_err(fail)?
    }

    /// Leest de lokale store opnieuw; wat andere apparaten loggen komt daar
    /// via de live-sync vanzelf in. Synct eerst met peers die nog niet live zijn.
    pub async fn refresh(&self) -> Result<(), WatchError> {
        let mut inner = self.inner.lock().await;
        p2p::sync_now(&inner.backend).await;
        inner.events = inner.backend.recent_events(300).await.map_err(fail)?;
        Ok(())
    }

    /// Hoeveel apparaten nu live verbonden zijn, en het eigen node-ID. Voor een
    /// statusregel op het horloge en in de logs.
    pub fn sync_status(&self) -> WatchSync {
        WatchSync {
            live_peers: atomic_lib::sync::peer::live_peer_count() as u32,
            node_id: p2p::node_id().unwrap_or_default(),
        }
    }

    /// Hoeveel events er lokaal staan (diagnose).
    pub async fn event_count(&self) -> u32 {
        self.inner.lock().await.events.len() as u32
    }

    pub async fn dashboard(&self, now_ms: i64) -> WatchDashboard {
        let inner = self.inner.lock().await;
        dashboard_for(&inner.events, self.birth_ms, now_ms)
    }

    pub async fn press(&self, button: WatchButton, now_ms: i64) -> Result<(), WatchError> {
        let mut inner = self.inner.lock().await;
        let b = match button {
            WatchButton::Feed => SmartButton::Feed,
            WatchButton::Sleep => SmartButton::Sleep,
            WatchButton::Diaper => SmartButton::Diaper,
        };
        let action = press(b, &derive_status(&inner.events), now_ms);
        let created = inner.backend.perform(&action).await.map_err(fail)?;
        let mut local = action;
        if let (ButtonAction::Create { event }, Some(id)) = (&mut local, created) {
            event.id = id;
        }
        apply(&mut inner.events, &local);
        Ok(())
    }
}

/// Puur deel, ook bruikbaar zonder server (tests, previews).
pub fn dashboard_for(events: &[BabyEvent], birth_ms: Option<i64>, now_ms: i64) -> WatchDashboard {
    let status = derive_status(events);
    let i = insights(events, birth_ms, now_ms);
    let faces = button_faces(&status, now_ms)
        .into_iter()
        .map(|f| {
            let (button, since, need) = match f.button {
                SmartButton::Feed => (WatchButton::Feed, status.last_feed_at, Some(&i.feed)),
                SmartButton::Sleep => (
                    WatchButton::Sleep,
                    match status.sleep {
                        crate::SleepState::Asleep { since } => Some(since),
                        crate::SleepState::Awake { since } => since,
                    },
                    Some(&i.sleep),
                ),
                SmartButton::Diaper => (WatchButton::Diaper, status.last_diaper_at, None),
            };
            WatchFace {
                button,
                icon: f.icon,
                elapsed: f.elapsed,
                description: f.description,
                since_ms: since,
                need_score: match need {
                    Some(n) => n.score as f64,
                    // Luier: de ring is vol na 5 uur, dan is het echt tijd.
                    None => since.map(|t| (now_ms - t).max(0) as f64 / DIAPER_FULL_MS as f64).unwrap_or(0.0),
                },
                need_level: need.map(|n| level(n.level)).unwrap_or(WatchLevel::Unknown),
            }
        })
        .collect();
    WatchDashboard {
        faces,
        slept_last_6h_minutes: i.slept_last_6h_ms / 60_000,
        slept_last_24h_minutes: i.slept_last_24h_ms / 60_000,
    }
}
