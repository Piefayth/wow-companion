//! `wc-orch`: drive the cards in an orchestration directory.
use anyhow::{Result, bail};
use std::path::PathBuf;
use wc_orch::{agent::clip, commands, exec, machine::Stage, os, runner, store::Store};

const USAGE: &str = "usage: wc-orch [--dir DIR] <command>
  run                         drive the directory until killed
  status [--json]             cards, stages and why each waits
  logs <id> [n]               the card's last n feed lines
  grant <id> [answer...]      reopen a card waiting on you, with a fresh budget
  stop <id>                   park a card and kill its job
  enqueue <title> [--priority P] [--notes N]
  priority <id> <P0-PRE|P0|P1|P2>
  pause | resume              stop or restart launching jobs
  exec <job.json>             (the runner's) run one job";

fn main() -> Result<()> {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let mut dir = std::env::var_os("WC_ORCH_DIR").map_or_else(|| PathBuf::from(r"S:\wc-orch"), PathBuf::from);
    if args.first().is_some_and(|a| a == "--dir") && args.len() > 1 {
        dir = PathBuf::from(args.remove(1));
        args.remove(0);
    }
    let store = Store::open(dir)?;
    let Some(cmd) = args.first().cloned() else {
        bail!("{USAGE}");
    };
    let rest = &args[1..];
    let arg = |i: usize| rest.get(i).cloned().ok_or_else(|| anyhow::anyhow!("{USAGE}"));
    let flag = |name: &str| rest.iter().position(|a| a == name).and_then(|i| rest.get(i + 1)).cloned();
    match cmd.as_str() {
        "run" => runner::run(&store, std::env::current_exe()?)?,
        "exec" => exec::main(&store, &PathBuf::from(arg(0)?))?,
        "status" => {
            let pool = PathBuf::from(store.queue()?.policy.pool);
            let s = commands::status(&store, os::resource_hold(&pool), 1)?;
            if rest.iter().any(|a| a == "--json") {
                println!("{}", serde_json::to_string_pretty(&s)?);
                return Ok(());
            }
            println!("base {} | paused {} | {}", s.base_branch, s.paused, s.hold.as_deref().unwrap_or("resources ok"));
            for c in &s.cards {
                let stage = match &c.state.stage {
                    Stage::Landed { commit } => format!("landed {commit}"),
                    Stage::Decide { reason } => format!("DECIDE: {}", clip(wc_orch::agent::first_line(reason), 70)),
                    other => {
                        let name = format!("{other:?}").to_lowercase();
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
        "logs" => {
            let n = rest.get(1).and_then(|n| n.parse().ok()).unwrap_or(40);
            for l in store.feed_tail(&arg(0)?, n) {
                println!("[{}] ({}) {}", l.ts, l.kind, l.msg);
            }
        }
        "grant" => {
            let answer = Some(rest[1..].join(" ")).filter(|a| !a.trim().is_empty());
            commands::grant(&store, &arg(0)?, answer)?;
        }
        "stop" => commands::stop(&store, &arg(0)?)?,
        "enqueue" => {
            let id = commands::enqueue(&store, &arg(0)?, &flag("--priority").unwrap_or_else(|| "P1".into()), flag("--notes"))?;
            println!("{id}");
        }
        "priority" => commands::set_priority(&store, &arg(0)?, &arg(1)?)?,
        "pause" => store.set_paused(true)?,
        "resume" => store.set_paused(false)?,
        _ => bail!("{USAGE}"),
    }
    Ok(())
}
