//! Zero-token friction & slowness telemetry (`S:\wc-orch\metrics.jsonl` + `wc-dev orch report`).
use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs::{self, OpenOptions},
    io::Write,
    path::Path,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CmdTiming {
    pub cmd: String,
    pub secs: u64,
    pub exit_code: Option<i32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CardMetrics {
    pub ts: u64,
    pub task_id: String,
    pub worker: String,
    pub outcome: String,
    pub total_s: u64,
    pub prepare_s: u64,
    pub implement_s: u64,
    #[serde(default)]
    pub verify_wait_s: u64,
    pub verify_s: u64,
    pub fix_s: u64,
    pub review_s: u64,
    #[serde(default)]
    pub merge_s: u64,
    pub fix_rounds: u32,
    pub steps: u32,
    pub tokens: u64,
    pub cmd_count: u32,
    pub cmd_failed: u32,
    #[serde(default)]
    pub slowest_cmds: Vec<CmdTiming>,
    #[serde(default)]
    pub repeat_failures: Vec<String>,
    #[serde(default)]
    pub uncached_suites: Vec<SuiteCount>,
}

pub fn metrics_path(orch_dir: &Path) -> std::path::PathBuf {
    orch_dir.join("metrics.jsonl")
}

pub fn append(orch_dir: &Path, entry: &CardMetrics) -> Result<()> {
    let path = metrics_path(orch_dir);
    let mut line = serde_json::to_string(entry)?;
    line.push('\n');
    let mut f = OpenOptions::new()
        .create(true)
        .append(true)
        .open(&path)
        .with_context(|| format!("opening {}", path.display()))?;
    f.write_all(line.as_bytes())?;
    Ok(())
}

pub fn load_all(orch_dir: &Path) -> Vec<CardMetrics> {
    let Ok(text) = fs::read_to_string(metrics_path(orch_dir)) else {
        return Vec::new();
    };
    text.lines()
        .filter_map(|l| serde_json::from_str::<CardMetrics>(l).ok())
        .collect()
}

pub fn latest_for_task(orch_dir: &Path, task_id: &str) -> Option<CardMetrics> {
    load_all(orch_dir)
        .into_iter()
        .rev()
        .find(|m| m.task_id == task_id)
}

/// Update the latest `ready` run record for `task_id` in `metrics.jsonl` once `merge-queue`
/// finishes (`merged` or `merge_blocked`), keeping one coherent run record per card attempt.
pub fn record_merge_outcome(orch_dir: &Path, task_id: &str, outcome: &str, merge_s: u64) -> Result<()> {
    let mut all = load_all(orch_dir);
    let Some(entry) = all
        .iter_mut()
        .rev()
        .find(|m| m.task_id == task_id && m.outcome == "ready")
    else {
        return Ok(());
    };
    entry.outcome = outcome.to_string();
    entry.merge_s += merge_s;
    entry.total_s += merge_s;
    let path = metrics_path(orch_dir);
    let tmp = orch_dir.join(format!("metrics.{}.tmp", std::process::id()));
    let mut buf = String::new();
    for m in &all {
        buf.push_str(&serde_json::to_string(m)?);
        buf.push('\n');
    }
    fs::write(&tmp, buf).with_context(|| format!("writing {}", tmp.display()))?;
    fs::rename(&tmp, &path).with_context(|| format!("replacing {}", path.display()))?;
    Ok(())
}

/// Extract suite names marked `uncached:` from `wc-dev verify` output and accumulate counts.
pub fn record_uncached_suites(dst: &mut Vec<SuiteCount>, output: &str) {
    for line in output.lines() {
        let trimmed = line.trim();
        if let Some((head, _)) = trimmed.split_once(" uncached:") {
            let name = head.trim();
            if name.is_empty() {
                continue;
            }
            if let Some(existing) = dst.iter_mut().find(|sc| sc.suite == name) {
                existing.count += 1;
            } else {
                dst.push(SuiteCount {
                    suite: name.to_string(),
                    count: 1,
                });
            }
        }
    }
}

/// Summarize command timings into `(cmd_count, cmd_failed, top_5_slowest, repeat_failures)`.
pub fn summarize_commands(cmds: &[CmdTiming]) -> (u32, u32, Vec<CmdTiming>, Vec<String>) {
    let cmd_count = cmds.len() as u32;
    let mut cmd_failed = 0u32;
    let mut fail_counts: BTreeMap<String, u32> = BTreeMap::new();
    for c in cmds {
        if c.exit_code.is_some_and(|rc| rc != 0) {
            cmd_failed += 1;
            *fail_counts.entry(c.cmd.clone()).or_default() += 1;
        }
    }
    let mut sorted = cmds.to_vec();
    sorted.sort_by(|a, b| b.secs.cmp(&a.secs));
    sorted.truncate(5);

    let repeat_failures: Vec<String> = fail_counts
        .into_iter()
        .filter(|(_, count)| *count >= 2)
        .map(|(cmd, count)| format!("{count}x failed: {cmd}"))
        .collect();
    (cmd_count, cmd_failed, sorted, repeat_failures)
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SlowCmdEntry {
    pub task_id: String,
    pub cmd: String,
    pub secs: u64,
    pub exit_code: Option<i32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SuiteCount {
    pub suite: String,
    pub count: u32,
}

/// Board-wide aggregate across `metrics.jsonl` runs; shares timing/friction field names with
/// `CardMetrics` so the UI can reuse the same phase-bar and friction-list renderer.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct MetricsSummary {
    pub runs: usize,
    pub outcomes: BTreeMap<String, u32>,
    pub total_s: u64,
    pub prepare_s: u64,
    pub implement_s: u64,
    pub verify_wait_s: u64,
    pub verify_s: u64,
    pub fix_s: u64,
    pub review_s: u64,
    pub merge_s: u64,
    pub fix_rounds: u32,
    pub steps: u32,
    pub tokens: u64,
    pub cmd_count: u32,
    pub cmd_failed: u32,
    pub slowest_cmds: Vec<SlowCmdEntry>,
    pub repeat_failures: Vec<String>,
    pub uncached_suites: Vec<SuiteCount>,
}

pub fn summarize(entries: &[CardMetrics]) -> MetricsSummary {
    let mut s = MetricsSummary {
        runs: entries.len(),
        ..Default::default()
    };
    let mut all_slow: Vec<SlowCmdEntry> = Vec::new();
    let mut uncached_counts: BTreeMap<String, u32> = BTreeMap::new();
    for m in entries {
        *s.outcomes.entry(m.outcome.clone()).or_default() += 1;
        s.total_s += m.total_s;
        s.prepare_s += m.prepare_s;
        s.implement_s += m.implement_s;
        s.verify_wait_s += m.verify_wait_s;
        s.verify_s += m.verify_s;
        s.fix_s += m.fix_s;
        s.review_s += m.review_s;
        s.merge_s += m.merge_s;
        s.fix_rounds += m.fix_rounds;
        s.steps += m.steps;
        s.tokens += m.tokens;
        s.cmd_count += m.cmd_count;
        s.cmd_failed += m.cmd_failed;
        for c in &m.slowest_cmds {
            all_slow.push(SlowCmdEntry {
                task_id: m.task_id.clone(),
                cmd: c.cmd.clone(),
                secs: c.secs,
                exit_code: c.exit_code,
            });
        }
        for r in &m.repeat_failures {
            s.repeat_failures.push(format!("{}: {r}", m.task_id));
        }
        for sc in &m.uncached_suites {
            *uncached_counts.entry(sc.suite.clone()).or_default() += sc.count;
        }
    }
    all_slow.sort_by(|a, b| b.secs.cmp(&a.secs));
    all_slow.truncate(10);
    s.slowest_cmds = all_slow;
    let mut suites: Vec<SuiteCount> = uncached_counts
        .into_iter()
        .map(|(suite, count)| SuiteCount { suite, count })
        .collect();
    suites.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.suite.cmp(&b.suite)));
    s.uncached_suites = suites;
    s
}

pub fn print_report(orch_dir: &Path, json_out: bool) -> Result<()> {
    let all = load_all(orch_dir);
    if json_out {
        println!("{}", serde_json::to_string_pretty(&summarize(&all))?);
        return Ok(());
    }
    if all.is_empty() {
        println!("No completed card metrics recorded yet ({}).", metrics_path(orch_dir).display());
        return Ok(());
    }
    println!(
        "{:<22} {:<8} {:>6} {:>6} {:>6} {:>6} {:>6} {:>5} {:>7} {:>5}",
        "Task", "Outcome", "Impl", "Verify", "Fix", "Rev", "Total", "Turns", "Tokens", "FailC"
    );
    println!("{}", "-".repeat(90));
    for m in &all {
        println!(
            "{:<22} {:<8} {:>5}s {:>5}s {:>5}s {:>5}s {:>5}s {:>5} {:>6}k {:>5}",
            m.task_id,
            m.outcome,
            m.implement_s,
            m.verify_s,
            m.fix_s,
            m.review_s,
            m.total_s,
            m.steps,
            m.tokens / 1000,
            m.cmd_failed
        );
    }
    let summary = summarize(&all);
    if !summary.slowest_cmds.is_empty() {
        println!("\nTop Slowest Commands:");
        for c in &summary.slowest_cmds {
            let rc = c.exit_code.map(|x| format!("rc={x}")).unwrap_or_else(|| "rc=?".into());
            println!("  {:>4}s  {:<18} ({rc}) {}", c.secs, c.task_id, c.cmd);
        }
    }
    if !summary.repeat_failures.is_empty() {
        println!("\nRepeat-Failure Friction Loops:");
        for msg in &summary.repeat_failures {
            println!("  {msg}");
        }
    }
    if !summary.uncached_suites.is_empty() {
        println!("\nUncached Suites Dragging Verify:");
        for sc in &summary.uncached_suites {
            println!("  {}x  {}", sc.count, sc.suite);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{CmdTiming, SuiteCount, record_uncached_suites, summarize_commands};

    #[test]
    fn summarizes_slowest_and_repeat_failures_and_uncached() {
        let cmds = vec![
            CmdTiming { cmd: "wc-dev lint".into(), secs: 2, exit_code: Some(0) },
            CmdTiming { cmd: "test_jobs.py".into(), secs: 15, exit_code: Some(1) },
            CmdTiming { cmd: "test_jobs.py".into(), secs: 14, exit_code: Some(1) },
            CmdTiming { cmd: "verify --changed".into(), secs: 88, exit_code: Some(0) },
        ];
        let (cnt, failed, slow, rep) = summarize_commands(&cmds);
        assert_eq!(cnt, 4);
        assert_eq!(failed, 2);
        assert_eq!(slow[0].cmd, "verify --changed");
        assert_eq!(rep, vec!["2x failed: test_jobs.py"]);

        let mut uncached: Vec<SuiteCount> = Vec::new();
        record_uncached_suites(
            &mut uncached,
            "ok test_a.py 1.0s\ntest_a.py uncached: unrecorded process\ntest_b.py uncached: external\n",
        );
        record_uncached_suites(&mut uncached, "test_a.py uncached: second round\n");
        assert_eq!(uncached.len(), 2);
        assert_eq!(uncached[0].suite, "test_a.py");
        assert_eq!(uncached[0].count, 2);
        assert_eq!(uncached[1].suite, "test_b.py");
        assert_eq!(uncached[1].count, 1);
    }

    #[test]
    fn record_merge_outcome_promotes_latest_ready_and_accumulates_wait_and_merge_time() {
        use super::{CardMetrics, append, load_all, record_merge_outcome, summarize};
        let dir = std::env::temp_dir().join(format!("wc-orch-metrics-merge-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let entry = CardMetrics {
            ts: 100,
            task_id: "card-a".into(),
            worker: "astra".into(),
            outcome: "ready".into(),
            total_s: 200,
            prepare_s: 5,
            implement_s: 100,
            verify_wait_s: 45,
            verify_s: 50,
            fix_s: 0,
            review_s: 0,
            merge_s: 0,
            fix_rounds: 0,
            steps: 10,
            tokens: 500_000,
            cmd_count: 5,
            cmd_failed: 0,
            slowest_cmds: vec![],
            repeat_failures: vec![],
            uncached_suites: vec![],
        };
        append(&dir, &entry).unwrap();
        record_merge_outcome(&dir, "card-a", "merged", 18).unwrap();
        let all = load_all(&dir);
        assert_eq!(all.len(), 1);
        assert_eq!(all[0].outcome, "merged");
        assert_eq!(all[0].merge_s, 18);
        assert_eq!(all[0].total_s, 218);
        let sum = summarize(&all);
        assert_eq!(sum.outcomes.get("merged").copied(), Some(1));
        assert_eq!(sum.verify_wait_s, 45);
        assert_eq!(sum.merge_s, 18);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
