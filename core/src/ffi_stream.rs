//! App-stroom naar een ander toestel van het gezin, voor het horloge: zo
//! luistert het zelf mee met een babyfoon, zonder de telefoon ertussen.
//! Dezelfde verbinding als `node.apps.dial` in de telefoon-app
//! (atomic_lib::sync::app_stream): berichten over een betrouwbare stroom,
//! geluid als datagrammen.

use atomic_kotlin::AtomicNode;
use atomic_lib::sync::app_stream::{self, AppConnection};
use std::sync::Arc;

use crate::ffi::WatchError;

fn fail(e: impl ToString) -> WatchError {
    WatchError::Failed { msg: e.to_string() }
}

#[derive(uniffi::Object)]
pub struct AppLink {
    inner: AppConnection,
}

#[uniffi::export(async_runtime = "tokio")]
impl AppLink {
    /// Belt `node_id` op `channel` (bv. `babywatch/monitor/1`), als de agent
    /// van dit horloge, voor de actieve drive. Iroh moet al draaien
    /// (`start_peer`).
    #[uniffi::constructor]
    pub async fn dial(
        node: Arc<AtomicNode>,
        node_id: String,
        channel: String,
    ) -> Result<Arc<Self>, WatchError> {
        let drive = node.active_drive().ok_or_else(|| fail("Geen gezin gekozen"))?;
        let inner = app_stream::dial(node.db(), &node_id, &drive, &channel)
            .await
            .map_err(fail)?;
        Ok(Arc::new(Self { inner }))
    }

    pub async fn send_message(&self, data: Vec<u8>) -> Result<(), WatchError> {
        self.inner.send_message(&data).await.map_err(fail)
    }

    /// Volgende bericht; `None` als de andere kant de stroom sloot.
    pub async fn next_message(&self) -> Result<Option<Vec<u8>>, WatchError> {
        self.inner.recv_message().await.map_err(fail)
    }

    /// Volgende datagram; een fout als de verbinding weg is.
    pub async fn next_datagram(&self) -> Result<Vec<u8>, WatchError> {
        self.inner.read_datagram().await.map_err(fail)
    }

    /// Verbinding verbreken; `close` is in Kotlin al het vrijgeven van het object.
    pub fn hang_up(&self) {
        self.inner.close();
    }
}
