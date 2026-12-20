//! Verification commands, selection rules and declared pass inputs.
use crate::{graph::Set, source};
use anyhow::Result;
use std::path::Path;

pub const BINARY: &str = "cargo build --locked --bin wow-companion";
pub const LINT: &str = "wc-dev lint";

macro_rules! release_test {
    ($package:literal $(, $args:literal)?) => {
        concat!("cargo test --manifest-path crates/", $package, "/Cargo.toml --release --locked --quiet" $(, " ", $args)?)
    };
}

pub const WORKSPACE_BUILD: &str = "cargo test --workspace --locked --quiet --no-run";
pub const DEV_PREFIX: &str = release_test!("wc-dev");
pub const NAV_PREFIX: &str = release_test!("wc-nav");
pub const ORCH_STACK_BUILD: &str =
    "cargo build --release --locked --manifest-path crates/wc-orch/Cargo.toml --bin wc-orch --example stack_test";
pub const WOWSIM_PREFIX: &str = release_test!("wowsim-core");

// Cargo's build.*, profile.<name>.* and target.<tuple>.* apply across suites.
fn build_input(key: &str) -> bool {
    key.starts_with("CARGO_BUILD_")
        || key.starts_with("CARGO_PROFILE_")
        || key.strip_prefix("CARGO_TARGET_").is_some_and(|target| target.contains('_'))
        || matches!(
            key,
            "CARGO_INCREMENTAL" | "CARGO_ENCODED_RUSTFLAGS" | "CARGO_ENCODED_RUSTDOCFLAGS"
            | "RUSTC" | "RUSTC_WRAPPER" | "RUSTC_WORKSPACE_WRAPPER" | "RUSTC_BOOTSTRAP"
            | "RUSTDOC" | "RUSTFLAGS" | "RUSTDOCFLAGS" | "RUST_TARGET_PATH" | "RUSTUP_TOOLCHAIN"
        )
}

const VERSION: &[&str] = &["WOW_COMPANION_VERSION"];
const DATA: &[&str] = &["LOCALAPPDATA", wow_companion_settings::DATA_DIR];
const SLOT: &[&str] = &[wow_companion_settings::AGENT_SLOT];
const LAUNCH: &[&str] = &["WOW_COMPANION_LAUNCH"];
const ENGINE: &[&str] = &["WC_OWN_COMPANION"];
const CHANNEL: &[&str] = &["WC_HARNESS_SEEDS", "WC_HARNESS_WRITE_TRACES", "WC_HARNESS_TRACE"];
const CATALOG: &[&str] = &["WC_WRITE_CATALOG"];
const COMPENDIUM: &[&str] = &["WC_PRESENCE_AUDIT", "WC_RECORD_GOLDEN"];
const MARKET_TIME: &[&str] = &["WC_MARKET_AS_OF"];
const COMPANION_EXE: &str = "WOW_COMPANION_EXE";
const COMPANION: &[&str] = &[COMPANION_EXE];
const COVERAGE: &[&str] = &[
    "WC_COVERAGE", "WC_COVERAGE_SOURCE", "WC_COVERAGE_PROBES", "WC_COVERAGE_SIZE", "WC_COVERAGE_ROOT",
];
const WORKBENCH_ENV: &[&str] = &["WOWSIM_ADDONS", "WC_UI_THINK_DIR"];

macro_rules! suites {
    ($($name:ident = $cmd:expr => [$($inputs:expr),*];)+) => {
        $(pub const $name: &str = $cmd;)+

        pub fn environment(command: &str) -> Option<impl Fn(&str) -> bool> {
            let groups: &'static [&[&str]] = match command {
                $($name => &[$($inputs,)*],)+
                _ => return None,
            };
            Some(move |key: &str| build_input(key) || groups.iter().any(|group| group.contains(&key)))
        }

        #[derive(Clone, Copy, clap::ValueEnum)]
        #[value(rename_all = "snake_case")]
        #[allow(non_camel_case_types)]
        pub enum Suite { $($name,)+ }

        pub fn label(command: &str) -> String {
            match command {
                $($name => stringify!($name).to_ascii_lowercase(),)+
                _ => panic!("unknown suite {command}"),
            }
        }

        impl Suite {
            pub fn command(self) -> &'static str {
                match self { $(Self::$name => $name,)+ }
            }
        }
    };
}

suites! {
    WORKSPACE = "cargo test --workspace --locked --quiet"
        => [VERSION, DATA, SLOT, LAUNCH, ENGINE, CHANNEL, CATALOG, COMPENDIUM, MARKET_TIME, COMPANION,
            &["WC_ARCHIVE_PROFILE", "WC_TEST_PERMISSION", "WC_TEST_WATCHER_LOCK_CHILD",
              "WC_TEST_MODULES_REGENERATE_CHILD", "WOW_COMPANION_ROUND"]];
    WORKSPACE_LINK =
        "cargo test --bin wow-companion --locked --quiet -- stream::channel:: wire:: strip:: settings_page::"
        => [VERSION, DATA, SLOT, LAUNCH, CATALOG, MARKET_TIME];
    WORKSPACE_AGENT =
        "cargo test --bin wow-companion --locked --quiet -- channel:: agent::"
        => [VERSION, DATA, SLOT, ENGINE, CHANNEL];
    WORKSPACE_MARKET =
        "cargo test --bin wow-companion --locked --quiet -- auctions:: market::" => [VERSION, DATA, MARKET_TIME];
    WORKSPACE_HARVEST =
        "cargo test --bin wow-companion --locked --quiet -- harvest::" => [VERSION, DATA];
    WORKSPACE_ITEMS = "cargo test --bin wow-companion --locked --quiet -- items::" => [VERSION, DATA];
    COMPENDIUM_INT =
        "cargo test --test compendium_characterization --test compendium_presence --locked --quiet"
        => [VERSION, DATA, COMPENDIUM];
    MCP_INT = "cargo test --test mcp --locked --quiet" => [VERSION, DATA, SLOT];
    DEV_UNIT = release_test!("wc-dev", "--bin wc-dev") => [VERSION, &["GITHUB_BASE_REF"]];
    SHIPPING = release_test!("wc-dev", "--test shipping") => [VERSION];
    CLI = release_test!("wc-dev", "--test cli") => [VERSION, DATA, &["WC_MEMORY_PROBE"]];
    // Travel reads external flight data and runs uncached.
    NAV_CORE = release_test!("wc-nav", "--lib --test nav -- --skip travel::") => [VERSION, DATA];
    NAV_TRAVEL = release_test!("wc-nav", "--test nav -- travel::") => [VERSION, DATA];
    NAVIGATION = release_test!("wc-nav", "--test nav -- navigation::") => [VERSION];
    SETUP = "cargo test --manifest-path crates/setup/Cargo.toml --locked --quiet"
        => [VERSION, DATA, &["PROGRAMDATA"]];
    TICKETS = release_test!("wc-tickets") => [];
    ORCH = release_test!("wc-orch") => [VERSION];
    // Cargo forbids breakaway. Verify builds this example and runs it directly on a ticket.
    ORCH_STACK = "wc-orch stack-test" => [VERSION];
    WOWSIM_UNIT = release_test!("wowsim-core", "--lib --test engine --test lua") => [VERSION, DATA, COVERAGE];
    GUIDES = release_test!("wowsim-core", "--bin wowsim -- navigation::")
        => [VERSION, DATA, COVERAGE, &["FOLLOW_PATH"]];
    ADDONS = release_test!("wowsim-core", "--test addons")
        => [VERSION, DATA, COVERAGE,
            &["WC_FIELDLAP_POSES", "WC_REPLAY_TRACES", "WC_REPLAY_SEEDS", "WOWSIM_RELOAD_CHECKOUT"]];
    MARKET = release_test!("wowsim-core", "--test market") => [VERSION, DATA, COVERAGE, COMPANION, MARKET_TIME];
    MARKET_TOOLS = release_test!("wowsim-core", "--test market -- tools::") => [VERSION, COMPANION, MARKET_TIME];
    CHECKLIST =
        release_test!("wowsim-core", "--test checklist --test checklist_growth")
        => [VERSION, DATA, COVERAGE, &["WC_COVERAGE_TABLE", "SYSTEMDRIVE"]];
    SIM_UI = release_test!(
        "wowsim-core",
        "--bin wowsim -- tests::book:: tests::canvas:: tests::chat::"
    ) => [VERSION, DATA, COVERAGE];
    STREAM = release_test!("wowsim-core", "--bin wowsim -- tests::stream::")
        => [VERSION, DATA, COVERAGE, COMPANION];
    CLIENT = release_test!(
        "wowsim-core",
        "--bin wowsim -- tests::client:: tests::thirdparty::fidelity:: tests::thirdparty::companion_stack tests::stream::"
    ) => [VERSION, DATA, COVERAGE, COMPANION, WORKBENCH_ENV];
    WORKBENCH =
        release_test!("wowsim-core", "--bin wowsim -- tests::client::workbench::")
        => [VERSION, DATA, COVERAGE, WORKBENCH_ENV];
    WOWSIM_UI = release_test!(
        "wowsim-core",
        "--bin wowsim -- --skip latency:: --skip tests::stream:: --skip tests::thirdparty::"
    ) => [VERSION, DATA, COVERAGE, WORKBENCH_ENV, &["FOLLOW_PATH"]];
    THIRDPARTY = release_test!("wowsim-core", "--bin wowsim -- tests::thirdparty::") => [VERSION, DATA, COVERAGE];
    LATENCY = release_test!("wowsim-core", "--bin wowsim -- latency::")
        => [VERSION, DATA, COVERAGE, &["WOWSIM_ADDONS", "WOWSIM_RELOCATED_TEST"]];
    AGENT = release_test!("wowsim-core", "--test agent")
        => [VERSION, DATA, COVERAGE, COMPANION, &["WC_PREVIEW_TEST_LOCK"]];
    AGENT_PERM = release_test!("wowsim-core", "--test agent -- dev_permission")
        => [VERSION, DATA, COVERAGE, COMPANION];
}

pub const NAV_ALL: [&str; 2] = [NAV_CORE, NAV_TRAVEL];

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
    shipped_list("$Tools = @(")
}

pub fn shipped_docs() -> impl Iterator<Item = &'static str> {
    shipped_list("$Docs = @(")
}

fn shipped_list(start: &str) -> impl Iterator<Item = &'static str> {
    include_str!("../../../packaging/shipped.ps1")
        .split_once(start)
        .expect("missing shipping list")
        .1
        .split_once(')')
        .expect("unterminated shipping list")
        .0
        .split(',')
        .map(|item| {
            item.trim()
                .strip_prefix('"')
                .and_then(|s| s.strip_suffix('"'))
                .expect("expected a shipped path")
        })
}

pub fn by_area(areas: &Set) -> Vec<&'static str> {
    let mut cargo = vec![LINT, WORKSPACE, DEV_UNIT, SHIPPING, CLI];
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

pub const WOWSIM_EXE: &str = "crates/wowsim-core/target/release/wowsim.exe";
pub const COMPANION_PATH: &str = "target/debug/wow-companion.exe";
pub const PREBUILT: [(&str, &str); 2] = [
    ("WC_WOWSIM_EXE", WOWSIM_EXE),
    (COMPANION_EXE, COMPANION_PATH),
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
