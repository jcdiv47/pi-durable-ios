//! The app's Rust, an nshm of its own (`nsh.json` `"dependencies"`): what the
//! TSX imports from `pi-native`. Declarations are generated into
//! `.nsh/types/pi-native.d.ts`.

use nsh_core::prelude::*;

mod secrets;
mod sqlite;

pub use secrets::Secrets;
pub use sqlite::Database;

/// What the nshm exports to TSX, imported from `pi-native`.
#[native_module("pi-native")]
fn native(registry: &mut Registry) {
    registry.class::<Database>().module::<Secrets>();
}
