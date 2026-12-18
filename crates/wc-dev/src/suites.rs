//! Cargo targets and the inputs that select them.
use crate::{graph::Set, source};
use anyhow::Result;
use std::path::Path;
pub const SHARED_RANDOM: &str = "crates/wowsim-core/tests/shared/random.rs";
pub const BINARY: &str = "cargo build --locked --bin wow-companion";
pub const LINT: &str = "wc-dev lint";
pub const WORKSPACE: &str = "cargo test --workspace --locked --quiet";
macro_rules! release_test {
    ($package:literal $(, $args:literal)?) => {
        concat!("cargo test --manifest-path crates/", $package, "/Cargo.toml --release --locked --quiet" $(, " ", $args)?)
    };
}
pub const DEV: &str =
    "cargo build --release --locked --manifest-path crates/wc-dev/Cargo.toml --bin wc-dev";
pub const TESTS: &str = release_test!("wc-dev", "--bin wc-dev");
pub const SHIPPING: &str = release_test!("wc-dev", "--test shipping");
pub const CLI: &str = release_test!("wc-dev", "--test cli");
pub const REPOSITORY: &str = release_test!("wc-dev", "--test repository");
pub const NAVIGATION: &str = release_test!("wc-nav", "--test navigation");
pub const NAV: &str = release_test!("wc-nav");
pub const SETUP: &str = "cargo test --manifest-path crates/setup/Cargo.toml --locked --quiet";
pub const TICKETS: &str = release_test!("wc-tickets");
pub const ORCH: &str = release_test!("wc-orch");
pub const WOWSIM_CORE: &str = release_test!("wowsim-core");
pub const GUIDES: &str = release_test!("wowsim-core", "--bin wowsim navigation::");
pub const ADDONS: &str = release_test!("wowsim-core", "--test addons");
pub const MARKET: &str = release_test!("wowsim-core", "--test market");
pub const CHECKLIST: &str =
    release_test!("wowsim-core", "--test checklist --test checklist_growth");
pub const SIM_UI: &str = release_test!(
    "wowsim-core",
    "--bin wowsim -- tests::book:: tests::canvas:: tests::chat::"
);
pub const CLIENT: &str = release_test!(
    "wowsim-core",
    "--bin wowsim -- tests::client:: tests::thirdparty::fidelity:: tests::thirdparty::companion_stack tests::stream::"
);
pub const WORKBENCH: &str =
    release_test!("wowsim-core", "--bin wowsim -- tests::client::workbench::");
pub const AGENT: &str = release_test!("wowsim-core", "--test agent");

pub fn shipped_tools() -> impl Iterator<Item = &'static str> {
    include_str!("../../../packaging/shipped.ps1")
        .split_once("$Tools = @(")
        .expect("missing tools list")
        .1
        .split_once(')')
        .expect("unterminated tools list")
        .0
        .split(',')
        .map(|item| item.trim().strip_prefix('"').and_then(|s| s.strip_suffix('"')).expect("expected a tool path"))
}

pub fn by_area(areas: &Set) -> Vec<&'static str> {
    let mut cargo = Vec::new();
    cargo.extend([WORKSPACE, TESTS, SHIPPING, CLI, REPOSITORY]);
    let all = areas.contains("all");
    let nav = all || areas.contains("nav");
    let navigation = nav || areas.contains("compendium") || areas.contains("motion");
    if nav {
        cargo.push(NAV);
    } else if navigation {
        cargo.push(NAVIGATION);
    }
    if all {
        cargo.extend([SETUP, WOWSIM_CORE, TICKETS, ORCH]);
    } else {
        cargo.push(ADDONS);
        if ["agent", "motion", "nav", "mcp"]
            .iter()
            .any(|a| areas.contains(*a))
        {
            cargo.push(AGENT)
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
/// Select Cargo tests by their source and runtime inputs.
pub fn affected_cargo_suites(changed: &Set) -> Vec<&'static str> {
    if changed.is_empty() {
        return Vec::new();
    }
    let any = |pred: fn(&str) -> bool| changed.iter().any(|p| pred(p.as_str()));
    // Any tracked file can contain a repository reference or be a plant target.
    let mut cargo = vec![REPOSITORY];
    if any(|p| {
        p.starts_with("src/")
            || p.starts_with("tests/")
            || p.starts_with("crates/pad/")
            || p.starts_with("crates/voice/")
            || p.starts_with("crates/settings/")
            || p.starts_with("addon/")
            || p.starts_with("packaging/")
            || p.starts_with("tools/")
            || matches!(
                p,
                SHARED_RANDOM
                    | "crates/wowsim-core/tests/agent/sandbox.lua"
                    | "Cargo.toml"
                    | "Cargo.lock"
                    | "docs/shipping.md"
                    | ".mcp.json"
                    | ".codex/config.toml"
                    | ".agents/plugins/wc/mcp_config.json"
            )
    }) {
        cargo.push(WORKSPACE);
    }
    let shipped_tool = shipped_tools().any(|path| changed.contains(path));
    if shipped_tool
        || any(|p| {
            p.starts_with("crates/wc-dev/")
                || p.starts_with("crates/wc-tickets/")
                || p.starts_with("crates/settings/")
                || p == "packaging/shipped.ps1"
        })
    {
        cargo.push(TESTS);
    }
    if any(|p| {
        p.starts_with("packaging/")
            || p.starts_with("addon/")
            || p.starts_with("src/")
            || p.starts_with("crates/settings/")
            || p.starts_with("crates/pad/")
            || p.starts_with("crates/voice/")
            || p == "crates/wc-dev/tests/shipping.rs"
    }) {
        cargo.push(SHIPPING);
    }
    if any(|p| p.starts_with("crates/wc-dev/") || p.starts_with("crates/wc-tickets/") || p.starts_with("crates/settings/")) {
        cargo.push(CLI);
    }
    // The orchestrator and the dev tools both run on the tickets.
    if any(|p| p.starts_with("crates/wc-tickets/")) {
        cargo.push(TICKETS);
    }
    if any(|p| p.starts_with("crates/wc-orch/") || p.starts_with("crates/wc-tickets/")) {
        cargo.push(ORCH);
    }
    if any(|p| {
        p.starts_with("crates/wc-nav/")
            || p.starts_with("addon/WowCompanion_Nav/")
            || p.starts_with("addon/WowCompanion_Travel/")
            || p.starts_with("addon/WowCompanion_Walk")
            || matches!(
                p,
                "addon/WowCompanion/Background.lua" | "addon/WowCompanion/Startup.lua"
            )
    }) {
        cargo.push(NAV);
    } else if any(|p| {
        p.starts_with("addon/WowCompanion_Pins/")
            || p.starts_with("addon/Harvest_Checklist/")
            || p == "addon/WowCompanion/Nav.lua"
    }) {
        cargo.push(NAVIGATION);
    }
    if any(|p| {
        p.starts_with("crates/setup/")
            || p.starts_with("crates/pad/")
            || p.starts_with("crates/settings/")
    }) {
        cargo.push(SETUP);
    }
    if any(|p| p.starts_with("crates/wowsim-core/") || p.starts_with("addon/")) {
        cargo.push(WOWSIM_CORE);
    } else {
        if any(|p| {
            p.starts_with("tools/channel_traces/")
                || matches!(
                    p,
                    "docs/api-1.60.1-signatures.txt" | "crates/wc-nav/audit_manifest.json"
                )
        }) {
            cargo.push(ADDONS);
        }
        if any(|p| {
            matches!(
                p,
                "tools/data_coverage_allow.txt" | "tools/luagame_ui.lua" | "src/mcp/live/place.lua"
            )
        }) {
            cargo.push(CHECKLIST);
        }
        if any(|p| {
            p.starts_with("src/")
                || p.starts_with("crates/settings/")
                || matches!(
                    p,
                    "crates/wc-nav/src/casc.rs"
                        | "tools/luagame_ui.lua"
                        | "tools/wowsim/probe.lua"
                        | "tools/wowsim/forever_1601_golden.json"
                        | "tools/wowsim/forever_1601_engine_data.json"
                        | "tools/wowsim/xml_helpers.lua"
                        | "tools/wowsim/sim_base.lua"
                        | "tools/wowsim/pre_shared.lua"
                        | "tools/wowsim/shared_core.txt"
                        | "tools/wowsim/shared_templates.txt"
                        | "tools/wowsim/blizzard_ui.lua"
                        | "docs/api-1.60.1-signatures.txt"
                        | "docs/trials/market-search-trial.lua"
                        | "docs/trials/market-search.md"
                        | "docs/ui-taste.json"
                )
        }) {
            cargo.push(CLIENT);
        }
        if shipped_tool || any(|p| {
            p.starts_with("agent/")
                || matches!(
                    p,
                    "src/settings_page.rs"
                        | "src/commands.rs"
                        | "crates/settings/src/lib.rs"
                        | "tools/panel_contract.txt"
                        | "docs/proposals/agent-panel.md"
                        | "docs/ui-style.md"
                        | "tools/luagame_ui.lua"
                        | "docs/api-1.60.1-signatures.txt"
                        | "tools/wowsim/shared_core.txt"
                        | "tools/wowsim/sim_base.lua"
                        | "tools/wowsim/forever_1601_engine_data.json"
                        | "tools/wowsim/xml_helpers.lua"
                        | "tools/wowsim/pre_shared.lua"
                )
        }) {
            cargo.push(AGENT);
        }
        if any(|p| {
            p.starts_with("src/")
                || p.starts_with("agent/")
                || matches!(
                    p,
                    "docs/proposals/ah-trading.md"
                        | "docs/api-1.60.1-signatures.txt"
                        | "tools/luagame_ui.lua"
                )
        }) {
            cargo.push(MARKET);
        }
    }
    cargo
}

pub const PREBUILT: [(&str, &str); 2] = [
    ("WC_WOWSIM_EXE", "crates/wowsim-core/target/release/wowsim.exe"),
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
    let diff = ["--no-optional-locks", "diff", "--no-renames", "--name-only", "-z", &base_rev];
    let outputs = match head {
        Some(head) => vec![git(&[&diff[..], &[head, "--"]].concat())?],
        None => vec![
            git(&[&diff[..], &["--"]].concat())?,
            git(&["--no-optional-locks", "ls-files", "--others", "--exclude-standard", "-z"])?,
        ],
    };
    let mut paths = Set::new();
    for output in outputs {
        paths.extend(output.split_terminator('\0').map(String::from));
    }
    Ok((base_rev, paths))
}
