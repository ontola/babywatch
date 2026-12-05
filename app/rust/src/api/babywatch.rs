//! De API die de Flutter-app ziet. Dunne laag over `babywatch_core`:
//! alle logica (slimme knoppen, behoefte-score, Atomic-sync) zit in de kern.

use babywatch_core::backend::{AtomicBackend, Config};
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
    /// Waar staat de data: "atomic" of "demo".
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

/// Houdt de events van één baby bij en praat met Atomic (of draait in demo-modus).
#[frb(opaque)]
pub struct BabyClient {
    backend: Option<AtomicBackend>,
    events: Vec<BabyEvent>,
    birth_ms: Option<i64>,
}

impl BabyClient {
    /// Verbindt met Atomic. `config_json` komt uit `babywatch setup`; de secret
    /// staat los in de veilige opslag van het apparaat.
    pub async fn connect(
        config_json: String,
        agent_secret: String,
        birth_ms: Option<i64>,
    ) -> Result<BabyClient, String> {
        let mut config: Config = serde_json::from_str(&config_json).map_err(|e| e.to_string())?;
        config.agent_secret = agent_secret;
        let backend = AtomicBackend::connect(config).await.map_err(|e| e.to_string())?;
        let mut client = BabyClient { backend: Some(backend), events: vec![], birth_ms };
        client.refresh().await?;
        Ok(client)
    }

    /// Zonder server: alles blijft op dit apparaat. Voor de eerste start en tests.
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
            birth_ms: Some(now_ms - 6 * 7 * 24 * 60 * MIN),
            events: vec![
                mk(EventKind::Feed, "f1", now_ms - 130 * MIN, Some(now_ms - 130 * MIN)),
                mk(EventKind::Sleep, "s1", now_ms - 200 * MIN, Some(now_ms - 150 * MIN)),
                mk(EventKind::Diaper, "d1", now_ms - 65 * MIN, Some(now_ms - 65 * MIN)),
                mk(EventKind::Sleep, "s2", now_ms - 45 * MIN, None),
            ],
        }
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

    /// Eén tik op een slimme knop. Werkt meteen lokaal bij en schrijft daarna
    /// naar Atomic. Mislukt het schrijven, dan wordt de lokale wijziging teruggedraaid.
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

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}
