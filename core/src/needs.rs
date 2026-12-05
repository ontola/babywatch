//! Hoe hard is een voeding of slaapje nu waarschijnlijk nodig?
//!
//! De score is "verstreken tijd / verwachte tijd": 0 net gegeten of net wakker,
//! 1 precies op het verwachte moment, daarboven over tijd. De verwachte tijd
//! komt bij voorkeur uit jullie eigen geschiedenis (mediaan van de laatste
//! tussenpozen). Zijn er te weinig gegevens, dan valt hij terug op richtwaarden
//! per leeftijd. Dit is een hulpmiddel, geen medisch advies.

use crate::model::{derive_status, BabyEvent, EventKind, Millis, SleepState};
use serde::{Deserialize, Serialize};

const MIN: Millis = 60_000;
const HOUR: Millis = 60 * MIN;
const DAY: Millis = 24 * HOUR;
const WEEK: Millis = 7 * DAY;

/// Minimaal aantal eigen tussenpozen voordat we die vertrouwen.
const MIN_SAMPLES: usize = 5;
/// Alleen recente geschiedenis telt: baby's veranderen snel.
const HISTORY: Millis = 3 * DAY;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum NeedLevel {
    /// Score onder 0,6.
    Calm,
    /// 0,6 tot 0,9: binnenkort.
    Soon,
    /// 0,9 of meer: nu.
    Now,
    /// Hij slaapt, dus geen slaapbehoefte.
    Asleep,
    /// Nog nooit gelogd.
    Unknown,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Basis {
    /// Uit jullie eigen log.
    History,
    /// Richtwaarde voor zijn leeftijd.
    AgeDefault,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Need {
    /// Verstreken / verwacht. Begrensd op 2,0.
    pub score: f32,
    pub level: NeedLevel,
    /// De verwachte tussenpoos (voeding) of wakkertijd (slaap).
    pub expected_ms: Millis,
    /// Wanneer het verwacht wordt, als we dat weten.
    pub due_at: Option<Millis>,
    pub basis: Basis,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Insights {
    pub feed: Need,
    pub sleep: Need,
    /// Geslapen in de laatste 6 uur.
    pub slept_last_6h_ms: Millis,
    /// Geslapen in de laatste 24 uur.
    pub slept_last_24h_ms: Millis,
    /// Tijd sinds de laatste luier.
    pub diaper_ago_ms: Option<Millis>,
}

/// Richtwaarde tussen voedingen, op basis van leeftijd.
pub fn default_feed_interval(age: Option<Millis>) -> Millis {
    match age {
        Some(a) if a < 8 * WEEK => 150 * MIN,
        Some(a) if a < 16 * WEEK => 3 * HOUR,
        Some(a) if a < 26 * WEEK => 210 * MIN,
        Some(_) => 4 * HOUR,
        None => 3 * HOUR,
    }
}

/// Richtwaarde voor hoe lang hij wakker kan blijven, op basis van leeftijd.
pub fn default_wake_window(age: Option<Millis>) -> Millis {
    match age {
        Some(a) if a < 4 * WEEK => 45 * MIN,
        Some(a) if a < 12 * WEEK => 75 * MIN,
        Some(a) if a < 20 * WEEK => 105 * MIN,
        Some(a) if a < 28 * WEEK => 135 * MIN,
        Some(a) if a < 40 * WEEK => 165 * MIN,
        Some(a) if a < 52 * WEEK => 200 * MIN,
        Some(_) => 4 * HOUR,
        None => 90 * MIN,
    }
}

fn median(mut xs: Vec<Millis>) -> Option<Millis> {
    if xs.len() < MIN_SAMPLES {
        return None;
    }
    xs.sort_unstable();
    Some(xs[xs.len() / 2])
}

/// Tussenpozen tussen opeenvolgende voedingen in de recente geschiedenis.
fn feed_gaps(events: &[BabyEvent], now: Millis) -> Vec<Millis> {
    let mut starts: Vec<Millis> = events
        .iter()
        .filter(|e| e.kind == EventKind::Feed && e.start_ms > now - HISTORY && e.start_ms <= now)
        .map(|e| e.start_ms)
        .collect();
    starts.sort_unstable();
    starts
        .windows(2)
        .map(|w| w[1] - w[0])
        // Twee logs vlak na elkaar (links en rechts) zijn één voeding.
        .filter(|g| *g >= 30 * MIN && *g <= 8 * HOUR)
        .collect()
}

/// Wakkertijden: van het eind van een slaap tot het begin van de volgende.
fn wake_windows(events: &[BabyEvent], now: Millis) -> Vec<Millis> {
    let mut sleeps: Vec<&BabyEvent> = events
        .iter()
        .filter(|e| e.kind == EventKind::Sleep && e.start_ms > now - HISTORY)
        .collect();
    sleeps.sort_by_key(|e| e.start_ms);
    sleeps
        .windows(2)
        .filter_map(|w| Some(w[1].start_ms - w[0].end_ms?))
        .filter(|g| *g >= 10 * MIN && *g <= 8 * HOUR)
        .collect()
}

fn level(score: f32) -> NeedLevel {
    if score >= 0.9 {
        NeedLevel::Now
    } else if score >= 0.6 {
        NeedLevel::Soon
    } else {
        NeedLevel::Calm
    }
}

fn need(since: Option<Millis>, expected: Millis, basis: Basis, now: Millis) -> Need {
    match since {
        None => Need { score: 0.0, level: NeedLevel::Unknown, expected_ms: expected, due_at: None, basis },
        Some(t) => {
            let score = (((now - t).max(0)) as f32 / expected as f32).min(2.0);
            Need { score, level: level(score), expected_ms: expected, due_at: Some(t + expected), basis }
        }
    }
}

/// Totale slaap binnen het venster `[now - window, now]`; een lopende slaap telt tot nu.
pub fn slept_within(events: &[BabyEvent], window: Millis, now: Millis) -> Millis {
    let from = now - window;
    events
        .iter()
        .filter(|e| e.kind == EventKind::Sleep)
        .map(|e| {
            let start = e.start_ms.max(from);
            let end = e.end_ms.unwrap_or(now).min(now);
            (end - start).max(0)
        })
        .sum()
}

/// Alle metrics voor de watchface en de telefoon.
pub fn insights(events: &[BabyEvent], birth_ms: Option<Millis>, now: Millis) -> Insights {
    let status = derive_status(events);
    let age = birth_ms.map(|b| now - b);

    let (feed_expected, feed_basis) = match median(feed_gaps(events, now)) {
        Some(m) => (m, Basis::History),
        None => (default_feed_interval(age), Basis::AgeDefault),
    };
    let feed = need(status.last_feed_at, feed_expected, feed_basis, now);

    let (wake_expected, wake_basis) = match median(wake_windows(events, now)) {
        Some(m) => (m, Basis::History),
        None => (default_wake_window(age), Basis::AgeDefault),
    };
    let sleep = match status.sleep {
        SleepState::Asleep { .. } => Need {
            score: 0.0,
            level: NeedLevel::Asleep,
            expected_ms: wake_expected,
            due_at: None,
            basis: wake_basis,
        },
        SleepState::Awake { since } => need(since, wake_expected, wake_basis, now),
    };

    Insights {
        feed,
        sleep,
        slept_last_6h_ms: slept_within(events, 6 * HOUR, now),
        slept_last_24h_ms: slept_within(events, DAY, now),
        diaper_ago_ms: status.last_diaper_at.map(|t| (now - t).max(0)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn feed(t: Millis) -> BabyEvent {
        BabyEvent { end_ms: Some(t), ..BabyEvent::new(EventKind::Feed, t) }
    }
    fn sleep(id: &str, s: Millis, e: Option<Millis>) -> BabyEvent {
        BabyEvent { id: id.into(), end_ms: e, ..BabyEvent::new(EventKind::Sleep, s) }
    }

    #[test]
    fn age_default_when_little_history() {
        let now = 10 * DAY;
        let birth = now - 6 * WEEK;
        let events = vec![feed(now - 2 * HOUR)];
        let i = insights(&events, Some(birth), now);
        assert_eq!(i.feed.basis, Basis::AgeDefault);
        assert_eq!(i.feed.expected_ms, 150 * MIN);
        assert!((i.feed.score - 0.8).abs() < 0.01);
        assert_eq!(i.feed.level, NeedLevel::Soon);
    }

    #[test]
    fn learns_own_feed_rhythm() {
        let now = 10 * DAY;
        // Elke 2 uur een voeding, plus een dubbele log 5 minuten na de eerste.
        let mut events: Vec<BabyEvent> = (1..=8).map(|i| feed(now - i * 2 * HOUR)).collect();
        events.push(feed(now - 16 * HOUR + 5 * MIN));
        let i = insights(&events, None, now);
        assert_eq!(i.feed.basis, Basis::History);
        assert_eq!(i.feed.expected_ms, 2 * HOUR);
        assert!(i.feed.score >= 1.0);
        assert_eq!(i.feed.level, NeedLevel::Now);
    }

    #[test]
    fn sleep_need_and_totals() {
        let now = 10 * DAY;
        let events = vec![
            sleep("a", now - 7 * HOUR, Some(now - 5 * HOUR)), // 1u binnen 6u-venster
            sleep("b", now - 3 * HOUR, Some(now - HOUR)),     // 2u
        ];
        let i = insights(&events, Some(now - 10 * WEEK), now);
        assert_eq!(i.slept_last_6h_ms, 3 * HOUR);
        assert_eq!(i.slept_last_24h_ms, 4 * HOUR);
        // 60 min wakker van 75 min venster = 0,8
        assert!((i.sleep.score - 0.8).abs() < 0.01);
        assert_eq!(i.sleep.due_at, Some(now - HOUR + 75 * MIN));
    }

    #[test]
    fn asleep_has_no_sleep_need() {
        let now = DAY;
        let events = vec![sleep("a", now - 30 * MIN, None)];
        let i = insights(&events, None, now);
        assert_eq!(i.sleep.level, NeedLevel::Asleep);
        assert_eq!(i.slept_last_6h_ms, 30 * MIN);
    }

    #[test]
    fn unknown_without_events() {
        let i = insights(&[], None, DAY);
        assert_eq!(i.feed.level, NeedLevel::Unknown);
        assert_eq!(i.sleep.level, NeedLevel::Unknown);
        assert_eq!(i.diaper_ago_ms, None);
    }
}
