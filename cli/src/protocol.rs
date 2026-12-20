//! Protocol types for the JSON RPC protocol with the Elixir engine.
//!
//! Response types are deserialized by `Engine::call` and passed to display
//! or command handlers. `Request` models every outbound command; command
//! handlers build a variant instead of hand-rolling a `json!({"command": ...})`
//! literal, so each command name and its field names live in one file,
//! `request.rs`. Response types are grouped by what they describe, as
//! `display` is; all are re-exported here.

mod characters;
mod choices;
mod inventory;
mod request;
mod resources;
mod roll;
mod systems;

pub(crate) use characters::*;
pub(crate) use choices::*;
pub(crate) use inventory::*;
pub(crate) use request::*;
pub(crate) use resources::*;
pub(crate) use roll::*;
pub(crate) use systems::*;
