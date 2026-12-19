//! Self-improving UI design harness (`wowsim design <check|packet|compare|rubric|verdict|filmstrip>`).
use super::*;
use clap::{Parser, Subcommand};

pub(crate) mod invariants;
pub(crate) mod packet;
pub(crate) mod taste;

#[derive(Parser)]
#[command(name = "wowsim design", about = "WoWSim Self-Improving UI Design Harness")]
struct Cli {
    #[command(subcommand)]
    cmd: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Run mechanical UI invariants and live gamepad/mouse input crawl.
    Check {
        #[arg(long, num_args = 1..)]
        screens: Vec<String>,
        #[arg(long, num_args = 1..)]
        purity: Vec<PathBuf>,
        #[arg(long, default_value = "medium", value_parser = ["small", "medium", "large"])]
        size: String,
        #[arg(long)]
        no_crawl: bool,
        #[arg(long)]
        json: bool,
        #[arg(long)]
        out: Option<PathBuf>,
    },
    /// Build a Visual Anchor Design Packet.
    Packet {
        #[arg(long, required = true, num_args = 1..)]
        screens: Vec<String>,
        #[arg(long)]
        out: PathBuf,
        #[arg(long, default_value = "")]
        goal: String,
        #[arg(long, num_args = 1..)]
        states: Vec<String>,
        #[arg(long)]
        no_gold: bool,
        #[arg(long, default_value = "medium", value_parser = ["small", "medium", "large"])]
        size: String,
    },
    /// Capture After state, verify invariants, and render Before/After/Diff Review Pack.
    Compare {
        #[arg(long)]
        before: PathBuf,
        #[arg(long, required = true, num_args = 1..)]
        screens: Vec<String>,
        #[arg(long)]
        out: PathBuf,
        #[arg(long)]
        id: String,
        #[arg(long, num_args = 1..)]
        states: Vec<String>,
        #[arg(long, num_args = 1..)]
        purity: Vec<PathBuf>,
        #[arg(long, default_value = "medium", value_parser = ["small", "medium", "large"])]
        size: String,
    },
    /// Print Taste Ledger brief for designer or critic role.
    Rubric {
        #[arg(long, value_parser = ["designer", "style_craft", "info_value", "nav_flow"])]
        role: String,
        #[arg(long, num_args = 1..)]
        screens: Vec<String>,
        #[arg(long)]
        ledger: Option<PathBuf>,
    },
    /// Ingest a human verdict into docs/ui-taste.json.
    Verdict {
        #[arg(long)]
        id: String,
        #[arg(long, value_parser = ["approved", "rejected", "revised"])]
        verdict: String,
        #[arg(long, required = true, num_args = 1..)]
        screens: Vec<String>,
        #[arg(long)]
        feedback: String,
        #[arg(long)]
        root_cause: Vec<String>,
        #[arg(long)]
        promoted_invariant: Vec<String>,
        #[arg(long, value_parser = ["style_craft", "info_value", "nav_flow"])]
        missed_by: Vec<String>,
        #[arg(long)]
        critic_lesson: Option<String>,
        #[arg(long)]
        screenshot: Option<String>,
        #[arg(long)]
        model: Option<String>,
        #[arg(long)]
        ledger: Option<PathBuf>,
    },
    /// Run a scored async loading filmstrip suite and optional BEFORE comparison.
    Filmstrip {
        #[arg(long, default_value = storyboard::loading::SUITE)]
        suite: String,
        #[arg(long)]
        out: PathBuf,
        #[arg(long, num_args = 1..)]
        only: Vec<String>,
        #[arg(long)]
        compare: Option<PathBuf>,
        #[arg(long, default_value = "medium", value_parser = ["small", "medium", "large"])]
        size: String,
        #[arg(long, default_value = "controller", value_parser = ["controller", "mouse"])]
        mode: String,
    },
}

pub(crate) fn boot_populated(s: &mut Session, size: &str) -> Result<()> {
    s.run(&json!({"op": "boot", "fixtures": s.pack.fixtures()}))?;
    s.run(&json!({"op": "size", "size": size}))?;
    s.tick(1.0 / 60.0, 120)?;
    Ok(())
}

fn resolve_roots() -> Result<(PathBuf, PathBuf)> {
    let addon = env::var_os("WOWSIM_ADDONS")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("addon"));
    let addon = addon.canonicalize().unwrap_or(addon);
    let repo = addon
        .parent()
        .map(Path::to_path_buf)
        .unwrap_or_else(|| env::current_dir().unwrap_or_else(|_| PathBuf::from(".")));
    Ok((addon, repo))
}

fn default_states(states: Vec<String>) -> Vec<String> {
    if states.is_empty() {
        vec!["populated".into(), "mouse".into()]
    } else {
        states
    }
}

pub(super) fn run(args: impl Iterator<Item = String>) -> Result<()> {
    let cli = Cli::parse_from(std::iter::once("design".to_owned()).chain(args));
    let (addon_root, repo_root) = resolve_roots()?;

    match cli.cmd {
        Command::Check {
            screens,
            purity,
            size,
            no_crawl,
            json: as_json,
            out,
        } => {
            let report = invariants::run_invariant_sweep(
                &addon_root,
                &repo_root,
                &screens,
                !no_crawl,
                &purity,
                &size,
            )?;
            let payload = report.to_json();
            if as_json {
                println!("{}", serde_json::to_string_pretty(&payload)?);
            } else {
                let status = if report.passed() { "PASS" } else { "FAIL" };
                println!(
                    "UI Invariant Sweep: {status} ({} errors, {} warnings, {} screens)",
                    report.errors().len(),
                    report.warnings().len(),
                    report.screens_checked.len()
                );
                for v in &report.violations {
                    println!(
                        "  [{}] {} ({}): {}",
                        v.severity.to_ascii_uppercase(),
                        v.rule,
                        v.screen,
                        v.message
                    );
                }
                for cr in &report.crawls {
                    let cstatus = if cr.passed { "PASS" } else { "FAIL" };
                    println!(
                        "  [CRAWL {cstatus}] {}: stops={} door_push={} pop_restored={:?} mouse_hovers={} legend_hidden={:?}",
                        cr.screen,
                        cr.pad_unique_stops.len(),
                        cr.door_pushed,
                        cr.door_pop_restored_ident,
                        cr.mouse_hovers,
                        cr.mouse_legend_hidden
                    );
                    for v in &cr.violations {
                        println!(
                            "    [{}] {}: {}",
                            v.severity.to_ascii_uppercase(),
                            v.rule,
                            v.message
                        );
                    }
                }
            }
            if let Some(out) = out {
                if let Some(parent) = out.parent() {
                    fs::create_dir_all(parent)?;
                }
                fs::write(out, format!("{}\n", serde_json::to_string_pretty(&payload)?))?;
            }
            if !report.passed() {
                std::process::exit(1);
            }
        }
        Command::Packet {
            screens,
            out,
            goal,
            states,
            no_gold,
            size,
        } => {
            let states = default_states(states);
            let pkt = packet::build_design_packet(
                &addon_root,
                &repo_root,
                &screens,
                &out,
                &goal,
                !no_gold,
                &states,
                &size,
            )?;
            let summary = json!({
                "brief_path": pkt["brief_path"],
                "before_dir": pkt["before_dir"],
                "before_sheet": pkt["before_manifest"]["sheet_path"],
                "gold_sheet": pkt["gold_manifest"]["sheet_path"].as_str().unwrap_or(""),
                "target_screens": pkt["target_screens"],
                "gold_screens": pkt["gold_screens"],
            });
            println!("{}", serde_json::to_string_pretty(&summary)?);
        }
        Command::Compare {
            before,
            screens,
            out,
            id,
            states,
            purity,
            size,
        } => {
            let states = default_states(states);
            let res = packet::build_review_pack(
                &addon_root,
                &repo_root,
                &before,
                &screens,
                &out,
                &id,
                &states,
                &purity,
                &size,
            )?;
            let summary = json!({
                "design_id": res["design_id"],
                "mechanical_passed": res["mechanical_passed"],
                "error_count": res["error_count"],
                "diff_sheet_path": res["diff_sheet_path"],
                "review_md": res["review_md"],
            });
            println!("{}", serde_json::to_string_pretty(&summary)?);
            if res["mechanical_passed"] != true {
                std::process::exit(1);
            }
        }
        Command::Rubric {
            role,
            screens,
            ledger,
        } => {
            let path = ledger.unwrap_or_else(|| repo_root.join("docs/ui-taste.json"));
            let ledger = taste::TasteLedger::load(&path)?;
            let filter = (!screens.is_empty()).then_some(screens.as_slice());
            if role == "designer" {
                println!("{}", ledger.format_designer_brief(filter));
            } else {
                println!("{}", ledger.format_critic_brief(&role, filter)?);
            }
        }
        Command::Verdict {
            id,
            verdict,
            screens,
            feedback,
            root_cause,
            promoted_invariant,
            missed_by,
            critic_lesson,
            screenshot,
            model,
            ledger,
        } => {
            let path = ledger.unwrap_or_else(|| repo_root.join("docs/ui-taste.json"));
            let mut ledger = taste::TasteLedger::load(&path)?;
            let entry = ledger.record_verdict(taste::VerdictInput {
                design_id: &id,
                verdict: &verdict,
                screens: &screens,
                feedback: &feedback,
                root_causes: &root_cause,
                promoted_invariants: &promoted_invariant,
                missed_by_critics: &missed_by,
                critic_lesson: critic_lesson.as_deref(),
                screenshot_path: screenshot.as_deref(),
                model: model.as_deref(),
            })?;
            println!("{}", serde_json::to_string_pretty(&entry)?);
        }
        Command::Filmstrip {
            suite,
            out,
            only,
            compare,
            size,
            mode,
        } => {
            if suite != storyboard::loading::SUITE {
                return Err(format!(
                    "unknown suite {suite}; expected {}",
                    storyboard::loading::SUITE
                )
                .into());
            }
            fs::create_dir_all(&out)?;
            let options = storyboard::capture::Options {
                size: &size,
                mode: &mode,
                screens: None,
                cols: 4,
            };
            let only_refs: Vec<&str> = only.iter().map(String::as_str).collect();
            let mut report = storyboard::loading::run(
                &addon_root,
                &out,
                &options,
                &only_refs,
                compare.as_deref(),
            )?;
            report["out_dir"] = json!(out.to_string_lossy());
            report["passed"] = report["ok"].clone();
            fs::write(
                out.join("suite_report.json"),
                format!("{}\n", serde_json::to_string_pretty(&report)?),
            )?;
            let scenarios: Vec<V> = report["scenarios"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .map(|s| {
                            let viols = s["violations"].as_array().map(Vec::as_slice).unwrap_or_default();
                            let rules: Vec<&str> = viols
                                .iter()
                                .filter_map(|v| v["rule"].as_str())
                                .collect();
                            json!({
                                "name": s["name"],
                                "passed": viols.is_empty(),
                                "violation_count": viols.len(),
                                "sheet_path": s["filmstrip_png"],
                                "rules": rules,
                            })
                        })
                        .collect()
                })
                .unwrap_or_default();
            let mut summary = json!({
                "suite": report["suite"],
                "out_dir": report["out_dir"],
                "passed": report["passed"],
                "total_violations": report["total_violations"],
                "scenarios": scenarios,
            });
            if let Some(comp) = report.get("comparison") {
                summary["comparison"] = comp.clone();
            }
            println!("{}", serde_json::to_string_pretty(&summary)?);
            if report["ok"] != true {
                std::process::exit(1);
            }
        }
    }
    Ok(())
}
