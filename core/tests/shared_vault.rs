mod vault_fixture;
use atomic_lib::{
    agents::Agent,
    vault::{
        dek::DriveVaultKey,
        shared::{Grant, Recipient, Role},
        shared_log,
        store::MemoryVaultStore,
        sync::{export_vault_segment, import_vault_batch},
    },
};
use babywatch_core::{backend::BabyNode, BabyEvent, EventKind};
use std::{collections::BTreeMap, path::Path, process::Command};

fn device_relay(role: &str, base: &str) -> shared_log::client::Relay {
    let (endpoint, session) = if let Some(run) = std::env::var_os("BABYWATCH_PROVIDER_FIXTURE") {
        let saved = std::fs::read(Path::new(&run).join(format!("{role}.json"))).unwrap();
        serde_json::from_slice::<(String, String)>(&saved).unwrap()
    } else {
        (base.to_owned(), role.to_owned())
    };
    assert_eq!(endpoint, base);
    shared_log::client::Relay::new(&endpoint, session).unwrap()
}

#[tokio::test]
#[ignore = "spawned by the store-and-forward test"]
async fn writer_process() {
    let Some(dir) = std::env::var_os("BABYWATCH_TEST_WRITER") else {
        return;
    };
    let dir = Path::new(&dir);
    let config = serde_json::from_slice(&std::fs::read(dir.join("config")).unwrap()).unwrap();
    let secret = std::fs::read_to_string(dir.join("writer-secret")).unwrap();
    let node = BabyNode::open(&dir.join("writer-db"), &secret, config)
        .await
        .unwrap();
    let base = std::env::var("BABYWATCH_TEST_RELAY").unwrap();
    let relay = device_relay("writer", &base);
    shared_log::disable(node.db(), &node.config.baby).unwrap();
    node.create_event(&BabyEvent::new(EventKind::Diaper, 86_400_001))
        .await
        .unwrap();
    relay
        .subscribe(node.db(), &node.config.drive, &node.config.baby)
        .await
        .unwrap();
    node.create_legacy_event(&BabyEvent::new(EventKind::Diaper, 1_000))
        .await
        .unwrap();
    assert_eq!(node.migrate_legacy_events().await.unwrap(), 1);
    assert!(shared_log::pending(node.db(), &node.config.baby)
        .unwrap()
        .is_none());
    let event = node
        .create_event(&BabyEvent::new(EventKind::Sleep, 86_400_000))
        .await
        .unwrap();
    let upload = shared_log::pending(node.db(), &node.config.baby)
        .unwrap()
        .expect("a local log write queues an upload");
    // Simulate a lost reply: the next attempt must upload the exact same object.
    assert_eq!(
        upload.bytes,
        shared_log::pending(node.db(), &node.config.baby)
            .unwrap()
            .unwrap()
            .bytes
    );
    let denied = shared_log::client::Relay::new(&base, "outsider".into()).unwrap();
    assert!(denied
        .sync(node.db(), &node.config.drive, &node.config.baby)
        .await
        .is_err());
    assert_eq!(
        shared_log::pending(node.db(), &node.config.baby)
            .unwrap()
            .unwrap()
            .bytes,
        upload.bytes
    );
    relay
        .sync(node.db(), &node.config.drive, &node.config.baby)
        .await
        .unwrap();
    std::fs::write(dir.join("event-id"), event).unwrap();
    assert!(shared_log::pending(node.db(), &node.config.baby)
        .unwrap()
        .is_none());
}

#[tokio::test]
#[ignore = "spawned by the store-and-forward test"]
async fn setup_process() {
    let Some(dir) = std::env::var_os("BABYWATCH_TEST_SETUP") else {
        return;
    };
    let dir = Path::new(&dir);
    let (node, secret) = BabyNode::create_family(&dir.join("writer-db"), "Parent A", "Child", None)
        .await
        .unwrap();
    let owner = node.db().get_default_agent().unwrap();
    let reader = Agent::new(None).unwrap();
    use atomic_lib::{urls, Storelike, Value};
    let mut family = node
        .db()
        .get_resource(&node.config.drive.as_str().into())
        .await
        .unwrap();
    family
        .set_unsafe(
            urls::READ.into(),
            Value::ResourceArray(vec![
                owner.subject.clone().into(),
                reader.subject.clone().into(),
            ]),
        )
        .unwrap();
    family.save_locally(node.db()).await.unwrap();
    let members = BTreeMap::from([
        (
            owner.subject.to_string(),
            (Role::Writer, Recipient::register(&owner).unwrap()),
        ),
        (
            reader.subject.to_string(),
            (Role::Reader, Recipient::register(&reader).unwrap()),
        ),
    ]);
    let grant = Grant::rotate(&owner, &node.config.drive, 0, &members).unwrap();
    // A paired device already has the family skeleton. Seed only this empty
    // fixture before the writer creates the event; it contains no log entries.
    let seed = MemoryVaultStore::new();
    let key = DriveVaultKey::generate(1);
    export_vault_segment(
        node.db(),
        &node.config.drive.as_str().into(),
        &key,
        &seed,
        "fixture",
        "device",
        1,
        1,
        false,
        &BTreeMap::new(),
        Default::default(),
    )
    .await
    .unwrap()
    .unwrap();
    for i in 0..2 {
        let target = BabyNode::join(
            &dir.join(format!("recipient-{i}")),
            &reader.build_secret().unwrap(),
            node.config.clone(),
        )
        .await
        .unwrap();
        import_vault_batch(target.db(), &key, &seed, "vault/fixture/", None)
            .await
            .unwrap();
        shared_log::enable(
            target.db(),
            &target.config.drive,
            &target.config.baby,
            grant.clone(),
        )
        .unwrap();
        assert!(target.recent_events(50).await.unwrap().is_empty());
    }
    std::fs::write(
        dir.join("genesis"),
        family.get(urls::GENESIS).unwrap().to_string(),
    )
    .unwrap();
    std::fs::write(dir.join("grant"), serde_json::to_vec(&grant).unwrap()).unwrap();
    shared_log::enable(node.db(), &node.config.drive, &node.config.baby, grant).unwrap();
    std::fs::write(dir.join("writer-secret"), secret).unwrap();
    std::fs::write(dir.join("reader-secret"), reader.build_secret().unwrap()).unwrap();
    std::fs::write(
        dir.join("config"),
        serde_json::to_vec(&node.config).unwrap(),
    )
    .unwrap();
}

#[tokio::test]
async fn distinct_account_receives_after_writer_process_exits() {
    let dir = std::env::temp_dir().join(format!(
        "babywatch-vault-{}-{}",
        std::process::id(),
        atomic_lib::utils::now()
    ));
    std::fs::create_dir(&dir).unwrap();
    let exe = std::env::current_exe().unwrap();
    let setup = Command::new(&exe)
        .args(["--ignored", "--exact", "setup_process", "--nocapture"])
        .env("BABYWATCH_TEST_SETUP", &dir)
        .status()
        .unwrap();
    assert!(setup.success());
    let fixture = vault_fixture::RelayFixture::start(&dir);
    if let Some(run) = std::env::var_os("BABYWATCH_PROVIDER_FIXTURE") {
        let run = Path::new(&run);
        std::fs::write(run.join("devices"), dir.to_str().unwrap()).unwrap();
        let origin = std::fs::read_to_string(run.join("origin")).unwrap();
        let phone = Command::new("flutter")
            .current_dir(Path::new(env!("CARGO_MANIFEST_DIR")).join("../app"))
            .args([
                "test",
                "--no-pub",
                "--dart-define=BABYWATCH_SHARED_VAULT=true",
            ])
            .arg(format!(
                "--dart-define=BABYWATCH_DEV_ACCOUNT_PROVIDER={origin}"
            ))
            .arg("test/dev_provider_test.dart")
            .status()
            .unwrap();
        assert!(phone.success(), "phone login and session reopen");
    }
    // Only the synthetic relay clients need the temporary fixture authority.
    let fixture_ca = std::env::var_os("BABYWATCH_PROVIDER_FIXTURE")
        .map(|run| ("SSL_CERT_FILE", Path::new(&run).join("ca.pem")));
    let writer = Command::new(exe)
        .envs(fixture_ca.clone())
        .args(["--ignored", "--exact", "writer_process", "--nocapture"])
        .env("BABYWATCH_TEST_WRITER", &dir)
        .env("BABYWATCH_TEST_RELAY", &fixture.base)
        .status()
        .unwrap();
    assert!(writer.success());
    let readers = Command::new(std::env::current_exe().unwrap())
        .envs(fixture_ca)
        .args(["--ignored", "--exact", "reader_process", "--nocapture"])
        .env("BABYWATCH_TEST_READER", &dir)
        .env("BABYWATCH_TEST_RELAY", &fixture.base)
        .status()
        .unwrap();
    assert!(readers.success());
    assert_eq!(fixture.finish(), 1, "only one ciphertext was uploaded");
    std::fs::remove_dir_all(dir).unwrap();
}

#[tokio::test]
#[ignore = "spawned by the store-and-forward test"]
async fn reader_process() {
    let dir = std::path::PathBuf::from(std::env::var_os("BABYWATCH_TEST_READER").unwrap());
    let base = std::env::var("BABYWATCH_TEST_RELAY").unwrap();
    let config: babywatch_core::backend::Config =
        serde_json::from_slice(&std::fs::read(dir.join("config")).unwrap()).unwrap();
    let secret = std::fs::read_to_string(dir.join("reader-secret")).unwrap();
    let relay = device_relay("reader", &base);
    for i in 0..2 {
        let node = BabyNode::open(&dir.join(format!("recipient-{i}")), &secret, config.clone())
            .await
            .unwrap();
        assert_eq!(shared_log::cursor(node.db(), &config.baby).unwrap(), 0);
        assert!(node.recent_events(50).await.unwrap().is_empty());
        for _ in 0..2 {
            relay
                .sync(node.db(), &config.drive, &config.baby)
                .await
                .unwrap();
        }
        assert_eq!(shared_log::cursor(node.db(), &config.baby).unwrap(), 1);
        let events = node.recent_events(50).await.unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].kind, EventKind::Sleep);
        assert_eq!(
            events[0].id,
            std::fs::read_to_string(dir.join("event-id")).unwrap()
        );
    }
}
