//! Plan Windows checks and deployments, publish test inventories and update the player's checkout.
#[path = "../shared/cargo_inputs.rs"]
mod cargo_inputs;
#[path = "../shared/inventories.rs"]
pub mod inventories;

use serde_json::{Value, json};
use std::{collections::BTreeSet, env, fs, io, path::Path, process::Command};

pub fn commit(dir: &Path, name: &str) -> String {
    let out = Command::new("git").current_dir(dir).args(["rev-parse", "--verify", name]).output().expect("git runs");
    String::from_utf8(out.stdout).expect("a commit id").trim().to_owned()
}

/// Whether `dir` has `head` checked out without edits to tracked files.
pub fn clean_at(dir: &Path, head: &str) -> bool {
    commit(dir, "HEAD") == head && run(Command::new("git").current_dir(dir).args(["diff", "--quiet", "HEAD", "--"]))
}

/// Publish a passing run's receipt in `trees` under the tree it checked. `wc-dev verify` writes
/// none when nothing changed, and a checkout that a check dirtied does not speak for its tree.
pub fn publish(dir: &Path, head: &str, receipt: &Path, trees: &Path) {
    if !receipt.is_file() { return }
    let published = if clean_at(dir, head) {
        fs::rename(receipt, trees.join(commit(dir, "HEAD^{tree}")))
    } else {
        Err(std::io::Error::other(format!("the checks left the checkout different from {head}")))
    };
    if let Err(err) = published {
        eprintln!("Test inventory not published: {err}");
        let _ = fs::remove_file(receipt);
    }
}

/// Run a comparison in orch's disposable checkout, even if a check dirtied tracked files.
pub fn on_base(dir: &Path, head: &str, base: &str, check: impl FnOnce() -> bool + std::panic::UnwindSafe) -> bool {
    let switch = |rev: &str| run(Command::new("git").current_dir(dir)
        .args(["checkout", "--quiet", "--force", "--detach", rev]));
    if head.is_empty() || base.is_empty() { return false }
    println!("\nChecking failures on base {base}");
    let result = std::panic::catch_unwind(|| switch(base) && check());
    let restored = switch(head);
    result.unwrap_or_else(|panic| std::panic::resume_unwind(panic)) && restored
}

/// A failed probe must identify the same check or test. Run every probe for the report, but tests
/// refused the simulator pack fail or pass together: the first that base passes or refuses it too
/// speaks for all.
pub fn compare(report: &Value, mut retry: impl FnMut(&[&str]) -> Option<Value>) -> bool {
    let (Some(named), Some(checks)) = (report["failed"].as_object(), report["checks"].as_object()) else { return false };
    let mut broken = !named.is_empty() || !checks.is_empty();
    let mut record = |name: &str, also: bool| {
        println!("{name}: {}", if also { "also fails on base" } else { "does not fail on base" });
        broken &= also;
    };
    let has = |suites: &Value, suite: &str, test: &Value| suites[suite].as_array().is_some_and(|tests| tests.contains(test));
    let refused_in = |report: &Value, suite: &str, test: &Value| {
        report["refused"].as_object().is_some_and(|reasons| reasons.values().any(|suites| has(suites, suite, test)))
    };
    let mut probe = |suite: &str, test: &Value| {
        let name = test.as_str().expect("a test's name");
        retry(&["verify", "--suite", suite, "--", name, "--exact"])
    };
    for (reason, suites) in report["refused"].as_object().into_iter().flatten() {
        let mut tests = suites.as_object().into_iter().flatten()
            .flat_map(|(suite, tests)| tests.as_array().into_iter().flatten().map(move |test| (suite, test)));
        let count = tests.clone().count();
        // One that base lacks, or that fails there for a reason of its own, says nothing of the others.
        let mut each = true;
        let all = tests.find_map(|(suite, test)| {
            let Some(base) = probe(suite, test) else { return Some(false) };
            each &= has(&base["failed"], suite, test);
            refused_in(&base, suite, test).then_some(true)
        });
        record(&format!("{count} tests without the simulator pack ({reason})"), all.unwrap_or(each));
    }
    for (suite, tests) in named {
        let Some(tests) = tests.as_array().filter(|tests| !tests.is_empty()) else { return false };
        for test in tests {
            if refused_in(report, suite, test) { continue }
            let Some(name) = test.as_str() else { return false };
            let also = probe(suite, test).is_some_and(|base| has(&base["failed"], suite, test));
            record(&format!("{suite} / {name}"), also);
        }
    }
    for (name, suites) in checks {
        let Some(suites) = suites.as_array() else { return false };
        let also = if suites.is_empty() {
            retry(&["lint"]).is_some()
        } else {
            let mut args = vec!["verify", "--strict"];
            for suite in suites {
                let Some(label) = suite.as_str() else { return false };
                args.extend(["--suite", label]);
            }
            retry(&args).is_some_and(|r| r["checks"].get(name).is_some())
        };
        record(name, also);
    }
    broken
}

pub fn own() -> std::path::PathBuf {
    env::current_exe().expect("its own path")
}

/// The paths in the checkout `player` that its companion was last built from.
fn companion(player: &Path) -> io::Result<BTreeSet<String>> {
    const EXE: &str = "target/companion/wow-companion.exe";
    let info = fs::read_to_string(player.join(EXE).with_extension("d"))?;
    let (targets, inputs) = cargo_inputs::parse_dep_info(&info)?;
    // Cargo's own spelling of the checkout, which its inputs share.
    let root = targets.first().and_then(|exe| exe.ancestors().nth(Path::new(EXE).components().count()))
        .ok_or_else(|| io::Error::other("dep-info names no companion"))?;
    let below = |root: &Path, files: Vec<std::path::PathBuf>| {
        let root = cargo_inputs::normalize(root) + "/";
        files.into_iter().filter_map(move |file| cargo_inputs::normalize(&file).strip_prefix(&root).map(String::from))
    };
    Ok(below(root, inputs).chain(below(player, cargo_inputs::unlisted(player)?)).collect())
}

/// `player` is the player's checkout, whose last companion build says what the companion is built from.
pub fn plan(question: &Value, player: Option<&Path>) -> Value {
    const NEEDS: [&str; 1] = ["windows"];
    const ADDON: &str = "addon";
    let step = |name: &str| json!({"name": name, "needs": NEEDS});
    let changed = || question["changed"].as_array().expect("changed paths");
    // Without a readable build to compare with, the install makes one.
    let install = || {
        let paths = || changed().iter().map(|p| p.as_str().expect("a changed path"));
        paths().any(|p| p.starts_with("addon/")) || !changed().is_empty()
            && player.and_then(|dir| companion(dir).ok()).is_none_or(|inputs| paths().any(|p| inputs.contains(p)))
    };
    match question["request"].as_str() {
        Some("plan") => json!({"steps": [step("lint"), step("tests")]}),
        Some("landed") => {
            let mut steps = vec![step("checkout")];
            if install() {
                steps.push(step("addons"));
            }
            json!({"steps": steps})
        }
        Some("deployments") => json!({"deployments": [{"name": ADDON, "needs": NEEDS, "deployable": true}]}),
        Some("deploy") if question["name"] == ADDON => {
            if changed().is_empty() || install() {
                json!({"command": [own(), "deploy"]})
            } else {
                json!({"command": [own(), "check", "checkout"]})
            }
        }
        Some("status") if question["name"] == ADDON => json!({"command": [own(), "status"]}),
        other => panic!("unknown plan: {other:?}"),
    }
}

pub fn run(command: &mut Command) -> bool {
    command.status().inspect_err(|e| eprintln!("{command:?}: {e}")).is_ok_and(|s| s.success())
}

pub fn bootstrap(dir: &Path) -> bool {
    run(Command::new("powershell").current_dir(dir)
        .args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "crates/wc-dev/bootstrap.ps1"]))
}

/// Put this checkout's tools first for child processes too.
pub fn wc_dev(dir: &Path) -> Command {
    let tools = dir.join("crates/wc-dev/target/bin");
    let path = env::join_paths([tools.clone()].into_iter().chain(env::split_paths(&env::var_os("PATH").unwrap_or_default()))).expect("a path");
    let mut command = Command::new(tools.join("wc-dev.exe"));
    command.current_dir(dir).env("PATH", path);
    command
}

pub fn checkout(landed: &Path, player: &Path) -> bool {
    // Only the landed wc-dev knows the new hook. The player's tools follow the fast-forward.
    bootstrap(landed)
        && run(wc_dev(landed).arg("land").arg(player))
        && bootstrap(player)
}
