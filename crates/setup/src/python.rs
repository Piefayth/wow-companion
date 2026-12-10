//! The agents' Python: `python` on PATH, 3.10 or newer, and the packages the shipped
//! tools import (tools/requirements.txt), installed with pip on the player's press into
//! the tools' own folder (tools/game.py's `PACKAGES`): the tools run under `python -I`,
//! which never reads the user's site-packages, where `pip install --user` would put them.
//! Nothing is recorded: each opening of the window asks Python again.

use std::{
    io::{BufRead, BufReader},
    os::windows::process::CommandExt,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{Arc, Mutex},
    thread,
};

pub const DOWNLOAD: &str = "https://www.python.org/downloads/";
const OLDEST: (u32, u32) = (3, 10);

#[derive(Clone, Default)]
pub enum Python {
    #[default]
    Checking,
    /// why the tools cannot run: not found, or too old
    Missing(String),
    /// its version, the tools' packages folder, and the requirements not in it yet
    Found { version: String, packages: String, lacking: Vec<String> },
    /// pip's output so far
    Installing { log: String },
    Failed { log: String },
}

fn python() -> Command {
    let mut command = Command::new("python");
    command.creation_flags(crate::NO_WINDOW);
    command
}

/// Asks Python for its version and the tools for what they lack, on a thread.
pub fn check(state: Arc<Mutex<Python>>, tools: PathBuf) {
    *state.lock().unwrap() = Python::Checking;
    thread::spawn(move || {
        let found = look(&tools);
        *state.lock().unwrap() = found;
    });
}

fn look(tools: &Path) -> Python {
    let asked = python().args(["-I", "-c", "import sys; print('%d.%d.%d' % sys.version_info[:3])"]).output();
    let version = match asked {
        Ok(out) if out.status.success() => String::from_utf8_lossy(&out.stdout).trim().to_string(),
        // without Python, Windows' own python.exe only offers the Microsoft Store
        _ => return Python::Missing("Python was not found.".into()),
    };
    let mut parts = version.split('.').map(|part| part.parse::<u32>().unwrap_or(0));
    if (parts.next().unwrap_or(0), parts.next().unwrap_or(0)) < OLDEST {
        return Python::Missing(format!("Python {version} is too old: the tools need {}.{} or newer.", OLDEST.0, OLDEST.1));
    }
    match python().arg("-I").arg(tools.join("guard.py")).arg(tools.join("game.py")).arg("packages").output() {
        Ok(out) if out.status.success() => {
            let text = String::from_utf8_lossy(&out.stdout).into_owned();
            let mut lines = text.lines();
            let packages = lines.next().unwrap_or_default().to_string();
            let lacking = lines.next().unwrap_or_default().split_whitespace().map(str::to_string).collect();
            Python::Found { version, packages, lacking }
        }
        Ok(out) => Python::Failed { log: String::from_utf8_lossy(&out.stderr).into_owned() },
        Err(err) => Python::Failed { log: err.to_string() },
    }
}

/// pip installs tools/requirements.txt into the packages folder, its output shown as it
/// comes; then Python is asked again.
pub fn install(state: Arc<Mutex<Python>>, tools: PathBuf, packages: String) {
    *state.lock().unwrap() = Python::Installing { log: String::new() };
    thread::spawn(move || {
        let spawned = python()
            .arg("-I").arg(tools.join("guard.py")).args(["-m", "pip", "install", "--disable-pip-version-check", "--no-input", "--upgrade", "--target"])
            .arg(&packages)
            .arg("-r")
            .arg(tools.join("requirements.txt"))
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn();
        let mut child = match spawned {
            Ok(child) => child,
            Err(err) => {
                *state.lock().unwrap() = Python::Failed { log: err.to_string() };
                return;
            }
        };
        let follow = |pipe: Box<dyn std::io::Read + Send>, state: Arc<Mutex<Python>>| {
            thread::spawn(move || {
                for line in BufReader::new(pipe).lines().map_while(Result::ok) {
                    if let Python::Installing { log } = &mut *state.lock().unwrap() {
                        log.push_str(&line);
                        log.push('\n');
                    }
                }
            })
        };
        let out = follow(Box::new(child.stdout.take().unwrap()), Arc::clone(&state));
        let err = follow(Box::new(child.stderr.take().unwrap()), Arc::clone(&state));
        let _ = (out.join(), err.join());
        let ok = child.wait().is_ok_and(|status| status.success());
        let log = match &*state.lock().unwrap() {
            Python::Installing { log } => log.clone(),
            _ => String::new(),
        };
        *state.lock().unwrap() = if ok { look(&tools) } else { Python::Failed { log } };
    });
}
