//! Experimental explicit relay commands. All regular writes still use the
//! same local BabyNode and Iroh peer transport.
use crate::backend::BabyNode;
use atomic_lib::vault::{
    shared::{Recipient, Role},
    shared_log::{self, client::Relay},
};
use atomic_lib::Storelike;
use std::{collections::BTreeMap, path::Path};

pub async fn run(
    node: &BabyNode,
    command: &str,
    args: &[String],
) -> Result<(), Box<dyn std::error::Error>> {
    let db = node.db();
    let drive = &node.config.drive;
    let parent = &node.config.baby;
    let relay = || -> Result<Relay, Box<dyn std::error::Error>> {
        Ok(Relay::new(
            &std::env::var("BABYWATCH_VAULT_URL")?,
            std::env::var("BABYWATCH_VAULT_SESSION")?,
        )?)
    };
    match (command, args) {
        ("vault-recipient", []) => {
            let recipient = Recipient::register(&db.get_default_agent()?)?;
            println!("{}", serde_json::to_string(&recipient)?);
        }
        ("vault-grant", [previous, path]) => {
            let json = std::fs::read(Path::new(path))?;
            let members: BTreeMap<String, (Role, Recipient)> = serde_json::from_slice(&json)?;
            relay()?.rotate(db, drive, previous.parse()?, &members).await?;
        }
        ("vault-enable", []) => relay()?.subscribe(db, drive, parent).await?,
        ("vault-disable", []) => shared_log::disable(db, parent)?,
        ("vault-sync", []) => relay()?.sync(db, drive, parent).await?,
        _ => return Err("expected vault-recipient, vault-grant <previous-epoch> <members.json>, vault-enable, vault-disable or vault-sync".into()),
    }
    Ok(())
}
