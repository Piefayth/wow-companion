//! Cargo targets and the inputs that select them.
use crate::{graph::Set, source};
use anyhow::Result;
use std::path::Path;

pub const SHARED_RANDOM: &str = "crates/wowsim-core/tests/shared/random.rs";
pub const BINARY: &str = "cargo build --locked --bin wow-companion";
pub const LINT: &str = "wc-dev lint";

macro_rules! release_test {
    ($package:literal $(, $args:literal)?) => {
        concat!("cargo test --manifest-path crates/", $package, "/Cargo.toml --release --locked --quiet" $(, " ", $args)?)
    };
}

pub const WORKSPACE_BUILD: &str = "cargo test --workspace --locked --quiet --no-run";
pub const DEV: &str =
    "cargo build --release --locked --manifest-path crates/wc-dev/Cargo.toml --bin wc-dev";
pub const DEV_PREFIX: &str = release_test!("wc-dev");
pub const NAV_PREFIX: &str = release_test!("wc-nav");
pub const ORCH_STACK_BUILD: &str =
    "cargo build --release --locked --manifest-path crates/wc-orch/Cargo.toml --bin wc-orch --example stack_test";
pub const WOWSIM_PREFIX: &str = release_test!("wowsim-core");

// A suite's identifier supplies its CLI name. All selectors use the same command as the cache key.
macro_rules! suites {
    ($($name:ident = $cmd:expr;)+) => {
        $(pub const $name: &str = $cmd;)+

        #[derive(Clone, Copy, clap::ValueEnum)]
        #[value(rename_all = "snake_case")]
        #[allow(non_camel_case_types)]
        pub enum Suite { $($name,)+ }

        impl Suite {
            pub fn command(self) -> &'static str {
                match self { $(Self::$name => $name,)+ }
            }
        }
    };
}

suites! {
    WORKSPACE = "cargo test --workspace --locked --quiet";
    WORKSPACE_LINK =
        "cargo test --bin wow-companion --locked --quiet -- stream::channel:: wire:: strip:: settings_page::";
    WORKSPACE_AGENT =
        "cargo test --bin wow-companion --locked --quiet -- channel:: agent::";
    WORKSPACE_MARKET =
        "cargo test --bin wow-companion --locked --quiet -- auctions:: market::";
    WORKSPACE_HARVEST =
        "cargo test --bin wow-companion --locked --quiet -- harvest::";
    WORKSPACE_ITEMS = "cargo test --bin wow-companion --locked --quiet -- items::";
    COMPENDIUM_INT =
        "cargo test --test compendium_characterization --test compendium_presence --locked --quiet";
    MCP_INT = "cargo test --test mcp --locked --quiet";
    TESTS = release_test!("wc-dev", "--bin wc-dev");
    SHIPPING = release_test!("wc-dev", "--test shipping");
    CLI = release_test!("wc-dev", "--test cli");
    REPOSITORY = release_test!("wc-dev", "--test repository");
    NAVIGATION = release_test!("wc-nav", "--test navigation");
    NAV_WALK = release_test!("wc-nav", "--test walk");
    NAV_WALKMAPS = release_test!("wc-nav", "--test walkmaps");
    NAV_APPROACH = release_test!("wc-nav", "--test approach");
    NAV_TRAVEL = release_test!("wc-nav", "--test travel");
    NAV_REST = release_test!(
        "wc-nav",
        "--lib --test navigation --test itineraries --test service_approach --test passages --test terrain --test fieldlap"
    );
    SETUP = "cargo test --manifest-path crates/setup/Cargo.toml --locked --quiet";
    TICKETS = release_test!("wc-tickets");
    ORCH = release_test!("wc-orch");
    // Cargo forbids breakaway. Verify builds this example and runs it directly on a ticket.
    ORCH_STACK = "wc-orch stack-test";
    WOWSIM_UNIT = release_test!("wowsim-core", "--lib --test engine --test lua");
    GUIDES = release_test!("wowsim-core", "--bin wowsim -- navigation::");
    ADDONS = release_test!("wowsim-core", "--test addons");
    MARKET = release_test!("wowsim-core", "--test market");
    MARKET_TOOLS = release_test!("wowsim-core", "--test market -- tools::");
    CHECKLIST =
        release_test!("wowsim-core", "--test checklist --test checklist_growth");
    SIM_UI = release_test!(
        "wowsim-core",
        "--bin wowsim -- tests::book:: tests::canvas:: tests::chat::"
    );
    STREAM = release_test!("wowsim-core", "--bin wowsim -- tests::stream::");
    CLIENT = release_test!(
        "wowsim-core",
        "--bin wowsim -- tests::client:: tests::thirdparty::fidelity:: tests::thirdparty::companion_stack tests::stream::"
    );
    WORKBENCH =
        release_test!("wowsim-core", "--bin wowsim -- tests::client::workbench::");
    WOWSIM_UI = release_test!(
        "wowsim-core",
        "--bin wowsim -- --skip latency:: --skip tests::stream:: --skip tests::thirdparty::"
    );
    THIRDPARTY = release_test!("wowsim-core", "--bin wowsim -- tests::thirdparty::");
    LATENCY = release_test!("wowsim-core", "--bin wowsim -- latency::");
    AGENT = release_test!("wowsim-core", "--test agent");
    AGENT_PERM = release_test!("wowsim-core", "--test agent -- dev_permission");
}

pub const NAV_ALL: [&str; 5] = [NAV_WALK, NAV_WALKMAPS, NAV_APPROACH, NAV_REST, NAV_TRAVEL];

pub const WOWSIM_ADDON_SUITES: [&str; 8] = [
    ADDONS, AGENT, MARKET, CHECKLIST, WOWSIM_UI, THIRDPARTY, STREAM, LATENCY,
];
pub const WOWSIM_ALL: [&str; 9] = [
    WOWSIM_UNIT,
    ADDONS,
    AGENT,
    MARKET,
    CHECKLIST,
    WOWSIM_UI,
    THIRDPARTY,
    STREAM,
    LATENCY,
];

pub fn shipped_tools() -> impl Iterator<Item = &'static str> {
    include_str!("../../../packaging/shipped.ps1")
        .split_once("$Tools = @(")
        .expect("missing tools list")
        .1
        .split_once(')')
        .expect("unterminated tools list")
        .0
        .split(',')
        .map(|item| {
            item.trim()
                .strip_prefix('"')
                .and_then(|s| s.strip_suffix('"'))
                .expect("expected a tool path")
        })
}

pub fn by_area(areas: &Set) -> Vec<&'static str> {
    let mut cargo = Vec::new();
    cargo.extend([WORKSPACE, TESTS, SHIPPING, CLI, REPOSITORY]);
    let all = areas.contains("all");
    let nav = all || areas.contains("nav");
    let navigation = nav || areas.contains("compendium") || areas.contains("motion");
    if nav {
        cargo.extend(NAV_ALL);
    } else if navigation {
        cargo.push(NAVIGATION);
    }
    if all {
        cargo.push(SETUP);
        cargo.extend(WOWSIM_ALL);
        cargo.extend([TICKETS, ORCH, ORCH_STACK]);
    } else {
        cargo.push(ADDONS);
        if ["agent", "motion", "nav", "mcp"]
            .iter()
            .any(|a| areas.contains(*a))
        {
            cargo.push(AGENT);
        }
        if nav {
            cargo.push(GUIDES);
        }
        if areas.iter().any(|area| area != "common") {
            cargo.push(CHECKLIST);
        }
        if areas.contains("agent") || areas.contains("motion") {
            cargo.push(SIM_UI);
            cargo.push(if areas.contains("agent") {
                CLIENT
            } else {
                WORKBENCH
            });
        }
        if ["market", "compendium", "nav", "motion", "mcp"]
            .iter()
            .any(|area| areas.contains(*area))
        {
            cargo.push(MARKET);
        }
    }
    cargo
}

fn push_unique(out: &mut Vec<&'static str>, suite: &'static str) {
    if !out.contains(&suite) {
        out.push(suite);
    }
}

/// Select exact Cargo test targets for the workspace tests that read changed `addon/` files.
fn addon_workspace_suites(changed: &Set, cargo: &mut Vec<&'static str>) {
    let any = |pred: fn(&str) -> bool| changed.iter().any(|p| pred(p.as_str()));
    if any(|p| p == "addon/WowCompanion/Startup.lua" || p.starts_with("addon/WowCompanion_Link/")) {
        push_unique(cargo, WORKSPACE_LINK);
    }
    if any(|p| {
        p.starts_with("addon/WowCompanion_Agent/") || p == "addon/WowCompanion_Panels/Panel.lua"
    }) {
        push_unique(cargo, WORKSPACE_AGENT);
    }
    if any(|p| p.starts_with("addon/WowCompanion_Market/")) {
        push_unique(cargo, WORKSPACE_MARKET);
    }
    if any(|p| p == "addon/Harvest/Model.lua") {
        push_unique(cargo, WORKSPACE_HARVEST);
    }
    if any(|p| {
        p.starts_with("addon/Compendium_Professions/")
            || p.starts_with("addon/Compendium_EGLink/")
            || p == "addon/Harvest_Checklist/Claims.lua"
    }) {
        push_unique(cargo, WORKSPACE_ITEMS);
    }
    if any(|p| {
        p.starts_with("addon/Compendium_")
            || p.starts_with("addon/Harvest_Checklist/")
            || p.starts_with("addon/WowCompanion_Items/")
            || p.starts_with("addon/WowCompanion_Compendium/")
    }) {
        push_unique(cargo, COMPENDIUM_INT);
    }
    if any(|p| p.starts_with("addon/WowCompanion/")) {
        push_unique(cargo, MCP_INT);
    }
}

/// Does any edited `addon/` path hit a target's recorded loaded-file list?
/// A `.toc` edit counts as an edit to every file of that addon.
fn addon_matches(addon_edits: &[&str], loaded: &Set) -> bool {
    addon_edits.iter().any(|&edit| {
        if edit.ends_with(".toc")
            && let Some((dir, _)) = edit.rsplit_once('/')
        {
            let prefix = format!("{dir}/");
            return loaded.iter().any(|f| f.starts_with(&prefix));
        }
        loaded.contains(edit)
    })
}

/// Select exact `wowsim-core` test suites for edits in crates it compiles or `addon/`.
fn wowsim_suites(
    changed: &Set,
    wowsim: &[String],
    cargo: &mut Vec<&'static str>,
    loaded: &impl Fn(&'static str) -> Option<Set>,
) {
    let any = |pred: fn(&str) -> bool| changed.iter().any(|p| pred(p.as_str()));
    let core_rust = changed.iter().any(|p| {
        let p = p.as_str();
        wowsim.iter().any(|c| p.starts_with(c.as_str()))
            && !p.starts_with("crates/wowsim-core/tests/addons/")
            && !p.starts_with("crates/wowsim-core/tests/agent/")
            && !p.starts_with("crates/wowsim-core/tests/market/")
            && !p.starts_with("crates/wowsim-core/tests/checklist/")
            && !p.starts_with("crates/wowsim-core/tests/client/")
            && !p.starts_with("crates/wowsim-core/tests/sim/")
            && !matches!(
                p,
                "crates/wowsim-core/tests/checklist_growth.rs"
                    | "crates/wowsim-core/tests/engine.rs"
                    | "crates/wowsim-core/tests/lua.rs"
            )
    });
    if core_rust {
        for s in WOWSIM_ALL {
            push_unique(cargo, s);
        }
        return;
    }
    let addon_edits: Vec<&str> = changed
        .iter()
        .map(String::as_str)
        .filter(|p| p.starts_with("addon/"))
        .collect();
    if !addon_edits.is_empty() {
        for suite in WOWSIM_ADDON_SUITES {
            if loaded(suite).is_none_or(|files| addon_matches(&addon_edits, &files)) {
                push_unique(cargo, suite);
            }
        }
    }
    if any(|p| p.starts_with("crates/wowsim-core/tests/addons/")) {
        push_unique(cargo, ADDONS);
    }
    if any(|p| p.starts_with("crates/wowsim-core/tests/agent/")) {
        push_unique(cargo, AGENT);
    }
    if any(|p| p.starts_with("crates/wowsim-core/tests/market/")) {
        push_unique(cargo, MARKET);
    }
    if any(|p| {
        p.starts_with("crates/wowsim-core/tests/checklist/")
            || p == "crates/wowsim-core/tests/checklist_growth.rs"
    }) {
        push_unique(cargo, CHECKLIST);
    }
    if any(|p| matches!(p, "crates/wowsim-core/tests/engine.rs" | "crates/wowsim-core/tests/lua.rs"))
    {
        push_unique(cargo, WOWSIM_UNIT);
    }
    if any(|p| {
        p.starts_with("crates/wowsim-core/tests/client/")
            || p.starts_with("crates/wowsim-core/tests/sim/")
    }) {
        for s in [WOWSIM_UI, THIRDPARTY, STREAM, LATENCY] {
            push_unique(cargo, s);
        }
    }
}

/// Select Cargo tests by their source and runtime inputs, using `loaded` for each WoWSim addon
/// target's recorded loaded-file list (`None` means missing or stale, so run that target).
pub fn affected_cargo_suites(
    changed: &Set,
    loaded: impl Fn(&'static str) -> Option<Set>,
) -> Vec<&'static str> {
    if changed.is_empty() {
        return Vec::new();
    }
    let any = |pred: fn(&str) -> bool| changed.iter().any(|p| pred(p.as_str()));
    // A change inside a crate that a package compiles (its manifests' path dependencies).
    let within = |crates: &[String]| changed.iter().any(|p| crates.iter().any(|c| p.starts_with(c.as_str())));
    let (companion, setup, dev, orch, tickets, nav, wowsim) = (
        crate::rust::compiled_by("Cargo.toml"),
        crate::rust::compiled_by("crates/setup/Cargo.toml"),
        crate::rust::compiled_by("crates/wc-dev/Cargo.toml"),
        crate::rust::compiled_by("crates/wc-orch/Cargo.toml"),
        crate::rust::compiled_by("crates/wc-tickets/Cargo.toml"),
        crate::rust::compiled_by("crates/wc-nav/Cargo.toml"),
        crate::rust::compiled_by("crates/wowsim-core/Cargo.toml"),
    );
    // Any tracked file can contain a repository reference or be a plant target.
    let mut cargo = vec![REPOSITORY];
    let full_workspace = within(&companion)
        || any(|p| {
            p.starts_with("src/")
                || p.starts_with("tests/")
                || p.starts_with("packaging/")
                || p.starts_with("tools/")
                || matches!(
                    p,
                    SHARED_RANDOM
                        | "crates/wowsim-core/tests/agent/sandbox.lua"
                        | "crates/wowsim-core/src/bin/storyboard/draft.json"
                        | "Cargo.toml"
                        | "Cargo.lock"
                        | ".mcp.json"
                        | ".codex/config.toml"
                        | ".agents/plugins/wc/mcp_config.json"
                )
        });
    if full_workspace {
        push_unique(&mut cargo, WORKSPACE);
    } else if any(|p| p.starts_with("addon/")) {
        addon_workspace_suites(changed, &mut cargo);
    }
    let shipped_tool = shipped_tools().any(|path| changed.contains(path));
    if shipped_tool || within(&dev) || any(|p| p == "packaging/shipped.ps1") {
        push_unique(&mut cargo, TESTS);
    }
    if within(&companion)
        || any(|p| {
            p.starts_with("packaging/")
                || p.starts_with("addon/")
                || p.starts_with("src/")
                || p == "crates/wc-dev/tests/shipping.rs"
        })
    {
        push_unique(&mut cargo, SHIPPING);
    }
    if within(&dev) {
        push_unique(&mut cargo, CLI);
    }
    if within(&tickets) {
        push_unique(&mut cargo, TICKETS);
    }
    if within(&orch) {
        push_unique(&mut cargo, ORCH);
        push_unique(&mut cargo, ORCH_STACK);
    }
    if within(&nav)
        || any(|p| {
            p.starts_with("addon/WowCompanion_Nav/")
                || p.starts_with("addon/WowCompanion_Travel/")
                || p.starts_with("addon/WowCompanion_Walk")
                || matches!(
                    p,
                    "addon/WowCompanion/Background.lua" | "addon/WowCompanion/Startup.lua"
                )
        })
    {
        for s in NAV_ALL {
            push_unique(&mut cargo, s);
        }
    } else if any(|p| {
        p.starts_with("addon/WowCompanion_Pins/")
            || p.starts_with("addon/Harvest_Checklist/")
            || p == "addon/WowCompanion/Nav.lua"
    }) {
        push_unique(&mut cargo, NAVIGATION);
    }
    if within(&setup) {
        push_unique(&mut cargo, SETUP);
    }
    if within(&wowsim) || any(|p| p.starts_with("addon/")) {
        wowsim_suites(changed, &wowsim, &mut cargo, &loaded);
    }
    if any(|p| {
        p.starts_with("tools/channel_traces/")
            || matches!(
                p,
                "docs/api-1.60.1-signatures.txt" | "crates/wc-nav/audit_manifest.json"
            )
    }) {
        push_unique(&mut cargo, ADDONS);
    }
    if any(|p| {
        matches!(
            p,
            "tools/data_coverage_allow.txt" | "tools/luagame_ui.lua" | "src/mcp/live/place.lua"
        )
    }) {
        push_unique(&mut cargo, CHECKLIST);
    }
    if any(|p| {
        matches!(
            p,
            "tools/luagame_ui.lua"
                | "docs/api-1.60.1-signatures.txt"
                | "docs/trials/market-search-trial.lua"
                | "docs/trials/market-search.md"
                | "docs/ui-taste.json"
        )
    }) {
        push_unique(&mut cargo, CLIENT);
    }
    // Root companion binary edits only affect simulator tests that actually launch wow-companion.exe.
    let companion_code = within(&companion) || any(|p| p.starts_with("src/"));
    if companion_code {
        if !cargo.contains(&CLIENT) {
            push_unique(&mut cargo, STREAM);
        }
        if !cargo.contains(&MARKET) {
            push_unique(&mut cargo, MARKET_TOOLS);
        }
        if !cargo.contains(&AGENT) {
            push_unique(&mut cargo, AGENT_PERM);
        }
    }
    if shipped_tool
        || any(|p| {
            p.starts_with("agent/")
                || matches!(
                    p,
                    "src/settings_page.rs"
                        | "src/commands.rs"
                        | "tools/panel_contract.txt"
                        | "docs/proposals/agent-panel.md"
                        | "docs/ui-style.md"
                        | "tools/luagame_ui.lua"
                        | "docs/api-1.60.1-signatures.txt"
                )
        })
    {
        cargo.retain(|&s| s != AGENT_PERM);
        push_unique(&mut cargo, AGENT);
    }
    if any(|p| {
        p.starts_with("agent/")
            || matches!(
                p,
                "docs/proposals/ah-trading.md"
                    | "docs/api-1.60.1-signatures.txt"
                    | "tools/luagame_ui.lua"
            )
    }) {
        cargo.retain(|&s| s != MARKET_TOOLS);
        push_unique(&mut cargo, MARKET);
    } else if any(|p| p.starts_with("tools/")) && !cargo.contains(&MARKET) {
        // tools::source_ownership scans tools/**/*.py and tools/game.py.
        push_unique(&mut cargo, MARKET_TOOLS);
    }
    cargo
}

pub const WOWSIM_EXE: &str = "crates/wowsim-core/target/release/wowsim.exe";
pub const PREBUILT: [(&str, &str); 2] = [
    ("WC_WOWSIM_EXE", WOWSIM_EXE),
    ("WOW_COMPANION_EXE", "target/debug/wow-companion.exe"),
];

pub const SHARED_BASE: &str = "probe-windows-findings";

/// Resolve the comparison base commit for `--changed` / `--git` / `--base`.
/// Explicit `--base <rev>` uses `merge-base(HEAD, <rev>)` (failing if invalid).
/// Otherwise defaults to `GITHUB_BASE_REF` (CI) or `merge-base(HEAD, probe-windows-findings)`,
/// falling back to `HEAD` only when neither ref exists (e.g. a fresh standalone repo).
pub fn resolve_base(root: &Path, explicit: Option<&str>) -> Result<String> {
    let git = |args: &[&str]| source::git_at(root, args);
    if let Some(rev) = explicit {
        return Ok(
            git(&["--no-optional-locks", "merge-base", "--", "HEAD", rev])?
                .trim()
                .to_owned(),
        );
    }
    if let Ok(gh) = std::env::var("GITHUB_BASE_REF") {
        let gh = gh.trim();
        if !gh.is_empty() {
            return Ok(git(&[
                "--no-optional-locks",
                "merge-base",
                "--",
                "HEAD",
                &format!("origin/{gh}"),
            ])?
            .trim()
            .to_owned());
        }
    }
    for candidate in [
        format!("refs/heads/{SHARED_BASE}"),
        format!("refs/remotes/origin/{SHARED_BASE}"),
    ] {
        if let Ok(out) = git(&[
            "--no-optional-locks",
            "merge-base",
            "--",
            "HEAD",
            &candidate,
        ]) {
            let trimmed = out.trim();
            if !trimmed.is_empty() {
                return Ok(trimmed.to_owned());
            }
        }
    }
    Ok(
        git(&["--no-optional-locks", "rev-parse", "--verify", "HEAD"])?
            .trim()
            .to_owned(),
    )
}

/// The paths changed since `base`: up to the commit `head`, or in the working tree (untracked
/// files included) when there is none.
pub fn changed_paths(root: &Path, base: Option<&str>, head: Option<&str>) -> Result<(String, Set)> {
    let git = |args: &[&str]| source::git_at(root, args);
    let base_rev = resolve_base(root, base)?;
    let diff = [
        "--no-optional-locks",
        "diff",
        "--no-renames",
        "--name-only",
        "-z",
        &base_rev,
    ];
    let outputs = match head {
        Some(head) => vec![git(&[&diff[..], &[head, "--"]].concat())?],
        None => vec![
            git(&[&diff[..], &["--"]].concat())?,
            git(&[
                "--no-optional-locks",
                "ls-files",
                "--others",
                "--exclude-standard",
                "-z",
            ])?,
        ],
    };
    let mut paths = Set::new();
    for output in outputs {
        paths.extend(output.split_terminator('\0').map(String::from));
    }
    Ok((base_rev, paths))
}
