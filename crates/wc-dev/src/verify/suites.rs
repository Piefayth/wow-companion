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

pub fn budget(id: &str) -> u32 {
    match id {
        "test_checklist_window.py" => 325,
        "test_input_latency.py" | "test_input_latency.py --prove-restore" => 215,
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
    for name in include_str!("../../../../tools/companion_boot.txt").split_whitespace() {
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

pub fn changed(paths: &Set, areas: &Graph) -> Set {
    let mut selected = Set::new();
    for path in paths {
        let path = path.replace('\\', "/");
        let (root, tail) = path.split_once('/').unwrap_or((&path, ""));
        let (dir, file) = tail.split_once('/').unwrap_or((tail, ""));
        let names = match root {
            "tools" => match dir {
                "nav" => "nav compendium",
                "wowsim" => match file {
                    "compendium.py" => "compendium",
                    "market.py" => "market mcp motion",
                    "window.py" => "agent mcp motion",
                    _ => "agent mcp market motion compendium",
                },
                _ if tail.ends_with(".py")
                    && Path::new(tail)
                        .file_name()
                        .unwrap()
                        .to_string_lossy()
                        .starts_with("test_") =>
                {
                    let members = areas
                        .iter()
                        .filter(|(a, ids)| *a != "common" && ids.contains(tail))
                        .map(|(a, _)| a.clone())
                        .collect::<Set>();
                    if members.is_empty() {
                        return Set::from(["all".into()]);
                    }
                    selected.extend(members);
                    continue;
                }
                "data" => "compendium market mcp nav",
                "art" => "motion",
                _ => match tail {
                    "harvest.py" | "combatlog.py" => "compendium market mcp nav",
                    _ if file.is_empty() && tail.starts_with("places_") && tail.ends_with(".py") => {
                        "compendium market mcp nav"
                    }
                    "spells_pack.py" | "pack_publish.py" => "compendium",
                    "panel_contract.txt" | "preview.py" | "agent_usage.py" | "shot.ps1" => "agent mcp",
                    "harness_arrow.py"
                    | "harness_walk.py"
                    | "arrow_follow.py"
                    | "plan_replay.py"
                    | "audit_npc_guides.py"
                    | "audit_service_approach.py" => "nav",
                    "item_availability.py" => "market mcp compendium",
                    "market.py"
                    | "auctions.py"
                    | "auction_catalogue.py"
                    | "scan_math.py"
                    | "scans.py"
                    | "farm.py"
                    | "crafts.py"
                    | "recipes.py"
                    | "plan.py"
                    | "journal.py"
                    | "saves.py" => "market mcp",
                    "window_cross.py" => "motion",
                    _ => "all",
                },
            },
            "addon" => match dir {
                d if d.starts_with("Harvest") || d.starts_with("WowCompanion_Walk") => "compendium nav",
                "Compendium_Professions" => "compendium market mcp motion",
                d if d.starts_with("Compendium_") => "compendium nav market mcp",
                d if d.starts_with("SimpleController") => "motion",
                "WowCompanion"
                    if matches!(
                        file,
                        "Motion.lua"
                            | "Nav.lua"
                            | "Row.lua"
                            | "PageChrome.lua"
                            | "ScrollBar.lua"
                            | "Style.lua"
                            | "StyleControls.lua"
                            | "StyleList.lua"
                            | "StyleSummary.lua"
                            | "StyleTip.lua"
                            | "Tap.lua"
                    ) =>
                {
                    "motion compendium agent market"
                }
                "WowCompanion_Loot" => "compendium",
                "WowCompanion_Compendium" => "compendium motion nav",
                "WowCompanion_Panels" => "agent mcp motion",
                "WowCompanion_Settings" => "agent mcp motion compendium market nav",
                "WowCompanion_ToolPage" => "market mcp motion nav",
                "WowCompanion_Window" => "agent mcp motion compendium market",
                "WowCompanion_Agent" => "agent mcp motion",
                "WowCompanion_Link" | "WowCompanion_Mailbox" => "agent mcp",
                "WowCompanion_Nav" | "WowCompanion_Pins" => "nav",
                "WowCompanion_Travel" => "nav market",
                "WowCompanion_Market" => "market mcp",
                "WowCompanion_Bags" => "market mcp motion",
                "WowCompanion_Counter" => "market mcp motion",
                "WowCompanion_Errands" => "market mcp motion nav",
                "WowCompanion_Items" => "market mcp compendium",
                _ => "all",
            },
            "agent" | "tests" => "agent mcp",
            "src" => match tail {
                "mcp/live.rs" => "agent mcp nav market",
                _ if tail.starts_with("mcp/live/") => "agent mcp nav market",
                "mcp/python.rs" => "agent mcp market compendium",
                "compendium.rs" => "agent mcp compendium",
                _ if tail == "items.rs" || tail.starts_with("items/") => "agent mcp market compendium nav motion",
                _ if matches!(dir, "mcp" | "agent" | "stream" | "agent.rs" | "context.rs" | "mcp.rs") => "agent mcp",
                _ => "all",
            },
            _ => "all",
        };
        if names == "all" {
            return Set::from(["all".into()]);
        }
        selected.extend(names.split_whitespace().map(String::from));
    }
    selected
}

pub fn changed_paths(root: &Path, base: Option<&str>) -> Result<Set> {
    let git = |args: &[&str]| source::git_at(root, args);
    let head = match base {
        Some(base) => git(&["merge-base", "--", "HEAD", base])?,
        None => "HEAD".into(),
    };
    let mut paths = Set::new();
    for output in [
        git(&[
            "diff",
            "--no-renames",
            "--name-only",
            "-z",
            "--cached",
            head.trim(),
            "--",
        ])?,
        git(&["diff", "--no-renames", "--name-only", "-z", "--"])?,
        git(&["ls-files", "--others", "--exclude-standard", "-z"])?,
    ] {
        paths.extend(output.split_terminator('\0').map(String::from));
    }
    Ok(paths)
}
