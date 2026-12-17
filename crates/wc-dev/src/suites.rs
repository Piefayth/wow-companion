//! Every Python suite has one owner. Extra memberships are explicit cross-area checks.
use crate::{
    graph::{Graph, Set},
    source,
};
use anyhow::{Result, ensure};
use std::path::Path;

const AREAS: &[(&str, &str, &str)] = &[
    (
        "common",
        "agent_ergonomics api_surface game_data guard inputs load_all luagame repository_paths requirements",
        "",
    ),
    (
        "compendium",
        "book chart checklist checklist_window checkpoint claim_zones combatlog compendium_characterization
        compendium_chart_mouse
        compendium_cow_cache compendium_find_input compendium_foundations
        compendium_layout compendium_models compendium_mouse_commands compendium_mouse_map
        compendium_pad_read compendium_pad_sections compendium_passive_facts compendium_precompute
        compendium_priority_live compendium_providers compendium_quotes compendium_recent
        compendium_row_input compendium_spells compendium_trail compendium_wave3 creature_map
        data_coverage drop_geography eglink_gaps eglink_pack harvest harvest_archive harvest_mode loot lootdata map_look
        map_overlays npc_identity pack_publish places_fusion places_pack
        presence_batch profession_spells record_off sim_places spells_pack terrain_publish",
        "agent_panel combat_window startup_clock items nav window_cross page_chrome npc_guides crown input_latency",
    ),
    (
        "agent",
        "agent_panel agent_usage bar_step combat_window dynamic_tabs export
        channel_replay jobs link_receipts preview preview_lock preview_session providers sandbox saveguard startup_clock
        stream_channel transcript_live triage wowsim_fidelity wowsim_thirdparty",
        "chat_motion controller_mouse_parity mouse_controls tabs page_chrome window_cross
        compendium_providers compendium_quotes input_latency",
    ),
    (
        "nav",
        "approach arrow arrow_display arrow_incidents crown fieldlap nav/itineraries nav/terrain
        nav_corpse nav_stability npc_guides passages plan route service_approach thunder_bluff travel walk walkmaps",
        "nav terrain_publish checklist creature_map compendium_precompute compendium_providers
        errands_route agent_panel input_latency",
    ),
    (
        "market",
        "auction_catalogue auction_counter auction_house auction_plan auction_safety auctions
        bags_evaluate bags_full bags_swap counter_buy_mouse crafts errand_kinds errands_house errands_route
        errands_row_input farm houselog item_asks item_card items mail_places mailbox market_pages
        market_planner market_price market_scan money_words post purchase reads saves scans
        selection_leaves tool_page_waits",
        "chart compendium_quotes compendium_providers presence_batch agent_panel input_parity
        mouse_buttons page_chrome window_cross input_latency",
    ),
    (
        "motion",
        "background bars_layout chat_motion controller_mouse_parity input_latency input_parity lamp_scale motion_core
        mouse_buttons mouse_controls nav offline_ui page_chrome sc_collections simplecontroller tabs
        window_cross window_standalone",
        "agent_panel combat_window transcript_live dynamic_tabs checklist_window
        auction_counter bags_full errands_route mail_places arrow_display",
    ),
    (
        "mcp",
        "",
        "agent_panel link_receipts sandbox export jobs stream_channel compendium_providers
        compendium_precompute presence_batch items harvest combatlog crafts farm market_price
        market_scan auctions scans money_words saves errand_kinds errands_route arrow",
    ),
];

pub const PRIVATE: [(&str, &str); 2] = [
    ("test_arrow_incidents.py", "ArrowIncidents.lua"),
    ("test_fieldlap.py", "FieldLap.lua"),
];

/// Every Python suite that drives `wow-companion.exe` (one owner for both `verify` preparation
/// and `impact` static Rust-crate fallback).
pub const COMPANION_BINARY: &[&str] = &[
    "test_travel.py",
    "test_guard.py",
    "test_fullstack_sim.py",
    "test_items.py",
    "test_presence_batch.py",
    "test_harvest.py",
    "test_map_overlays.py",
    "test_profession_spells.py",
    "test_offline_ui.py",
    "test_input_latency.py",
    "test_ui_design.py",
    "test_window_standalone.py",
    "test_wowsim.py",
    "test_wowsim_e2e.py",
    "test_wowsim_stability.py",
    "test_wowsim_storyboard.py",
    "test_wowsim_fidelity.py",
    "test_wowsim_thirdparty.py",
];

pub fn budget(id: &str) -> u32 {
    match id {
        "test_checklist_window.py" => 325,
        "test_input_latency.py" => 215,
        "test_checklist.py" => 135,
        "test_walkmaps.py" => 22,
        "test_walk.py" | "test_nav_stability.py" => 55,
        "test_arrow.py" => 35,
        "test_auction_counter.py" => 50,
        "test_data_coverage.py" | "test_wowsim_thirdparty.py" | "test_ui_design.py" => 45,
        "test_checkpoint.py" | "test_profession_spells.py" | "test_wowsim.py" | "test_wowsim_fidelity.py" => 20,
        "test_harvest.py"
        | "test_jobs.py"
        | "test_book.py"
        | "test_compendium_cow_cache.py"
        | "test_presence_batch.py" => 15,
        "test_offline_ui.py" => 110,
        "test_wowsim_e2e.py" | "test_wowsim_stability.py" | "test_fullstack_sim.py" => 30,
        "test_wowsim_storyboard.py" => 90,
        _ => 10,
    }
}

const SEEDS: &[(&str, &[&str])] = &[
    (
        "test_book.py test_chart.py test_checklist.py test_market_price.py test_nav.py test_purchase.py test_reads.py",
        &["300", "71346"],
    ),
    ("test_post.py", &["400", "71346"]),
    ("test_checklist_window.py", &["40", "71346"]),
    ("test_checkpoint.py", &["6", "71346"]),
    ("test_saveguard.py", &["71346"]),
];

pub fn seeds(id: &str) -> &'static [&'static str] {
    SEEDS
        .iter()
        .find(|(names, _)| names.split_whitespace().any(|s| s == id))
        .map_or(&[], |(_, args)| args)
}

pub fn discover(root: &Path) -> Result<Vec<String>> {
    let tools = root.join("tools");
    Ok(source::files(&tools, "py")?
        .into_iter()
        .filter(|p| p.file_name().unwrap().to_string_lossy().starts_with("test_"))
        .map(|p| source::slash(p.strip_prefix(&tools).unwrap()))
        .collect())
}

fn suites(names: &str) -> impl Iterator<Item = String> + '_ {
    names.split_whitespace().map(|s| {
        let (prefix, leaf) = s
            .rsplit_once('/')
            .map_or((String::new(), s), |(p, n)| (format!("{p}/"), n));
        format!("{prefix}test_{leaf}.py")
    })
}

pub fn registry(files: &[String]) -> Result<Graph> {
    let mut owned = Set::new();
    let mut areas = Graph::new();
    for &(name, base, extra) in AREAS {
        let group = areas.entry(name.into()).or_default();
        for id in suites(base) {
            ensure!(owned.insert(id.clone()), "duplicate owner: {id}");
            group.insert(id);
        }
        for id in suites(extra) {
            ensure!(group.insert(id.clone()), "duplicate suite {id} in {name}");
        }
    }
    for name in include_str!("../../../tools/companion_boot.txt").split_whitespace() {
        let id = format!("{name}.py");
        ensure!(
            owned.insert(id.clone()) && areas.get_mut("agent").unwrap().insert(id.clone()),
            "duplicate suite {id}"
        );
    }
    let known: Set = files.iter().cloned().collect();
    ensure!(files.len() == known.len(), "duplicate suite");
    ensure!(
        known == owned,
        "missing {:?}, unmapped {:?}",
        &owned - &known,
        &known - &owned
    );
    for id in SEEDS
        .iter()
        .flat_map(|(names, _)| names.split_whitespace())
        .chain(PRIVATE.map(|(id, _)| id))
    {
        ensure!(owned.contains(id), "unknown suite {id}");
    }
    for (name, group) in &areas {
        ensure!(
            group.is_subset(&owned) && (name == "common" || group.is_disjoint(&areas["common"])),
            "invalid suites in {name}"
        );
    }
    Ok(areas)
}

pub const SHARED_BASE: &str = "probe-windows-findings";

/// Resolve the comparison base commit for `--changed` / `--git` / `--base`.
/// Explicit `--base <rev>` uses `merge-base(HEAD, <rev>)` (failing if invalid).
/// Otherwise defaults to `GITHUB_BASE_REF` (CI) or `merge-base(HEAD, probe-windows-findings)`,
/// falling back to `HEAD` only when neither ref exists (e.g. a fresh standalone repo).
pub fn resolve_base(root: &Path, explicit: Option<&str>) -> Result<String> {
    let git = |args: &[&str]| source::git_at(root, args);
    if let Some(rev) = explicit {
        return Ok(git(&["--no-optional-locks", "merge-base", "--", "HEAD", rev])?
            .trim()
            .to_owned());
    }
    if let Ok(gh) = std::env::var("GITHUB_BASE_REF") {
        let gh = gh.trim();
        if !gh.is_empty() {
            return Ok(
                git(&["--no-optional-locks", "merge-base", "--", "HEAD", &format!("origin/{gh}")])?
                    .trim()
                    .to_owned(),
            );
        }
    }
    for candidate in [
        format!("refs/heads/{SHARED_BASE}"),
        format!("refs/remotes/origin/{SHARED_BASE}"),
    ] {
        if let Ok(out) = git(&["--no-optional-locks", "merge-base", "--", "HEAD", &candidate]) {
            let trimmed = out.trim();
            if !trimmed.is_empty() {
                return Ok(trimmed.to_owned());
            }
        }
    }
    Ok(git(&["--no-optional-locks", "rev-parse", "--verify", "HEAD"])?
        .trim()
        .to_owned())
}

pub fn changed_paths(root: &Path, base: Option<&str>) -> Result<(String, Set)> {
    let git = |args: &[&str]| source::git_at(root, args);
    let base_rev = resolve_base(root, base)?;
    let mut paths = Set::new();
    for output in [
        git(&[
            "--no-optional-locks",
            "diff",
            "--no-renames",
            "--name-only",
            "-z",
            &base_rev,
            "--",
        ])?,
        git(&[
            "--no-optional-locks",
            "ls-files",
            "--others",
            "--exclude-standard",
            "-z",
        ])?,
    ] {
        paths.extend(output.split_terminator('\0').map(String::from));
    }
    Ok((base_rev, paths))
}
