//! Display helpers — functions that format and print engine responses to stdout.
//!
//! Also provides `page_output` for piping long content through the system pager.
//! Grouped by what they show, as `commands` is by what it runs.

mod applied;
mod characters;
mod inventory;
mod pager;
mod resources;
mod roll;
mod systems;

pub(crate) use applied::format_applied;
pub(crate) use characters::{
    format_character, format_character_lists, print_character, print_characters_list,
    print_pending_choices, print_spells,
};
pub(crate) use inventory::print_inventory_response;
pub(crate) use pager::page_output;
pub(crate) use resources::{
    format_action_result, format_actions, format_changes, format_resources,
};
pub(crate) use roll::format_roll;
pub(crate) use systems::{format_concept_detail, print_concepts_list, print_system_info};
