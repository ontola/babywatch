//! Twee apparaten in één proces: de telefoon (A) maakt het gezin aan, het
//! horloge (B) koppelt met dezelfde agent en synct via Iroh, zonder server.
#![cfg(feature = "atomic")]
#![recursion_limit = "512"]

use babywatch_core::backend::{p2p, BabyNode};
use babywatch_core::{BabyEvent, EventKind};
use atomic_lib::sync::{invite::Endpoint, peer};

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
    let ep = Endpoint::builder().bind().await.unwrap();
    ep.add_node_addr(peer::endpoint().unwrap().node_addr().await.unwrap()).unwrap();
    let got = peer::sync_drive_with_peer_using(&ep, &phone_id, &watch.config.drive, watch.db(), true)
        .await
        .expect("sync horloge met telefoon");
    assert!(got > 0, "horloge kreeg niets binnen");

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
