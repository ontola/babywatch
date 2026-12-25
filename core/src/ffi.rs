//! Kotlin-API voor het horloge, via UniFFI. Zelfde gedrag als de Flutter-brug:
//! de watchface roept `dashboard` aan voor de complicaties en `press` bij een tik.

use crate::backend::{BabyNode, Config};
use atomic_kotlin::AtomicNode;
use crate::needs::NeedLevel;
use crate::{already_reported, apply, button_faces, derive_status, insights, press, BabyEvent, ButtonAction, SmartButton};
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

/// Na zo lang is een schone luier echt aan de beurt (ring vol).
pub const DIAPER_FULL_MS: i64 = 5 * 60 * 60 * 1000;

struct Inner {
    backend: BabyNode,
    events: Vec<BabyEvent>,
}

/// De babylogica op de Atomic-node van het horloge. De node zelf (store,
/// agent, Iroh, peers) komt uit atomic_kotlin; Kotlin opent en beheert hem.
#[derive(uniffi::Object)]
pub struct WatchCore {
    inner: Mutex<Inner>,
    birth_ms: Option<i64>,
}

#[uniffi::export(async_runtime = "tokio")]
impl WatchCore {
    /// `node` is de geopende `AtomicNode` van het horloge, al ingelogd met de
    /// agent van de telefoon. `config_json` is de gezinsconfig die de telefoon
    /// via de Wear Data Layer stuurt (drive, baby, ontologie).
    #[uniffi::constructor]
    pub async fn create(
        node: Arc<AtomicNode>,
        config_json: String,
        birth_ms: Option<i64>,
    ) -> Result<Arc<Self>, WatchError> {
        let config: Config = serde_json::from_str(&config_json).map_err(fail)?;
        let mut backend = BabyNode::from_db(node.db().clone(), config);
        backend.device_kind = Some("watch".into());
        let events = backend.recent_events(300).await.map_err(fail)?;
        Ok(Arc::new(WatchCore { inner: Mutex::new(Inner { backend, events }), birth_ms }))
    }

    /// Leest de lokale store opnieuw; wat andere apparaten loggen komt daar
    /// via de live-sync vanzelf in. Waar als er iets veranderd is, ook als
    /// alleen een bestaand event wijzigde (een slaap die eindigde).
    pub async fn refresh(&self) -> Result<bool, WatchError> {
        let mut inner = self.inner.lock().await;
        let events = inner.backend.recent_events(300).await.map_err(fail)?;
        let changed = events != inner.events;
        inner.events = events;
        Ok(changed)
    }

    /// Hoeveel events er lokaal staan (diagnose).
    pub async fn event_count(&self) -> u32 {
        self.inner.lock().await.events.len() as u32
    }

    pub async fn dashboard(&self, now_ms: i64) -> WatchDashboard {
        let inner = self.inner.lock().await;
        dashboard_for(&inner.events, self.birth_ms, now_ms)
    }

    /// Eén tik. `last_sleep_tap` is de vorige tik op de slaapknop van dit
    /// horloge (het proces stopt tussendoor, dus de app bewaart hem). Onwaar
    /// als een ander toestel hetzelfde net al meldde: dan verandert er niets.
    pub async fn press(
        &self,
        button: WatchButton,
        now_ms: i64,
        last_sleep_tap: Option<i64>,
    ) -> Result<bool, WatchError> {
        let mut inner = self.inner.lock().await;
        let b = match button {
            WatchButton::Feed => SmartButton::Feed,
            WatchButton::Sleep => SmartButton::Sleep,
            WatchButton::Diaper => SmartButton::Diaper,
        };
        let status = derive_status(&inner.events);
        if already_reported(b, &status, last_sleep_tap, now_ms) {
            return Ok(false);
        }
        let action = press(b, &status, now_ms);
        let created = inner.backend.perform(&action).await.map_err(fail)?;
        let mut local = action;
        if let (ButtonAction::Create { event }, Some(id)) = (&mut local, created) {
            event.id = id;
        }
        apply(&mut inner.events, &local);
        Ok(true)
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

/// Het verschil met UTC in minuten, voor de dagpagina's van het log. Roep aan
/// voor [`WatchCore::create`] en bij een tijdzonewissel.
#[uniffi::export]
pub fn set_utc_offset_minutes(minutes: i32) {
    crate::backend::set_utc_offset_minutes(minutes);
}

/// Zou [`WatchCore::press`] deze slaaptik negeren, omdat een ander toestel de
/// wissel op `changed_ms` net al meldde? Werkt zonder geopend logboek.
#[uniffi::export]
pub fn sleep_tap_ignored(changed_ms: i64, last_sleep_tap: Option<i64>, now_ms: i64) -> bool {
    crate::model::same_report(changed_ms, last_sleep_tap, now_ms)
}
