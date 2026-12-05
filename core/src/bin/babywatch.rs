//! Kleine CLI om Babywatch op een Atomic Server in te richten en te testen.
//!
//! ```text
//! babywatch setup  <server-url> <parent-subject> <baby-naam> [geboorte-ms]   (secret via BABYWATCH_SECRET)
//! babywatch status <config.json>
//! babywatch press  <config.json> feed|sleep|diaper
//! ```

use babywatch_core::backend::{AtomicBackend, Config};
use babywatch_core::{button_faces, derive_status, insights, press, SmartButton};
use std::time::{SystemTime, UNIX_EPOCH};

fn now_ms() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as i64
}

fn usage() -> ! {
    eprintln!("gebruik: babywatch setup <server-url> <parent> <naam> [geboorte-ms] | status <config.json> | press <config.json> feed|sleep|diaper");
    std::process::exit(2)
}

fn load(path: &str) -> Config {
    let raw = std::fs::read_to_string(path).unwrap_or_else(|e| panic!("kan {path} niet lezen: {e}"));
    serde_json::from_str(&raw).expect("ongeldige config")
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("setup") if args.len() >= 4 => {
            let secret = std::env::var("BABYWATCH_SECRET").map_err(|_| "zet BABYWATCH_SECRET op je agent-secret")?;
            let mut backend = AtomicBackend::connect(Config {
                server_url: args[1].clone(),
                agent_secret: secret,
                baby: String::new(),
                ontology: Default::default(),
            })
            .await?;
            let urls = backend.setup_ontology(&args[2]).await?;
            backend.config.ontology = urls;
            let birth = args.get(4).and_then(|s| s.parse().ok());
            let baby = backend.create_baby(&args[2], &args[3], birth).await?;
            backend.config.baby = baby;
            let mut out = serde_json::to_value(&backend.config)?;
            // De secret hoort in de veilige opslag van elk apparaat, niet in dit bestand.
            out["agent_secret"] = serde_json::Value::String(String::new());
            println!("{}", serde_json::to_string_pretty(&out)?);
        }
        Some("status") if args.len() == 2 => {
            let mut cfg = load(&args[1]);
            if cfg.agent_secret.is_empty() {
                cfg.agent_secret = std::env::var("BABYWATCH_SECRET")?;
            }
            let backend = AtomicBackend::connect(cfg).await?;
            let events = backend.recent_events(200).await?;
            let now = now_ms();
            for face in button_faces(&derive_status(&events), now) {
                println!("{:7} {:>5}  {}", face.icon, face.elapsed, face.description);
            }
            println!("{}", serde_json::to_string_pretty(&insights(&events, None, now))?);
        }
        Some("press") if args.len() == 3 => {
            let mut cfg = load(&args[1]);
            if cfg.agent_secret.is_empty() {
                cfg.agent_secret = std::env::var("BABYWATCH_SECRET")?;
            }
            let button = match args[2].as_str() {
                "feed" => SmartButton::Feed,
                "sleep" => SmartButton::Sleep,
                "diaper" => SmartButton::Diaper,
                _ => usage(),
            };
            let backend = AtomicBackend::connect(cfg).await?;
            let events = backend.recent_events(200).await?;
            let action = press(button, &derive_status(&events), now_ms());
            let created = backend.perform(&action).await?;
            println!("{}", serde_json::to_string_pretty(&action)?);
            if let Some(s) = created {
                println!("opgeslagen als {s}");
            }
        }
        _ => usage(),
    }
    Ok(())
}
