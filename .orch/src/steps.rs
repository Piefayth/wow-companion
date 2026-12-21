//! Windows steps run from an isolated checkout of the commit orch supplies.
use serde_json::{Value, json};
use std::{env, path::Path, process::Command};

pub fn plan(question: &Value) -> Value {
    let step = |name: &str| json!({"name": name, "needs": ["windows"]});
    let steps = if question["request"] == "landed" {
        let mut steps = vec![step("checkout")];
        let changed = question["changed"].as_array().expect("changed paths");
        if changed.iter().any(|p| p.as_str().is_some_and(|p| p.starts_with("addon/"))) {
            steps.push(step("addons"));
        }
        steps
    } else {
        vec![step("lint"), step("tests")]
    };
    json!({"steps": steps})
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
