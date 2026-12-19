//! `wc-orch`: drive the cards in an orchestration directory, and serve their board.
use anyhow::Result;
use clap::{Parser, Subcommand};
use std::path::PathBuf;
use wc_orch::{
    agent::{clip, first_line},
    commands, exec, import,
    machine::Stage,
    model::Deliver,
    os, panel, runner, serve, shot,
    stack::{self, Options},
    store::Store,
};

#[derive(Parser)]
#[command(about = "WoW Companion's orchestrator")]
struct Cli {
    /// The orchestration directory (default: $WC_ORCH_DIR, else S:\wc-orch).
    #[arg(long, global = true)]
    dir: Option<PathBuf>,
    #[command(subcommand)]
    command: Cmd,
}

/// A change to a card's roles (`Roles::apply`): an empty value unsets a field (the CLI's default
/// model; no review).
#[derive(clap::Args)]
struct RoleArgs {
    #[arg(long)]
    worker: Option<String>,
    #[arg(long)]
    model: Option<String>,
    #[arg(long)]
    reviewer: Option<String>,
    #[arg(long)]
    review_model: Option<String>,
}

impl From<RoleArgs> for wc_orch::model::Roles {
    fn from(a: RoleArgs) -> Self {
        Self { worker: a.worker, model: a.model, reviewer: a.reviewer, review_model: a.review_model }
    }
}

#[derive(Subcommand)]
enum Cmd {
    /// Drive the directory until killed (the stack runs this).
    Run,
    /// Cards, stages and why each waits.
    Status {
        #[arg(long)]
        json: bool,
    },
    /// A card's last feed lines.
    Logs {
        id: String,
        #[arg(default_value_t = 40)]
        n: usize,
    },
    /// Reopen a card waiting on you (decide, parked, archived, or delivered for revision) with a fresh budget.
    Grant { id: String, answer: Vec<String> },
    /// Attach one or more image files to a card for the agent to see.
    Attach {
        id: String,
        #[arg(required = true)]
        files: Vec<PathBuf>,
    },
    /// Remove an attached image from a card.
    Detach { id: String, name: String },
    /// Make a card wait for another card to land first.
    Block {
        /// The card that will wait.
        id: String,
        /// The card that must land first.
        #[arg(long = "on")]
        on: String,
    },
    /// Remove a blocking relationship from a card.
    Unblock {
        /// The waiting card.
        id: String,
        /// The blocker card to remove.
        #[arg(long = "on")]
        on: String,
    },
    /// Park a card and kill its job.
    Stop { id: String },
    /// Archive a non-running card (hides it from the board; auto-deletes after policy.archive_days).
    Archive { id: String },
    /// Permanently delete a non-running card and its git branch.
    Delete { id: String },
    Enqueue {
        title: String,
        #[arg(long, default_value = "P1")]
        priority: String,
        #[arg(long)]
        notes: Option<String>,
        #[arg(long)]
        attach: Vec<PathBuf>,
        /// Card(s) that must land before this card can start.
        #[arg(long = "depends-on")]
        depends_on: Vec<String>,
        /// Add the card parked so it will not auto-launch until granted.
        #[arg(long)]
        parked: bool,
        /// Where the card delivers: `base` (merged to base branch) or `player` (outputs dir).
        #[arg(long, value_enum, default_value_t = Deliver::Base)]
        deliver: Deliver,
    },
    Priority { id: String, priority: String },
    /// Which agents and models work and review a card.
    Assign {
        id: String,
        #[command(flatten)]
        roles: RoleArgs,
    },
    /// Which agents and models work and review the cards added from now on.
    Defaults {
        #[command(flatten)]
        roles: RoleArgs,
    },
    /// How many cards may work at once, each in its own worktree slot.
    Slots { n: usize },
    /// Stop launching jobs (running ones finish).
    Pause,
    Resume,
    /// Serve the board on localhost (behind the tunnel, with the passphrase cookie).
    Serve {
        #[arg(long, default_value_t = 7420)]
        port: u16,
        /// Serve this status JSON read-only, without a passphrase (UI work).
        #[arg(long)]
        fixture: Option<PathBuf>,
    },
    /// Start the board, runner, panel and tunnel from a copy of this build, and keep them up.
    Up {
        #[arg(long, default_value_t = 7420)]
        port: u16,
        #[arg(long, default_value = "c2")]
        slot: String,
    },
    /// Stop the stack (running jobs finish on their own).
    Down,
    /// Start the stack at sign-in.
    Startup {
        #[command(subcommand)]
        op: StartupOp,
    },
    /// Push the cards once to a companion panel.
    PanelPush {
        #[arg(long, default_value = "c2")]
        slot: String,
        #[arg(long)]
        dry_run: bool,
    },
    /// Keep a companion panel showing the cards.
    PanelWatch {
        #[arg(long, default_value = "c2")]
        slot: String,
    },
    /// Screenshot the board at an exact viewport (phone width by default).
    Shot {
        #[arg(long)]
        out: PathBuf,
        #[arg(long, default_value_t = 390)]
        width: u32,
        #[arg(long, default_value_t = 844)]
        height: u32,
        /// URL hash to drive tabs or open a card (e.g. `#open=msg-step-5`).
        #[arg(long)]
        hash: Option<String>,
        #[arg(long)]
        fixture: Option<PathBuf>,
        #[arg(long)]
        url: Option<String>,
        #[arg(long)]
        full_page: bool,
        #[arg(long, default_value_t = 800)]
        wait_ms: u64,
        #[arg(long, default_value_t = 15)]
        timeout_secs: u64,
    },
    /// Move the old orchestrator's directory onto this one (once).
    Import,
    #[command(hide = true)]
    Supervise {
        #[arg(long)]
        from: PathBuf,
        #[arg(long)]
        port: u16,
        #[arg(long)]
        slot: String,
    },
    #[command(hide = true)]
    Exec { job: PathBuf },
}

#[derive(Subcommand)]
enum StartupOp {
    Install {
        #[arg(long, default_value_t = 7420)]
        port: u16,
        #[arg(long, default_value = "c2")]
        slot: String,
    },
    Remove,
    Status,
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let dir = cli.dir.or_else(|| std::env::var_os("WC_ORCH_DIR").map(PathBuf::from)).unwrap_or_else(|| PathBuf::from(r"S:\wc-orch"));
    let store = Store::open(dir)?;
    let policy = || store.queue().map(|q| q.policy);
    match cli.command {
        Cmd::Run => runner::run(&store, std::env::current_exe()?)?,
        Cmd::Exec { job } => exec::main(&store, &job)?,
        Cmd::Status { json } => {
            let s = commands::status(&store, os::resource_hold(std::path::Path::new(&policy()?.pool)))?;
            if json {
                println!("{}", serde_json::to_string_pretty(&s)?);
                return Ok(());
            }
            let cpu = s.tickets.as_ref().map_or_else(|| "CPU idle".into(), |t| format!("CPU {} of {} tickets", t.held, t.budget));
            println!("base {} | slots {} | paused {} | {cpu} | {}", s.base_branch, s.slots, s.paused, s.hold.as_deref().unwrap_or("resources ok"));
            for c in &s.cards {
                let stage = match &c.state.stage {
                    Stage::Landed { commit } => format!("landed {commit}"),
                    Stage::Delivered => "delivered".into(),
                    Stage::Decide { reason } => format!("DECIDE: {}", clip(first_line(reason), 70)),
                    Stage::BaseBroken { base, report } => format!("BASE BROKEN at {base:.8}: {}", clip(first_line(report), 60)),
                    other => {
                        let name = match other {
                            Stage::Work if c.state.work_reason != wc_orch::machine::WorkReason::Implement => {
                                format!("work ({})", c.state.work_reason.label())
                            }
                            _ => format!("{other:?}").to_lowercase(),
                        };
                        match (&c.state.running, &c.waiting) {
                            (Some(r), _) => format!("{name} running in {}", r.slot),
                            (None, Some(w)) => format!("{name} (waiting: {w})"),
                            (None, None) => name,
                        }
                    }
                };
                println!("[{:<6}] {:<28} {} tries left  {stage}", c.task.priority, c.task.id, c.state.remaining);
            }
        }
        Cmd::Logs { id, n } => {
            for l in store.feed_tail(&id, n) {
                println!("[{}] ({}) {}", l.ts, l.kind, l.msg);
            }
        }
        Cmd::Grant { id, answer } => commands::grant(&store, &id, Some(answer.join(" ")).filter(|a| !a.trim().is_empty()))?,
        Cmd::Attach { id, files } => {
            for att in commands::attach_files(&store, &id, &files)? {
                println!("{}", att.name);
            }
        }
        Cmd::Detach { id, name } => commands::detach(&store, &id, &name)?,
        Cmd::Block { id, on } => commands::add_blocker(&store, &id, &on)?,
        Cmd::Unblock { id, on } => commands::remove_blocker(&store, &id, &on)?,
        Cmd::Stop { id } => commands::stop(&store, &id)?,
        Cmd::Archive { id } => commands::archive(&store, &id)?,
        Cmd::Delete { id } => commands::delete(&store, &id)?,
        Cmd::Enqueue { title, priority, notes, attach, depends_on, parked, deliver } => {
            let staged = commands::stage_files(&store, &attach)?;
            let id = commands::enqueue(&store, &title, &priority, notes, &staged, &depends_on, parked, deliver)
                .inspect_err(|_| staged.iter().for_each(|n| store.discard_staged(n)))?;
            println!("{id}");
        }
        Cmd::Priority { id, priority } => commands::set_priority(&store, &id, &priority)?,
        Cmd::Assign { id, roles } => commands::assign(&store, &id, &roles.into())?,
        Cmd::Defaults { roles } => commands::set_defaults(&store, &roles.into())?,
        Cmd::Slots { n } => commands::set_slots(&store, n)?,
        Cmd::Pause => store.set_paused(true)?,
        Cmd::Resume => store.set_paused(false)?,
        Cmd::Serve { port, fixture } => {
            let token = match fixture {
                Some(_) => None,
                None => Some(serve::passphrase(&store.root)?),
            };
            let board = serve::Board { root: store.root.clone(), repo: PathBuf::from(&policy()?.repo), token, fixture };
            serve::run(board, port)?;
        }
        Cmd::Up { port, slot } => stack::up(&store, &std::env::current_exe()?, &Options { port, slot })?,
        Cmd::Supervise { from, port, slot } => stack::supervise(&store, &from, &Options { port, slot })?,
        Cmd::Down => println!("{}", if stack::down(&store)? { "stopped" } else { "the stack was not running" }),
        Cmd::Startup { op } => match op {
            StartupOp::Install { port, slot } => stack::startup_install(&std::env::current_exe()?, &Options { port, slot })?,
            StartupOp::Remove => stack::startup_remove(&store)?,
            StartupOp::Status => stack::startup_status(&store)?,
        },
        Cmd::PanelPush { slot, dry_run } => panel::push_once(&store, std::path::Path::new(&policy()?.repo), &slot, dry_run)?,
        Cmd::PanelWatch { slot } => panel::watch(&store, std::path::Path::new(&policy()?.repo), &slot)?,
        Cmd::Shot { out, width, height, hash, fixture, url, full_page, wait_ms, timeout_secs } => {
            let opts = shot::ShotOptions { out, width, height, hash, fixture, url, full_page, wait_ms, timeout_secs };
            shot::run(&store.root, std::path::Path::new(&policy()?.repo), opts)?;
        }
        Cmd::Import => {
            let r = import::run(&store)?;
            println!("landed: {}", r.landed.iter().map(|(id, c)| format!("{id}@{c}")).collect::<Vec<_>>().join(", "));
            println!("parked: {}", r.parked.iter().map(|(id, s)| format!("{id} (was {s})")).collect::<Vec<_>>().join(", "));
            println!("queued: {}", r.queued.join(", "));
        }
    }
    Ok(())
}
