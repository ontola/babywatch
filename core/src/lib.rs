#![recursion_limit = "512"]
//! Babywatch-kern: één bron voor telefoon (Flutter, via flutter_rust_bridge)
//! en horloge (Kotlin, via UniFFI).
//!
//! - [`model`]: events, status en de slimme knoppen. Puur en getest.
//! - [`ontology`]: de `babytracking`-ontologie voor Atomic Data.
//! - [`mapping`]: events naar en van JSON-AD.
//! - [`backend`]: lezen en schrijven via `atomic_lib` (Loro-commits).

pub mod mapping;
pub mod model;
pub mod needs;
pub mod ontology;

#[cfg(feature = "atomic")]
pub mod backend;

#[cfg(feature = "ffi")]
pub mod ffi;

pub use model::*;
pub use needs::{insights, Insights, Need, NeedLevel};

#[cfg(feature = "ffi")]
uniffi::setup_scaffolding!();
