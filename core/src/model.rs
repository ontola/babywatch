//! Het datamodel van Babywatch en de logica achter de slimme knoppen.
//!
//! Alles hier is puur (geen netwerk, geen klok): de huidige tijd wordt altijd
//! meegegeven als `now_ms`. Zo gedragen telefoon, horloge en tests zich gelijk.

use serde::{Deserialize, Serialize};

/// Milliseconden sinds Unix epoch, zoals Atomic Data timestamps opslaat.
pub type Millis = i64;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum EventKind {
    Feed,
    Sleep,
    Diaper,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FeedType {
    BreastLeft,
    BreastRight,
    Bottle,
    Solid,
}

/// Eén logregel: een voeding, een slaap of een luier.
///
/// Een slaap heeft een begin en (zodra hij wakker is) een eind. Voeding en
/// luier zijn momenten: `end_ms` is dan leeg of gelijk aan `start_ms`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BabyEvent {
    /// Subject van de resource in Atomic. Leeg voor een event dat nog niet is opgeslagen.
    pub id: String,
    pub kind: EventKind,
    pub start_ms: Millis,
    pub end_ms: Option<Millis>,
    /// Subject van de agent die het logde (wie van jullie tweeën).
    pub author: Option<String>,
    /// Wanneer het event gelogd is (niet wanneer het gebeurde), in ms.
    #[serde(default)]
    pub created_ms: Option<Millis>,
    /// Begin van het node-ID van het apparaat waarop het gelogd is.
    #[serde(default)]
    pub device: Option<String>,
    /// Soort apparaat: "phone", "tablet" of "watch".
    #[serde(default)]
    pub device_kind: Option<String>,
    pub feed_type: Option<FeedType>,
    pub amount_ml: Option<i64>,
    pub wet: Option<bool>,
    pub dirty: Option<bool>,
    pub note: Option<String>,
}

impl BabyEvent {
    pub fn new(kind: EventKind, start_ms: Millis) -> Self {
        BabyEvent {
            id: String::new(),
            kind,
            start_ms,
            end_ms: None,
            author: None,
            created_ms: None,
            device: None,
            device_kind: None,
            feed_type: None,
            amount_ml: None,
            wet: None,
            dirty: None,
            note: None,
        }
    }

    /// Een slaap zonder eind loopt nog.
    pub fn is_open(&self) -> bool {
        self.kind == EventKind::Sleep && self.end_ms.is_none()
    }

    /// Het moment waarop dit event "klaar" was: eind als die er is, anders begin.
    pub fn finished_at(&self) -> Millis {
        self.end_ms.unwrap_or(self.start_ms)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "state", rename_all = "lowercase")]
pub enum SleepState {
    /// Slaapt sinds `since`.
    Asleep { since: Millis },
    /// Wakker sinds `since` (eind van de laatste slaap), of onbekend.
    Awake { since: Option<Millis> },
}

/// Wat de watchface en de telefoon in één oogopslag tonen.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BabyStatus {
    pub last_feed_at: Option<Millis>,
    pub last_diaper_at: Option<Millis>,
    pub sleep: SleepState,
    /// Subject van de lopende slaap, nodig om hem met één tik te sluiten.
    pub open_sleep_id: Option<String>,
}

/// Leidt de huidige status af uit een lijst events (volgorde maakt niet uit).
pub fn derive_status(events: &[BabyEvent]) -> BabyStatus {
    let latest = |kind: EventKind| {
        events
            .iter()
            .filter(|e| e.kind == kind)
            .map(|e| e.start_ms)
            .max()
    };

    // De meest recent gestarte slaap bepaalt de toestand. Een oudere slaap die
    // per ongeluk open bleef staan telt niet: die is vergeten af te sluiten.
    let last_sleep = events
        .iter()
        .filter(|e| e.kind == EventKind::Sleep)
        .max_by_key(|e| e.start_ms);

    let (sleep, open_sleep_id) = match last_sleep {
        Some(s) if s.is_open() => (SleepState::Asleep { since: s.start_ms }, Some(s.id.clone())),
        Some(s) => (SleepState::Awake { since: s.end_ms }, None),
        None => (SleepState::Awake { since: None }, None),
    };

    BabyStatus {
        last_feed_at: latest(EventKind::Feed),
        last_diaper_at: latest(EventKind::Diaper),
        sleep,
        open_sleep_id,
    }
}

/// De drie slimme knoppen op horloge en telefoon.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SmartButton {
    Feed,
    Sleep,
    Diaper,
}

/// Wat er moet gebeuren als iemand op een knop tikt.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum ButtonAction {
    /// Maak een nieuw event aan.
    Create { event: BabyEvent },
    /// Sluit een lopende slaap af (hij is wakker).
    Close { id: String, end_ms: Millis },
}

/// Eén tik op een slimme knop.
///
/// - Fles: "hij heeft nu gegeten".
/// - Maan/zon: slaapt hij, dan is hij nu wakker; is hij wakker, dan slaapt hij nu.
/// - Luier: "nu een luier verschoond".
pub fn press(button: SmartButton, status: &BabyStatus, now_ms: Millis) -> ButtonAction {
    match button {
        SmartButton::Feed => {
            let mut e = BabyEvent::new(EventKind::Feed, now_ms);
            e.end_ms = Some(now_ms);
            ButtonAction::Create { event: e }
        }
        SmartButton::Diaper => {
            let mut e = BabyEvent::new(EventKind::Diaper, now_ms);
            e.end_ms = Some(now_ms);
            ButtonAction::Create { event: e }
        }
        SmartButton::Sleep => match (&status.sleep, &status.open_sleep_id) {
            (SleepState::Asleep { .. }, Some(id)) => ButtonAction::Close {
                id: id.clone(),
                end_ms: now_ms,
            },
            _ => ButtonAction::Create {
                event: BabyEvent::new(EventKind::Sleep, now_ms),
            },
        },
    }
}

/// Zo kort na elkaar telt dezelfde melding van twee toestellen als één.
pub const SAME_REPORT: Millis = 5 * 60_000;

/// Is deze tik op de slaapknop dezelfde melding die een ander toestel net al
/// deed? Dan moet hij niets doen.
///
/// De slaapknop wisselt tussen slapen en wakker. Melden beide ouders ongeveer
/// tegelijk dat hij wakker is en komt de eerste melding binnen vlak voor de
/// tweede tik, dan zou die tik hem weer in slaap zetten (en andersom).
///
/// `own_last_tap` is de vorige tik op de slaapknop op dit toestel (ook een
/// genegeerde), of het moment van een eigen aanpassing. Ligt die op of na de
/// laatste wissel, dan kende deze ouder de stand al en telt de tik gewoon.
/// Nog een keer tikken werkt dus altijd.
pub fn already_reported(
    button: SmartButton,
    status: &BabyStatus,
    own_last_tap: Option<Millis>,
    now_ms: Millis,
) -> bool {
    let changed = match (button, status.sleep) {
        (SmartButton::Sleep, SleepState::Asleep { since }) => since,
        (SmartButton::Sleep, SleepState::Awake { since: Some(since) }) => since,
        _ => return false,
    };
    same_report(changed, own_last_tap, now_ms)
}

/// Het tijdsdeel van [`already_reported`]: hoort een tik op `now_ms` bij de
/// slaapwissel op `changed`? Los, zodat het horloge een tik kan tekenen
/// voordat het logboek open is.
pub fn same_report(changed: Millis, own_last_tap: Option<Millis>, now_ms: Millis) -> bool {
    // Absoluut: klokken lopen niet precies gelijk, en het horloge verwerkt een
    // tik soms pas na de sync.
    (now_ms - changed).abs() < SAME_REPORT && own_last_tap.is_none_or(|t| t < changed)
}

/// Past een actie lokaal toe, zodat de knop meteen klopt (optimistisch),
/// nog voordat de server antwoordt.
pub fn apply(events: &mut Vec<BabyEvent>, action: &ButtonAction) {
    match action {
        ButtonAction::Create { event } => events.push(event.clone()),
        ButtonAction::Close { id, end_ms } => {
            if let Some(e) = events.iter_mut().find(|e| &e.id == id) {
                e.end_ms = Some(*end_ms);
            }
        }
    }
}

/// Wat een knop toont: icoon-toestand plus een korte tijd als "2:10".
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ButtonFace {
    pub button: SmartButton,
    /// "bottle", "moon", "sun" of "diaper": de app kiest het bijbehorende icoon.
    pub icon: String,
    /// Uren:minuten sinds het moment, of "--" als het nog nooit gebeurde.
    pub elapsed: String,
    /// Voor schermlezers en de beschrijving van de complicatie.
    pub description: String,
}

/// Formatteert een duur als "u:mm", bijvoorbeeld 130 minuten wordt "2:10".
pub fn format_elapsed(from_ms: Option<Millis>, now_ms: Millis) -> String {
    match from_ms {
        None => "--".into(),
        Some(t) => {
            let minutes = ((now_ms - t).max(0)) / 60_000;
            format!("{}:{:02}", minutes / 60, minutes % 60)
        }
    }
}

pub fn button_faces(status: &BabyStatus, now_ms: Millis) -> Vec<ButtonFace> {
    let feed = format_elapsed(status.last_feed_at, now_ms);
    let diaper = format_elapsed(status.last_diaper_at, now_ms);
    let sleep_face = match status.sleep {
        SleepState::Asleep { since } => {
            let t = format_elapsed(Some(since), now_ms);
            ButtonFace {
                button: SmartButton::Sleep,
                icon: "moon".into(),
                description: format!("Slapen: al {t}. Tik als hij wakker is."),
                elapsed: t,
            }
        }
        SleepState::Awake { since } => {
            let t = format_elapsed(since, now_ms);
            ButtonFace {
                button: SmartButton::Sleep,
                icon: "sun".into(),
                description: format!("Wakker: al {t}. Tik bij slapen."),
                elapsed: t,
            }
        }
    };
    vec![
        ButtonFace {
            button: SmartButton::Feed,
            icon: "bottle".into(),
            description: format!("Eten: {feed} geleden. Tik bij eten."),
            elapsed: feed,
        },
        sleep_face,
        ButtonFace {
            button: SmartButton::Diaper,
            icon: "diaper".into(),
            description: format!("Luier: {diaper} geleden. Tik bij een luier."),
            elapsed: diaper,
        },
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    const MIN: Millis = 60_000;

    fn ev(kind: EventKind, id: &str, start: Millis, end: Option<Millis>) -> BabyEvent {
        let mut e = BabyEvent::new(kind, start);
        e.id = id.into();
        e.end_ms = end;
        e
    }

    #[test]
    fn empty_history_is_awake_and_unknown() {
        let s = derive_status(&[]);
        assert_eq!(s.sleep, SleepState::Awake { since: None });
        assert_eq!(s.last_feed_at, None);
        let faces = button_faces(&s, 0);
        assert_eq!(faces[0].elapsed, "--");
        assert_eq!(faces[1].icon, "sun");
    }

    #[test]
    fn open_sleep_means_asleep() {
        let events = vec![
            ev(EventKind::Feed, "f1", 0, Some(0)),
            ev(EventKind::Sleep, "s1", 10 * MIN, None),
        ];
        let s = derive_status(&events);
        assert_eq!(s.sleep, SleepState::Asleep { since: 10 * MIN });
        assert_eq!(s.open_sleep_id.as_deref(), Some("s1"));
        let faces = button_faces(&s, 55 * MIN);
        assert_eq!(faces[1].icon, "moon");
        assert_eq!(faces[1].elapsed, "0:45");
        assert_eq!(faces[0].elapsed, "0:55");
    }

    #[test]
    fn forgotten_old_open_sleep_is_ignored() {
        let events = vec![
            ev(EventKind::Sleep, "old", 0, None),
            ev(EventKind::Sleep, "new", 100 * MIN, Some(160 * MIN)),
        ];
        let s = derive_status(&events);
        assert_eq!(s.sleep, SleepState::Awake { since: Some(160 * MIN) });
        assert_eq!(s.open_sleep_id, None);
    }

    #[test]
    fn sleep_button_toggles() {
        let mut events = vec![];
        let now = 1_000 * MIN;
        let a = press(SmartButton::Sleep, &derive_status(&events), now);
        let ButtonAction::Create { mut event } = a else { panic!("verwacht Create") };
        assert_eq!(event.kind, EventKind::Sleep);
        assert!(event.is_open());
        event.id = "s1".into();
        apply(&mut events, &ButtonAction::Create { event });

        let s = derive_status(&events);
        assert!(matches!(s.sleep, SleepState::Asleep { .. }));
        let b = press(SmartButton::Sleep, &s, now + 30 * MIN);
        assert_eq!(b, ButtonAction::Close { id: "s1".into(), end_ms: now + 30 * MIN });
        apply(&mut events, &b);
        assert_eq!(
            derive_status(&events).sleep,
            SleepState::Awake { since: Some(now + 30 * MIN) }
        );
    }

    #[test]
    fn second_parent_reporting_awake_does_not_start_a_sleep() {
        // De ene ouder meldde wakker om 58; dat is net gesynct als de andere tikt.
        let s = derive_status(&[ev(EventKind::Sleep, "s1", 0, Some(58 * MIN))]);
        let dup = |own, now| already_reported(SmartButton::Sleep, &s, own, now);
        assert!(dup(None, 58 * MIN + 20_000));
        assert!(dup(Some(0), 60 * MIN));
        // Klok loopt iets achter, of een bewaarde tik van vlak ervoor.
        assert!(dup(None, 58 * MIN - 20_000));
        // Nog een tik na de genegeerde, of na een eigen melding: telt gewoon.
        assert!(!dup(Some(58 * MIN + 20_000), 59 * MIN));
        assert!(!dup(Some(58 * MIN), 59 * MIN));
        // Later in slaap gevallen.
        assert!(!dup(None, 63 * MIN));
        // De andere knoppen wisselen niet.
        assert!(!already_reported(SmartButton::Feed, &s, None, 59 * MIN));
    }

    #[test]
    fn second_parent_reporting_asleep_does_not_wake_him() {
        let s = derive_status(&[ev(EventKind::Sleep, "s1", 10 * MIN, None)]);
        assert!(already_reported(SmartButton::Sleep, &s, None, 11 * MIN));
        assert!(!already_reported(SmartButton::Sleep, &s, None, 40 * MIN));
        assert!(!already_reported(SmartButton::Sleep, &derive_status(&[]), None, 0));
    }

    #[test]
    fn feed_and_diaper_are_moments() {
        let s = derive_status(&[]);
        for (button, kind) in [(SmartButton::Feed, EventKind::Feed), (SmartButton::Diaper, EventKind::Diaper)] {
            let ButtonAction::Create { event } = press(button, &s, 42) else { panic!() };
            assert_eq!(event.kind, kind);
            assert_eq!(event.end_ms, Some(42));
        }
    }

    #[test]
    fn elapsed_formatting() {
        assert_eq!(format_elapsed(Some(0), 130 * MIN), "2:10");
        assert_eq!(format_elapsed(Some(0), 5 * MIN + 59_000), "0:05");
        assert_eq!(format_elapsed(Some(10), 0), "0:00");
    }
}
