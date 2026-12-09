//! Loopback control plane and object store for exercising the native HTTP
//! client. The production grant, quota and account checks live in atomic-saas.
use serde_json::{json, Value};
use std::{path::Path, sync::Arc, thread};
use tiny_http::{Header, Response, Server};

pub struct RelayFixture {
    pub base: String,
    server: Arc<Server>,
    worker: Option<thread::JoinHandle<usize>>,
}

impl RelayFixture {
    pub fn start(dir: &Path) -> Self {
        let server = Arc::new(Server::http("127.0.0.1:0").unwrap());
        let (origin, drive) = if let Some(run) = std::env::var_os("BABYWATCH_PROVIDER_FIXTURE") {
            let run = Path::new(&run);
            std::fs::write(
                run.join("backend-port"),
                server.server_addr().to_ip().unwrap().port().to_string(),
            )
            .unwrap();
            (
                std::fs::read_to_string(run.join("origin")).unwrap(),
                "0".repeat(64),
            )
        } else {
            (
                format!("http://{}", server.server_addr()),
                "test".to_owned(),
            )
        };
        let prefix = format!("/api/cloud-vault/{drive}/shared/");
        let base = format!("{origin}{prefix}");
        let grant = std::fs::read(dir.join("grant")).unwrap();
        let serving = server.clone();
        let worker = thread::spawn(move || {
            let mut descriptor = Value::Null;
            let mut ciphertext = Vec::new();
            let mut published = false;
            let mut uploads = 0;
            let id = "00000000-0000-4000-8000-000000000001";
            for mut req in serving.incoming_requests() {
                let token = req
                    .headers()
                    .iter()
                    .find(|h| h.field.equiv("Authorization"))
                    .map(|h| h.value.to_string());
                let path = req.url().trim_start_matches(&prefix).to_string();
                let verb = req.method().as_str().to_string();
                let (code, bytes) = if path == "/object" {
                    assert!(token.is_none(), "account token sent to object store");
                    if verb == "PUT" {
                        ciphertext.clear();
                        req.as_reader().read_to_end(&mut ciphertext).unwrap();
                        uploads += 1;
                        (200, vec![])
                    } else {
                        (200, ciphertext.clone())
                    }
                } else if !matches!(token.as_deref(), Some("Bearer writer" | "Bearer reader")) {
                    (403, vec![])
                } else if verb == "GET" && path == "grant" {
                    (200, grant.clone())
                } else if path == "uploads" && token.as_deref() == Some("Bearer writer") {
                    let request: Value = serde_json::from_reader(req.as_reader()).unwrap();
                    descriptor = request["signature"].clone();
                    let ticket = json!({"object_id":id,"sequence":if published {Some(1)} else {None},
                        "url":format!("{origin}/object"),"headers":[]});
                    (200, serde_json::to_vec(&ticket).unwrap())
                } else if path == format!("uploads/{id}")
                    && token.as_deref() == Some("Bearer writer")
                {
                    assert!(!ciphertext.is_empty());
                    published = true;
                    (200, b"1".to_vec())
                } else if verb == "GET" && path.starts_with("next?") {
                    let entry = (published && path.ends_with("after=0")).then(|| json!({
                        "entry":{"signature":descriptor,"sequence":1},"url":format!("{origin}/object")}));
                    (200, serde_json::to_vec(&entry).unwrap())
                } else {
                    (403, vec![])
                };
                req.respond(
                    Response::from_data(bytes)
                        .with_status_code(code)
                        .with_header(
                            Header::from_bytes("Content-Type", "application/json").unwrap(),
                        ),
                )
                .unwrap();
            }
            uploads
        });
        Self {
            base,
            server,
            worker: Some(worker),
        }
    }

    pub fn finish(mut self) -> usize {
        self.server.unblock();
        self.worker.take().unwrap().join().unwrap()
    }
}
