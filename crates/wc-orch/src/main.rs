//! `wc-orch`: drive the cards in an orchestration directory, and serve their board.
use anyhow::{Context, Result};
use clap::{Parser, Subcommand};
use std::path::PathBuf;
use wc_orch::{
    agent::{self, clip, first_line},
    commands, exec,
    machine::{EffectKind, Stage},
    model::{CardId, Gate},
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

/// A change to a card's roles (`Roles::apply`): an empty value unsets a field (the catalog's
/// default model or effort; no review).
#[derive(clap::Args)]
struct RoleArgs {
    #[arg(long)]
    worker: Option<String>,
    #[arg(long)]
    model: Option<String>,
    #[arg(long)]
    effort: Option<String>,
    #[arg(long)]
    reviewer: Option<String>,
    #[arg(long)]
    review_model: Option<String>,
    #[arg(long)]
    review_effort: Option<String>,
}

impl From<RoleArgs> for wc_orch::model::Roles {
    fn from(a: RoleArgs) -> Self {
        Self {
            worker: a.worker,
            model: a.model,
            effort: a.effort,
            reviewer: a.reviewer,
            review_model: a.review_model,
            review_effort: a.review_effort,
        }
    }
}

#[derive(Subcommand)]
enum Cmd {
    /// Drive the directory until killed (the stack runs this).
    Run,
    /// Cards, stages and why each waits. Plain status checks every stored journal for landing and handover.
    Status {
        #[arg(long)]
        json: bool,
    },
    /// A card's last feed lines.
    Logs {
        id: CardId,
        #[arg(default_value_t = 40)]
        n: usize,
    },
    /// Reopen or revise a card (decide, base broken, parked, archived, waiting for OK with feedback, or done with feedback) with a fresh budget.
    Grant { id: CardId, answer: Vec<String> },
    /// OK a card waiting at the player gate (names its current revision).
    Approve {
        id: CardId,
        /// Revision id to approve (defaults to the card's current revision).
        #[arg(long)]
        revision: Option<String>,
    },
    /// Attach one or more image files to a card for the agent to see.
    Attach {
        id: CardId,
        #[arg(required = true)]
        files: Vec<PathBuf>,
    },
    /// Remove an attached image from a card.
    Detach { id: CardId, name: String },
    /// Make a card wait for another card to finish first.
    Block {
        /// The card that will wait.
        id: CardId,
        /// The card that must finish first.
        #[arg(long = "on")]
        on: CardId,
    },
    /// Remove a blocking relationship from a card.
    Unblock {
        /// The waiting card.
        id: CardId,
        /// The blocker card to remove.
        #[arg(long = "on")]
        on: CardId,
    },
    /// Park a card and kill its job.
    Stop { id: CardId },
    /// Archive a non-running card (hides it from the board; auto-deletes after policy.archive_days).
    Archive { id: CardId },
    /// Permanently delete a non-running card and its git branch.
    Delete { id: CardId },
    Enqueue {
        title: String,
        #[arg(long, default_value = "P1")]
        priority: String,
        #[arg(long)]
        notes: Option<String>,
        #[arg(long)]
        attach: Vec<PathBuf>,
        /// Card(s) that must finish before this card can start.
        #[arg(long = "depends-on")]
        depends_on: Vec<CardId>,
        /// Add the card parked so it will not auto-launch until granted.
        #[arg(long)]
        parked: bool,
        /// Wait for your OK before finishing or running effects.
        #[arg(long)]
        player: bool,
    },
    /// Edit an existing card's title and/or brief (`specs/<id>.md` if present, otherwise `notes`).
    Edit {
        id: CardId,
        /// New card title (non-empty).
        #[arg(long)]
        title: Option<String>,
        /// New brief text (empty string clears it).
        #[arg(long, conflicts_with = "brief_file")]
        brief: Option<String>,
        /// Read the new brief text from a file (or `-` for stdin).
        #[arg(long, conflicts_with = "brief")]
        brief_file: Option<PathBuf>,
    },
    Priority { id: CardId, priority: String },
    /// Adopt the assigned reviewer (or no review) for an idle pending revision.
    UpdateReview { id: CardId, revision: String },
    /// Set agents, models and efforts for future revisions.
    Assign {
        id: CardId,
        #[command(flatten)]
        roles: RoleArgs,
    },
    /// Which agents, models and efforts work and review the cards added from now on.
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
    let store = match cli.command {
        Cmd::Status { .. } => Store { root: dir },
        _ => Store::open(dir)?,
    };
    let policy = || store.queue().map(|q| q.policy);
    match cli.command {
        Cmd::Run => runner::run(&store, std::env::current_exe()?)?,
        Cmd::Exec { job } => exec::main(&store, &job, &agent::Cli)?,
        Cmd::Status { json } => {
            let s = commands::status(&store, os::resource_hold(std::path::Path::new(&policy()?.pool)))?;
            if json {
                println!("{}", serde_json::to_string_pretty(&s.with_worktree_changes(&store))?);
                return Ok(());
            }
            let cpu = s.tickets.as_ref().map_or_else(|| "CPU unknown".into(), |t| format!("CPU {} of {} tickets", t.held, t.budget));
            println!("base {} | slots {} | paused {} | {cpu} | {}", s.base_branch, s.slots, s.paused, s.hold.as_deref().unwrap_or("resources ok"));
            let mut remaining = store.journal_ids()?;
            let mut broken = None;
            for c in &s.cards {
                remaining.remove(&c.task.id);
                let stage = match &c.state.stage {
                    Stage::Done { landed: Some(commit), applied: Some(_) } => format!("done ({commit} + applied)"),
                    Stage::Done { landed: Some(commit), applied: None } => format!("done ({commit})"),
                    Stage::Done { landed: None, applied: Some(_) } => "done (applied)".into(),
                    Stage::Done { landed: None, applied: None } => "done (delivered)".into(),
                    Stage::Gate { gate: Gate::Player } => "NEEDS YOUR OK".into(),
                    Stage::Decide { reason } => format!("DECIDE: {}", clip(first_line(reason), 70)),
                    Stage::Broken { reason } => {
                        broken.get_or_insert(reason);
                        format!("BROKEN: {reason}")
                    }
                    Stage::BaseBroken { base, report } => format!("BASE BROKEN at {base:.8}: {}", clip(first_line(report), 60)),
                    other => {
                        let name = match other {
                            Stage::Work if c.state.work_reason != wc_orch::machine::WorkReason::Implement => {
                                format!("work ({})", c.state.work_reason.label())
                            }
                            Stage::Work => "work".into(),
                            Stage::Gate { gate: Gate::Checks } => "checks".into(),
                            Stage::Gate { gate: Gate::Review } => "review".into(),
                            Stage::Effect { effect: EffectKind::Merge } => "merge".into(),
                            Stage::Effect { effect: EffectKind::AfterMerge } => "after-merge".into(),
                            Stage::Effect { effect: EffectKind::Apply } => "apply".into(),
                            Stage::Parked => "parked".into(),
                            Stage::Archived => "archived".into(),
                            _ => format!("{other:?}").to_lowercase(),
                        };
                        match (&c.state.running, c.waiting_text()) {
                            (Some(r), _) => format!("{name} running in {}", r.slot),
                            (None, Some(w)) => format!("{name} (waiting: {w})"),
                            (None, None) => name,
                        }
                    }
                };
                println!("[{:<6}] {:<28} {} tries left  {stage}", c.task.priority, c.task.id, c.state.remaining);
            }
            if let Some(reason) = broken {
                anyhow::bail!("{reason}");
            }
            for id in remaining {
                store.state(&id)?;
            }
        }
        Cmd::Logs { id, n } => {
            for l in store.feed_tail(&id, n) {
                println!("[{}] ({}) {}", l.ts, l.kind, l.msg);
            }
        }
        Cmd::Grant { id, answer } => commands::grant(&store, &id, Some(answer.join(" ")).filter(|a| !a.trim().is_empty()))?,
        Cmd::Approve { id, revision } => {
            let rev = match revision {
                Some(r) => r,
                None => commands::card(&store, &id)?
                    .state
                    .current_revision()
                    .map(|r| r.id.clone())
                    .with_context(|| format!("{id} has no revision to approve"))?,
            };
            commands::approve(&store, &id, &rev)?;
            println!("approved {id} revision {rev}");
        }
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
        Cmd::Enqueue { title, priority, notes, attach, depends_on, parked, player } => {
            let staged = commands::stage_files(&store, &attach)?;
            let id = commands::enqueue(&store, &title, &priority, notes, &staged, &depends_on, parked, player)
                .inspect_err(|_| {
                    let _ = store.locked(|w| {
                        staged.iter().for_each(|n| w.discard_staged(n));
                        Ok(())
                    });
                })?;
            println!("{id}");
        }
        Cmd::Edit { id, title, brief, brief_file } => {
            let brief = match (brief, brief_file) {
                (Some(b), None) => Some(b),
                (None, Some(path)) => {
                    let text = if path.as_os_str() == "-" {
                        let mut buf = String::new();
                        std::io::Read::read_to_string(&mut std::io::stdin(), &mut buf).context("reading brief from stdin")?;
                        buf
                    } else {
                        std::fs::read_to_string(&path).with_context(|| format!("reading {}", path.display()))?
                    };
                    Some(text)
                }
                _ => None,
            };
            commands::edit_brief(&store, &id, title.as_deref(), brief.as_deref())?;
        }
        Cmd::Priority { id, priority } => commands::set_priority(&store, &id, &priority)?,
        Cmd::UpdateReview { id, revision } => commands::update_review(&store, &id, &revision)?,
        Cmd::Assign { id, roles } => commands::assign(&store, &id, &roles.into())?,
        Cmd::Defaults { roles } => commands::set_defaults(&store, &roles.into())?,
        Cmd::Slots { n } => commands::set_slots(&store, n)?,
        Cmd::Pause => store.locked(|w| w.set_paused(true))?,
        Cmd::Resume => store.locked(|w| w.set_paused(false))?,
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
    }
    Ok(())
}
