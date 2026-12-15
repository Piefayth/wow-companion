//! Offline Lua checks and repository graphs. Run from the checkout root.
macro_rules! re {
    ($pattern:literal) => {{
        static RE: std::sync::LazyLock<regex::Regex> =
            std::sync::LazyLock::new(|| regex::Regex::new($pattern).unwrap());
        &*RE
    }};
}
mod addons;
mod globals;
mod graph;
mod impact;
mod lexer;
mod lua;
mod memo;
mod python;
mod rules;
mod rust;
mod source;
mod ui;

use addons::{Addons, Sources};
use anyhow::Result;
use graph::{Graph, Set, join};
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
        let path = Path::new("tools/deps_known.txt");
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
        println!(
            "deps: {} known violations ({} addons, {} rust, {} tools), {} new, {} fixed but still listed",
            found.len(),
            lua.len(),
            self.errors.len(),
            self.tools.violations.len(),
            found.difference(&known).count(),
            known.difference(&found).count()
        );
        for s in found.difference(&known) {
            println!("  NEW   {s}");
        }
        for s in known.difference(&found) {
            println!("  GONE  {s}   (delete its line in tools/deps_known.txt)");
        }
        Ok(found == known)
    }
}

#[derive(clap::Parser)]
#[command(
    name = "wc-dev",
    about = "Check addon Lua and repository dependencies from the checkout root"
)]
enum Command {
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
    /// Compare addon, Rust and Python violations with tools/deps_known.txt.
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
        #[arg(long)]
        json: bool,
        #[arg(required_unless_present = "git")]
        paths: Vec<String>,
    },
    /// Check the whole tree. Paths also request an impact report.
    Lint { paths: Vec<String> },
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
}

struct CheckedAddons {
    addons: Addons,
    violations: Option<Set>,
}

fn check_lua(cmd: &Command, indexed: bool) -> Result<(bool, Option<CheckedAddons>)> {
    let mut tracked = Ok(None);
    let mut ui = Ok(None);
    let (inventory, lua) = rayon::scope(|pool| -> Result<_> {
        if indexed {
            pool.spawn(|_| tracked = addons::tracked());
        }
        if cmd.rules() || cmd.globals() {
            pool.spawn(|_| ui = ui::Names::load().map(Some));
        }
        let inventory = addons::inventory()?;
        let lua = (cmd.compile() || cmd.rules() || cmd.globals())
            .then(|| lua::Lua::load(cmd, &inventory))
            .transpose()?;
        Ok((inventory, lua))
    })?;
    let (checks, graph) = rayon::join(
        || -> Result<_> {
            let Some(lua) = &lua else { return Ok(true) };
            let mut ok = !cmd.compile() || lua.compiled();
            if let Some(mut names) = ui? {
                names.saves(&inventory.tocs);
                ok &= lua.check(cmd, names)?;
            }
            Ok(ok)
        },
        || -> Result<_> {
            if !indexed {
                return Ok(None);
            }
            let empty = Sources::new();
            let raw = lua.as_ref().map_or(&empty, |l| &l.raw);
            let addons = addons::scan(&inventory, raw, tracked?.as_ref(), cmd.dependencies())?;
            let violations = cmd.dependencies().then(|| addons.violations());
            Ok(Some(CheckedAddons { addons, violations }))
        },
    );
    Ok((checks?, graph?))
}

fn run() -> Result<bool> {
    use clap::Parser;
    let cmd = Command::parse();
    let indexed = cmd.dependencies() || matches!(cmd, Command::Impact { .. });
    let mut changed = None;
    let mut rust = None;
    let mut tools = None;
    let (mut ok, graph) = rayon::scope(|pool| {
        if indexed {
            pool.spawn(|_| rust = Some(rust::scan()));
            pool.spawn(|_| tools = Some(python::scan()));
            pool.spawn(|_| {
                changed = match &cmd {
                    Command::Impact { paths, git, .. } => Some(impact::paths(paths.clone(), *git)),
                    Command::Lint { paths } if !paths.is_empty() => Some(impact::paths(paths.clone(), false)),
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
            impact::analyze(&index, paths?).print(matches!(cmd, Command::Impact { json: true, .. }))?;
        }
    }
    Ok(ok)
}

fn main() -> ExitCode {
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(e) => {
            eprintln!("{e:#}");
            ExitCode::FAILURE
        }
    }
}
