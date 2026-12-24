//! Twee apparaten in één proces: de telefoon (A) maakt het gezin aan, het
//! horloge (B) koppelt met dezelfde agent en synct via Iroh, zonder server.
#![cfg(feature = "atomic")]
#![recursion_limit = "512"]

use babywatch_core::backend::{p2p, BabyNode};
use babywatch_core::{BabyEvent, EventKind};
use atomic_lib::sync::{call::presets, invite::Endpoint, peer};

#[tokio::test(flavor = "multi_thread")]
async fn telefoon_en_horloge_syncen_peer_to_peer() {
    let tmp = std::env::temp_dir().join(format!("babywatch-p2p-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);

    // Telefoon: gezin aanmaken, een voeding loggen, Iroh starten.
    let (phone, secret) = BabyNode::create_family(&tmp.join("phone"), "Joep", "Baby", Some(0))
        .await
        .unwrap();
    let mut feed = BabyEvent::new(EventKind::Feed, 1_000);
    feed.amount_ml = Some(90);
    phone.create_event(&feed).await.unwrap();
    let phone_id = p2p::start(&phone, "Telefoon").await.unwrap();

    // Horloge: zelfde agent, eigen store, eigen endpoint (één globale node per proces).
    let watch = BabyNode::join(&tmp.join("watch"), &secret, phone.config.clone()).await.unwrap();
    let mut sleep = BabyEvent::new(EventKind::Sleep, 2_000);
    sleep.note = Some("op het horloge gelogd".into());
    // Het horloge kan pas schrijven als het de drive heeft: eerst syncen.
    let ep = Endpoint::builder(presets::N0).bind().await.unwrap();
    peer::add_endpoint_addr(&ep, peer::endpoint().unwrap().addr()).unwrap();
    let got = peer::sync_drive_with_peer_using(&ep, &phone_id, &watch.config.drive, watch.db(), true)
        .await
        .expect("sync horloge met telefoon");
    assert!(got > 0, "horloge kreeg niets binnen");

    // Uit de drive alleen is de hele config terug te vinden (zo werkt een uitnodiging).
    let mut bare = watch.clone();
    bare.config = babywatch_core::backend::Config { drive: watch.config.drive.clone(), ..Default::default() };
    bare.discover_config().await.unwrap();
    assert_eq!(bare.config.baby, phone.config.baby);
    assert_eq!(bare.config.ontology, phone.config.ontology);

    let events = watch.recent_events(50).await.unwrap();
    assert_eq!(events.len(), 1, "voeding van de telefoon staat op het horloge");
    assert_eq!(events[0].amount_ml, Some(90));

    // Horloge logt een slaapje; live-verbinding brengt het naar de telefoon.
    watch.create_event(&sleep).await.unwrap();
    let out = peer::sync_drive_with_peer_using_outcome(&ep, &phone_id, &watch.config.drive, watch.db(), true)
        .await
        .unwrap();
    let mut seen = false;
    for _ in 0..100 {
        if phone.recent_events(50).await.unwrap().len() == 2 {
            seen = true;
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    assert!(seen, "slaapje van het horloge kwam niet op de telefoon (pushed={})", out.pushed);
    let ev = phone.recent_events(50).await.unwrap();
    assert_eq!(ev[0].kind, EventKind::Sleep);
    assert_eq!(ev[0].note.as_deref(), Some("op het horloge gelogd"));
}

#[tokio::test(flavor = "multi_thread")]
async fn verwijderen_en_terugzetten() {
    let tmp = std::env::temp_dir().join(format!("babywatch-trash-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    let (node, _) = BabyNode::create_family(&tmp, "Joep", "Baby", None).await.unwrap();
    let id = node.create_event(&BabyEvent::new(EventKind::Diaper, 5_000)).await.unwrap();
    assert_eq!(node.recent_events(10).await.unwrap().len(), 1);
    node.delete_event(&id).await.unwrap();
    assert!(node.recent_events(10).await.unwrap().is_empty(), "verwijderd event staat er nog");
    node.restore_event(&id).await.unwrap();
    let ev = node.recent_events(10).await.unwrap();
    assert_eq!(ev.len(), 1);
    assert_eq!(ev[0].id, id);
}

#[tokio::test(flavor = "multi_thread")]
async fn tijden_aanpassen() {
    let tmp = std::env::temp_dir().join(format!("babywatch-times-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    let (node, _) = BabyNode::create_family(&tmp, "Joep", "Baby", None).await.unwrap();
    let id = node.create_event(&BabyEvent::new(EventKind::Sleep, 10_000)).await.unwrap();
    node.set_times(&id, 8_000, Some(20_000)).await.unwrap();
    let ev = node.recent_events(10).await.unwrap();
    assert_eq!((ev[0].start_ms, ev[0].end_ms), (8_000, Some(20_000)));
}

#[tokio::test(flavor = "multi_thread")]
async fn oude_events_worden_entries() {
    let tmp = std::env::temp_dir().join(format!("babywatch-migrate-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    let (node, _) = BabyNode::create_family(&tmp, "Joep", "Baby", None).await.unwrap();
    let mut feed = BabyEvent::new(EventKind::Feed, 1_000);
    feed.amount_ml = Some(60);
    node.create_legacy_event(&feed).await.unwrap();
    node.create_legacy_event(&BabyEvent::new(EventKind::Diaper, 2_000)).await.unwrap();
    node.create_event(&BabyEvent::new(EventKind::Sleep, 3_000)).await.unwrap();
    assert_eq!(node.recent_events(10).await.unwrap().len(), 1, "alleen het nieuwe event is een entry");

    assert_eq!(node.migrate_legacy_events().await.unwrap(), 2);
    let ev = node.recent_events(10).await.unwrap();
    assert_eq!(ev.len(), 3);
    assert_eq!(ev[2].amount_ml, Some(60));
    // Nog een keer: niets meer te doen, en geen dubbele entries.
    assert_eq!(node.migrate_legacy_events().await.unwrap(), 0);
    assert_eq!(node.recent_events(10).await.unwrap().len(), 3);
}

#[test]
fn uitnodiging_als_link() {
    use babywatch_core::backend::Invite;
    let inv = Invite { token: "eyJhIjoxfQ".into(), node_id: "ab".repeat(32), drive: "atomic:s_x".into() };
    let link = inv.to_link();
    assert!(link.starts_with("babywatch://join/"));
    assert!(link.len() < 1500);
    assert_eq!(Invite::parse(&link).unwrap(), inv);
    assert_eq!(Invite::parse(&format!("https://example.org/join#{}", inv.to_ticket())).unwrap(), inv);
    assert!(Invite::parse("onzin").is_err());
}
