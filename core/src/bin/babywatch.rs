//! Kleine CLI om Babywatch zonder server te testen. Elk `<dir>` is één apparaat
//! met een eigen lokale Atomic-store; apparaten syncen peer-to-peer via Iroh.
//!
//! ```text
//! babywatch init   <dir> <ouder> <baby-naam> [geboorte-ms]   nieuw gezin
//! babywatch serve  <dir>                                     online blijven, druk op knoppen van andere apparaten zien
//! babywatch invite <dir>                                     uitnodigingslink voor de andere ouder, en online blijven
//! babywatch accept <dir> <ouder> <link|bestand>              uitnodiging aannemen op een nieuw apparaat
//! babywatch link   <dir> <bron-dir> <node-id>                nog een apparaat van dezelfde ouder (zoals het horloge)
//! babywatch restore <dir> <bron-dir>                        alleen met de sleutel van bron-dir: gezin terugvinden via de relay
//! babywatch status <dir>
//! babywatch press  <dir> feed|sleep|diaper
//! ```
//!
//! De agent-secret staat in `<dir>/secret` (alleen voor deze test-CLI; de apps
//! bewaren hem in de veilige opslag).

use babywatch_core::backend::{p2p, BabyNode, Config, Invite};
use babywatch_core::{button_faces, derive_status, insights, press, SmartButton};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

type Res<T> = Result<T, Box<dyn std::error::Error>>;

fn now_ms() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64
}

fn usage() -> ! {
    eprintln!("gebruik: babywatch init|serve|invite|accept|link|status|press ... (zie de bron voor details)");
    std::process::exit(2)
}

fn save(dir: &Path, node: &BabyNode, secret: Option<&str>) -> Res<()> {
    std::fs::write(dir.join("babywatch.json"), serde_json::to_string_pretty(&node.config)?)?;
    if let Some(s) = secret {
        let path = dir.join("secret");
        std::fs::write(&path, s)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
        }
    }
    Ok(())
}

async fn open_node(dir: &Path) -> Res<BabyNode> {
    let config: Config = serde_json::from_str(&std::fs::read_to_string(dir.join("babywatch.json"))?)?;
    let secret = std::fs::read_to_string(dir.join("secret"))?;
    Ok(BabyNode::open(&dir.join("db"), secret.trim(), config).await?)
}

async fn load(dir: &Path) -> Res<BabyNode> {
    let node = open_node(dir).await?;
    let n = node.migrate_legacy_events().await?;
    if n > 0 {
        println!("{n} oude events omgezet naar het log");
    }
    Ok(node)
}

async fn print_status(node: &BabyNode) -> Res<()> {
    let events = node.recent_events(300).await?;
    let now = now_ms();
    for face in button_faces(&derive_status(&events), now) {
        println!("{:7} {:>5}  {}", face.icon, face.elapsed, face.description);
    }
    let i = insights(&events, None, now);
    println!(
        "geslapen: {} min in 6 uur, {} min in 24 uur",
        i.slept_last_6h_ms / 60_000,
        i.slept_last_24h_ms / 60_000
    );
    Ok(())
}

async fn online(node: &BabyNode, name: &str) -> Res<String> {
    let id = p2p::start(node, name).await?;
    eprintln!("node-ID: {id}");
    let n = p2p::sync_now(node).await;
    if n > 0 {
        eprintln!("{n} resources binnengehaald");
    }
    Ok(id)
}

async fn serve(node: &BabyNode) -> Res<()> {
    let mut last = usize::MAX;
    loop {
        let n = node.recent_events(300).await?.len();
        if n != last {
            print_status(node).await?;
            println!("--");
            last = n;
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

#[tokio::main]
async fn main() -> Res<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let dir = args.get(1).map(PathBuf::from).unwrap_or_else(|| usage());
    match args[0].as_str() {
        "init" if args.len() >= 4 => {
            std::fs::create_dir_all(&dir)?;
            let birth = args.get(4).and_then(|s| s.parse().ok());
            let (node, secret) = BabyNode::create_family(&dir.join("db"), &args[2], &args[3], birth).await?;
            save(&dir, &node, Some(&secret))?;
            println!("gezin aangemaakt, drive {}", node.config.drive);
        }
        "serve" => {
            let node = load(&dir).await?;
            online(&node, "babywatch-cli").await?;
            serve(&node).await?;
        }
        "invite" => {
            let node = load(&dir).await?;
            online(&node, "babywatch-cli").await?;
            println!("{}", p2p::invite(&node)?.to_link());
            serve(&node).await?;
        }
        "accept" if args.len() == 4 => {
            std::fs::create_dir_all(&dir)?;
            // Een link, of een bestand met de link erin.
            let raw = std::fs::read_to_string(&args[3]).unwrap_or_else(|_| args[3].clone());
            let invite = Invite::parse(&raw)?;
            let (node, secret) = p2p::accept_invite(&dir.join("db"), &args[2], &invite).await?;
            save(&dir, &node, Some(&secret))?;
            print_status(&node).await?;
        }
        "link" if args.len() == 4 => {
            std::fs::create_dir_all(&dir)?;
            let src = PathBuf::from(&args[2]);
            let config: Config = serde_json::from_str(&std::fs::read_to_string(src.join("babywatch.json"))?)?;
            let secret = std::fs::read_to_string(src.join("secret"))?;
            let mut node = BabyNode::join(&dir.join("db"), secret.trim(), config).await?;
            node.config.peers.clear();
            p2p::start(&node, "babywatch-cli").await?;
            let n = p2p::pair(&mut node, &args[3]).await?;
            save(&dir, &node, Some(secret.trim()))?;
            println!("{n} resources binnengehaald");
            print_status(&node).await?;
        }
        "restore" if args.len() == 3 => {
            std::fs::create_dir_all(&dir)?;
            let secret = std::fs::read_to_string(PathBuf::from(&args[2]).join("secret"))?;
            let node = p2p::restore(&dir.join("db"), secret.trim(), "babywatch-cli").await?;
            save(&dir, &node, Some(secret.trim()))?;
            println!("hersteld, drive {}", node.config.drive);
            print_status(&node).await?;
        }
        #[cfg(feature = "shared-vault-log")]
        command if command.starts_with("vault-") => {
            babywatch_core::vault_cli::run(&open_node(&dir).await?, command, &args[2..]).await?;
        }
        "status" => print_status(&load(&dir).await?).await?,
        "press" if args.len() == 3 => {
            let node = load(&dir).await?;
            let button = match args[2].as_str() {
                "feed" => SmartButton::Feed,
                "sleep" => SmartButton::Sleep,
                "diaper" => SmartButton::Diaper,
                _ => usage(),
            };
            if !node.config.peers.is_empty() {
                online(&node, "babywatch-cli").await?;
            }
            let events = node.recent_events(300).await?;
            let action = press(button, &derive_status(&events), now_ms());
            node.perform(&action).await?;
            println!("{}", serde_json::to_string(&action)?);
            if !node.config.peers.is_empty() {
                // Even online blijven zodat de live-sync het doorgeeft.
                tokio::time::sleep(Duration::from_secs(3)).await;
            }
        }
        _ => usage(),
    }
    // Schrijfwerk van de store loopt deels op de achtergrond: even laten afronden.
    tokio::time::sleep(Duration::from_secs(2)).await;
    Ok(())
}
