#![recursion_limit = "512"]
//! Babywatch-kern: één bron voor telefoon (Flutter, via flutter_rust_bridge)
//! en horloge (Kotlin, via UniFFI).
//!
//! - [`model`]: events, status en de slimme knoppen. Puur en getest.
//! - [`ontology`]: de `babytracking`-ontologie voor Atomic Data.
//! - [`mapping`]: events naar en van JSON-AD.
//! - [`family`]: gezinsconfig en uitnodiging, en de config terugvinden in een drive.
//! - [`backend`]: lokale Atomic-store per apparaat, peer-to-peer sync via Iroh.

pub mod family;
pub mod mapping;
pub mod model;
pub mod needs;
pub mod ontology;

#[cfg(feature = "atomic")]
pub mod backend;

#[cfg(feature = "ffi")]
pub mod ffi;
#[cfg(feature = "ffi")]
pub mod ffi_stream;

pub use model::*;
pub use needs::{insights, Insights, Need, NeedLevel};

#[cfg(feature = "ffi")]
uniffi::setup_scaffolding!();

#[cfg(feature = "shared-vault-log")]
pub mod vault_cli;
