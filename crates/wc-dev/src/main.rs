//! Contained developer commands, verification, Lua checks and repository graphs. Run from the checkout root.

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

macro_rules! re {
    ($pattern:literal) => {{
        static RE: std::sync::LazyLock<regex::Regex> =
            std::sync::LazyLock::new(|| regex::Regex::new($pattern).unwrap());
        &*RE
    }};
}
mod addons;
mod api;
mod bindings;
#[cfg(test)]
#[path = "../build-cache/tests.rs"]
mod build_cache;
mod clock;
mod contain;
mod coverage;
mod fresh;
mod globals;
mod graph;
mod impact;
mod job;
mod lexer;
mod lua;
mod memo;
mod guard_hook;
mod install;
mod plant;
mod privacy;
mod python;
mod repository;
mod rules;
mod rust;
mod scan;
mod seams;
mod shipping;
mod sim_gaps;
mod source;
#[path = "../../wowsim-core/src/record/evidence.rs"]
mod evidence;
mod suites;
mod ui;
mod verify;

use addons::{Addons, Sources};
use anyhow::Result;
use graph::{Graph, Set, join};
use rayon::prelude::*;
use std::{path::Path, process::ExitCode};

fn word(c: char) -> bool {
    c == '_' || c.is_alphanumeric()
}

struct Index {
    addons: Addons,
    rust: Graph,
    errors: Set,
    tools: python::Tools,
}

impl Index {
    fn check(&self, graph: bool, bus: bool, lua: Set) -> Result<bool> {
        let found = &(&lua | &self.errors) | &self.tools.violations;
        if graph {
            for (label, g) in [
                ("addons", &self.addons.graph),
                ("rust", &self.rust),
                ("tools", &self.tools.graph),
            ] {
                println!("== {label}");
                for (k, v) in g {
                    if !v.is_empty() {
                        println!("  {k} -> {}", join(v, ", "));
                    }
                }
            }
        }
        if bus {
            self.addons.bus()
        }
        ratchet(
            "deps",
            &found,
            &format!(
                " ({} addons, {} rust, {} tools)",
                lua.len(),
                self.errors.len(),
                self.tools.violations.len()
            ),
        )
    }
}

fn ratchet(label: &str, found: &Set, detail: &str) -> Result<bool> {
    let file = format!("tools/{label}_known.txt");
    let path = Path::new(&file);
    let mut known = Set::new();
    if path.exists() {
        known.extend(
            source::read(path)?
                .lines()
                .map(|s| s.split('#').next().unwrap().trim())
                .filter(|s| !s.is_empty())
                .map(String::from),
        );
    }

    println!(
        "{label}: {} known violations{detail}, {} new, {} fixed but still listed",
        found.len(),
        found.difference(&known).count(),
        known.difference(found).count()
    );
    for s in found.difference(&known) {
        println!("  NEW   {s}");
    }
    for s in known.difference(found) {
        println!("  GONE  {s}   (delete its line in {file})");
    }
    Ok(*found == known)
}

#[derive(clap::Parser)]
#[command(name = "wc-dev", about = "Run contained commands and check the repository")]
enum Command {
    /// Run a program on one CPU ticket, below normal priority, with memory limits; stopped once it
    /// has held the ticket past the hold limit. Print job accounting to stderr.
    Queue(contain::Run),
    /// Run Cargo builds and programs on CPU tickets with the shared compile cache. Use verify for tests.
    Cargo {
        #[arg(trailing_var_arg = true, allow_hyphen_values = true)]
        args: Vec<String>,
    },
    /// Build the player's companion, target/companion/wow-companion.exe, for this PC's speech backend (settings' engine). Takes Cargo build options other than features and profiles.
    Companion {
        #[arg(trailing_var_arg = true, allow_hyphen_values = true)]
        args: Vec<String>,
    },
    /// Serve the checkout's developer MCP from a private copy of the debug build.
    McpDev,
    /// Plan or run verification suites.
    Verify(verify::Options),
    /// Prove a test catches a fault: run it on an overlay of this checkout with the patch applied (exit 0 when it fails). The checkout is never written.
    Plant(plant::Plant),
    /// On-demand addon line and behaviour coverage. Never part of verification.
    Coverage {
        #[command(subcommand)]
        action: coverage::Action,
    },
    /// Compile files under Lua 5.1 without executing them.
    Luacheck { paths: Vec<String> },
    /// Enforce the game-code rules, or run their positive control.
    Luarules {
        #[arg(long, conflicts_with = "paths")]
        self_test: bool,
        paths: Vec<String>,
    },
    /// Report globals without definitions. Include dead branches with --notes.
    Luaglobals {
        #[arg(long)]
        notes: bool,
        paths: Vec<String>,
    },
    /// Inspect intra-addon seam facts in manifest order.
    Seams {
        #[arg(long)]
        summary: bool,
        #[arg(long)]
        json: bool,
    },
    /// Check game APIs called by addons against WoWSim's implementation.
    SimApiGaps {
        #[arg(long)]
        list: bool,
    },
    /// Check dependency and intra-addon seam baselines.
    CheckDeps {
        #[arg(long)]
        graph: bool,
        #[arg(long)]
        bus: bool,
    },
    /// Select affected modules and tests.
    Impact {
        #[arg(long)]
        git: bool,
        /// Base git revision for diff-based selection (default: merge-base with probe-windows-findings for --git).
        #[arg(long)]
        base: Option<String>,
        #[arg(long)]
        json: bool,
        #[arg(required_unless_present_any = ["git", "base"])]
        paths: Vec<String>,
    },
    /// Check the whole tree. Paths also request an impact report.
    Lint { paths: Vec<String> },
    /// Time the file side of the game's startup over an AddOns folder: its folders listed, .toc files read and parsed.
    AddonScan(scan::Scan),
    /// Build the measured Lupa VM's library (examples/work_clock.rs) and print its path.
    WorkClock,
    /// Read secure API names from the running companion.
    ApiNames,
    /// Generate signatures, classifications and UI usage from the client documentation.
    ApiSurface { #[arg(long)] refresh: bool },
    /// Claude Code PreToolUse guardrail on stdin (blocks sleep/poll loops, bare cargo, destructive player/ deletes).
    GuardHook,
    /// Install the shared Git hook reserving base updates for orch and wc-orch.
    InstallHooks,
    /// Fast-forward the player's checkout to this landed commit for orch.
    Land { checkout: std::path::PathBuf },
    /// Install the player's bundle: `wc-dev companion`, then `wow-companion install`.
    Install,
}

impl Command {
    fn paths(&self) -> &[String] {
        match self {
            Self::Luacheck { paths } | Self::Luarules { paths, .. } | Self::Luaglobals { paths, .. } => paths,
            _ => &[],
        }
    }
    fn compile(&self) -> bool {
        matches!(self, Self::Luacheck { .. } | Self::Lint { .. })
    }
    fn globals(&self) -> bool {
        matches!(self, Self::Luaglobals { .. } | Self::Lint { .. })
    }
    fn rules(&self) -> bool {
        matches!(self, Self::Luarules { .. } | Self::Lint { .. })
    }
    fn dependencies(&self) -> bool {
        matches!(self, Self::CheckDeps { .. } | Self::Lint { .. })
    }
    fn sim_gaps(&self) -> bool {
        matches!(self, Self::SimApiGaps { .. } | Self::Lint { .. })
    }
}

struct CheckedAddons {
    addons: Addons,
    violations: Option<Set>,
}

fn check_lua(cmd: &Command, indexed: bool) -> Result<(bool, Option<CheckedAddons>)> {
    let seams_only = matches!(cmd, Command::Seams { .. });
    let check = cmd.dependencies();
    let gaps = cmd.sim_gaps();
    let need_addons = seams_only || gaps || indexed;
    let need_parsed = cmd.globals() || check || seams_only || gaps;
    let mut ui = Ok(None);
    let mut lua = None;
    let mut extra = Sources::new();
    let (inventory, addons, lua, code, parsed) = rayon::scope(|pool| -> Result<_> {
        if cmd.rules() || cmd.globals() {
            pool.spawn(|_| ui = ui::Names::load().map(Some));
        }
        let (tracked, sources) = rayon::join(
            || {
                if need_addons {
                    addons::tracked()
                } else {
                    Ok(None)
                }
            },
            || -> Result<_> {
                let inventory = addons::inventory()?;
                if cmd.compile() || cmd.rules() || cmd.globals() {
                    lua = Some(lua::Lua::load(cmd, &inventory)?);
                }
                Ok(inventory)
            },
        );
        let inventory = sources?;
        let mut addons = if need_addons {
            addons::manifests(&inventory, tracked?.as_ref(), check || seams_only || gaps)?
        } else {
            Addons::default()
        };
        if lua.is_none() && (seams_only || check || gaps) {
            extra = addons
                .parts
                .par_iter()
                .flat_map_iter(|(name, a)| {
                    a.paths(name)
                        .filter(move |(rel, _)| check || !addons::generated(name, rel))
                        .map(|(_, p)| p)
                })
                .map(|p| Ok((p.clone(), source::read(p)?)))
                .collect::<Result<_>>()?;
        }
        let raw = lua.as_ref().map_or(&extra, |l| &l.raw);
        let code: addons::Parsed = raw.par_iter().map(|(p, s)| (p, lexer::lex(s))).collect();
        let (parsed, scan) = rayon::join(
            || {
                if need_parsed {
                    lua::analyze(&code)
                } else {
                    Ok(bindings::Analyses::new())
                }
            },
            || {
                if indexed {
                    addons::scan(&mut addons, &code)
                } else {
                    Ok(())
                }
            },
        );
        scan?;
        Ok((inventory, addons, lua.as_ref(), code, parsed?))
    })?;
    let mut ok = !cmd.compile() || lua.unwrap().compiled();
    let (checks, (violations, (seams_ok, gaps_ok))) = rayon::join(
        || -> Result<bool> {
            let Some(mut names) = ui? else { return Ok(true) };
            names.saves(&inventory.tocs);
            lua.unwrap().check(cmd, names, &code, &parsed)
        },
        || {
            rayon::join(
                || check.then(|| addons.violations(&parsed)),
                || {
                    rayon::join(
                        || {
                            if seams_only || check {
                                seams::run(cmd, &addons, &parsed)
                            } else {
                                Ok(true)
                            }
                        },
                        || {
                            if gaps {
                                sim_gaps::run(cmd, &addons, &parsed)
                            } else {
                                Ok(true)
                            }
                        },
                    )
                },
            )
        },
    );
    ok &= checks? & seams_ok? & gaps_ok?;
    Ok((ok, indexed.then_some(CheckedAddons { addons, violations })))
}

fn run() -> Result<bool> {
    use clap::Parser;
    let cmd = Command::parse();
    // The hook runs on every agent tool call and never starts a build.
    if !matches!(cmd, Command::GuardHook) {
        job::join(Some(job::TOTAL))?;
        wc_build_cache::pin(Path::new("."))?;
        if let Some(dir) = std::env::var_os("CARGO_TARGET_DIR") {
            wc_build_cache::pin(Path::new(&dir))?;
        }
    }
    if !matches!(
        cmd,
        Command::Queue(_)
            | Command::Cargo { .. }
            | Command::McpDev
            | Command::WorkClock
            | Command::GuardHook
            | Command::InstallHooks
            | Command::Install { .. }
    ) {
        fresh::check()?;
    }
    let stats = match cmd {
        Command::Queue(run) => {
            let stats = run.execute()?;
            eprintln!("{}", serde_json::to_string(&stats)?);
            stats
        }
        Command::Cargo { args } => {
            let mut cmd = contain::cargo(&args)?;
            let _run = contain::UiRun::attach(&mut cmd)?;
            contain::run(&mut cmd)?
        }
        Command::Companion { args } => contain::run(&mut contain::companion(&args)?)?,
        Command::McpDev => return contain::mcp_dev(),
        Command::Verify(options) => return verify::run(options),
        Command::Plant(plant) => return plant::run(plant),
        Command::AddonScan(s) => return scan::run(s),
        Command::ApiNames => return api::names().map(|_| true),
        Command::ApiSurface { refresh } => return api::publish(refresh).map(|_| true),
        Command::WorkClock => {
            println!("{}", clock::build()?.display());
            return Ok(true);
        }
        Command::Coverage { action } => return coverage::execute(action),
        Command::GuardHook => std::process::exit(guard_hook::run()?),
        Command::InstallHooks => {
            guard_hook::install_git_hook(&std::env::current_dir()?)?;
            return Ok(true);
        }
        Command::Land { checkout } => {
            guard_hook::land(&std::env::current_dir()?, &checkout)?;
            return Ok(true);
        }
        Command::Install => {
            install::run(&std::env::current_dir()?)?;
            return Ok(true);
        }
        other => return check(other),
    };
    std::process::exit(stats.exit_code.unwrap_or(wc_tickets::OVERTIME_EXIT))
}

fn check(cmd: Command) -> Result<bool> {
    let indexed = cmd.dependencies() || matches!(cmd, Command::Impact { .. });
    let mut changed = None;
    let mut rust = None;
    let mut tools = None;
    let mut privacy_report = None;
    let mut policy = Ok(());
    let (mut ok, graph) = rayon::scope(|pool| {
        if matches!(cmd, Command::Lint { .. }) {
            pool.spawn(|_| policy = repository::check());
            pool.spawn(|_| privacy_report = Some(privacy::scan()));
        }
        if indexed {
            pool.spawn(|_| rust = Some(rust::scan()));
            pool.spawn(|_| tools = Some(python::scan()));
            pool.spawn(|_| {
                changed = match &cmd {
                    Command::Impact { paths, git, base, .. } => {
                        Some(impact::paths(paths.clone(), *git, base.as_deref()))
                    }
                    Command::Lint { paths } if !paths.is_empty() => Some(impact::paths(paths.clone(), false, None)),
                    _ => None,
                }
            });
        }
        check_lua(&cmd, indexed)
    })?;
    if let Some(CheckedAddons { addons, violations }) = graph {
        let (rust, errors) = rust.unwrap()?;
        let index = Index {
            addons,
            rust,
            errors,
            tools: tools.unwrap()?,
        };
        if let Some(v) = violations {
            ok &= index.check(
                matches!(cmd, Command::CheckDeps { graph: true, .. }),
                matches!(cmd, Command::CheckDeps { bus: true, .. }),
                v,
            )?;
        }
        if let Some(paths) = changed {
            impact::analyze(&index, paths?)?
                .print(matches!(cmd, Command::Impact { json: true, .. }))?;
        }
    }
    if let Some(report) = privacy_report {
        ok &= report?.print();
    }
    policy?;
    Ok(ok)
}

fn main() -> ExitCode {
    // wow_companion_settings::TOOL: a Python tool the companion's Rust runs never runs our Rust in turn
    if let Some(script) = std::env::var_os("WOW_COMPANION_TOOL") {
        eprintln!("tools/{} was run by our Rust and cannot run wc-dev in turn (Rust -> Python -> Rust)", script.to_string_lossy());
        return ExitCode::FAILURE;
    }
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(e) => {
            eprintln!("{e:#}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use clap::Parser;

    #[test]
    fn every_contained_program_runs_on_a_ticket_and_takes_no_time_limit_of_its_own() {
        // The ticket's holder stops it past the hold limit (wc-tickets); there is no ticketless `run`.
        assert!(Command::try_parse_from(["wc-dev", "run", "--", "python", "-I", "-c", "pass"]).is_err());
        for flag in ["--light", "--timeout"] {
            assert!(Command::try_parse_from(["wc-dev", "queue", flag, "1", "--", "python", "-I", "-c", "pass"]).is_err(), "{flag}");
        }
        assert!(Command::try_parse_from(["wc-dev", "queue", "--", "python", "-I", "-c", "pass"]).is_ok());
    }
}
