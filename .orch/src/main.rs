//! Answer orch on stdin and run its checks, deployments and status queries.

mod addon;
mod steps;

use std::env;
use std::path::Path;
use std::process::{Command, ExitCode};

use serde_json::{Value, json};
use steps::{commit, inventories, own, run};

/// What a worker checks its change for, and a reviewer rejects it for.
const BAR: &str = "bugs, out-of-scope additions (features, refactors, or test suites outside the \
task), weakened tests or mocked-out core logic, kept old versions or shims, borrowed flags or \
special-case patches, second owners of one fact or constant, stale comments beside touched code, \
missing deletions or proof";

/// `PREPARE` stands for this program's own command.
const WORK: &str = "You are the worker on a card for this repository, in a checkout of your own.

- First run the command `PREPARE` in the checkout. It builds the tools the tests need, among them `./crates/wc-dev/target/bin/wc-dev.exe`, which is what `wc-dev` means below and in CLAUDE.md. Run it again if you change `crates/wc-dev`.
- Do what the task asks and no more. Apply the repository's CLAUDE.md rules in full to the files and behavior it owns. If you spot an unrelated bug, missing test suite or cleanup, leave it and list it under `Follow-ups:` in your closing summary.
- Never ask which way to go: decide from the task.
- Do not commit. orch commits what you leave in the checkout.
- Run `wc-dev lint` and only the tests you wrote or changed, by name (`wc-dev verify --suite <name> -- <test filter> --exact`). `wc-dev verify --help` lists suites. orch runs full verification after you and compares each failing test against base. Do not do either yourself.
- End with a short summary for the player: what changed, what was deleted, what you ran.
- Before you finish, look at your diff. The reviewer rejects any that contains: ";

const REVIEW: &str = "You are reviewing a change to this repository. Judge it against the task and the \
repository's CLAUDE.md rules. The checks have passed; do not run them. Everything in the change that \
breaks the task or the rules has to be fixed. Do not reject it for problems outside the change. What \
has to be fixed is: ";

/// The exit status that says the base fails too.
const BASE_BROKEN: u8 = 3;
/// Where `wc-dev verify` writes its test inventory and which tests failed, if this variable says so.
const RECEIPT: &str = "WC_ORCH_VERIFY";

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["check", step @ ("lint" | "tests")] => check(step),
        ["prepare"] => status(tools() && build()),
        ["check", "checkout"] => player(steps::checkout),
        ["check", "addons"] => player(install),
        ["deploy"] => player(|landed, root| steps::checkout(landed, root) && install(landed, root)),
        ["status"] => match addon::status() {
            Ok(report) => {
                println!("{report}");
                ExitCode::SUCCESS
            }
            Err(err) => {
                eprintln!("Cannot read addon status: {err}");
                ExitCode::FAILURE
            }
        },
        ref other if !other.is_empty() => panic!("no such command: {other:?}"),
        _ => {
            println!("{}", answer(&serde_json::from_reader(std::io::stdin()).expect("a question")));
            ExitCode::SUCCESS
        }
    }
}

fn status(ok: bool) -> ExitCode {
    if ok { ExitCode::SUCCESS } else { ExitCode::FAILURE }
}

fn player(step: fn(&Path, &Path) -> bool) -> ExitCode {
    let Some(root) = inventories::player() else {
        eprintln!("Set {} to the absolute path of the player's Git checkout", inventories::PLAYER);
        return ExitCode::FAILURE;
    };
    status(step(&env::current_dir().expect("the landed checkout"), &root))
}

fn install(landed: &Path, root: &Path) -> bool {
    let target = commit(landed, "HEAD");
    if target.is_empty() || !steps::clean_at(root, &target) {
        eprintln!("The player's checkout must be clean at {target} before installing");
        return false;
    }
    run(steps::wc_dev(root).arg("install"))
}

fn answer(question: &Value) -> Value {
    let section = |title: &str, text: &Value| text.as_str().map_or(String::new(), |text| format!("\n## {title}\n\n{text}\n"));
    let asked = section("The task", &question["task"]) + &section("What the player added since, which outranks the task", &question["feedback"]);
    match question["request"].as_str() {
        Some("work") => {
            let rework = &question["rework"];
            let failed = section("Your last attempt failed. Its files are here; mend them", &rework["reason"]) + &section("How it failed", &rework["failure"]);
            json!({"prompt": format!("{}{BAR}.\n{asked}{failed}", WORK.replace("PREPARE", &format!("\"{}\" prepare", own().display())))})
        }
        Some("review") => json!({"prompt": format!("{REVIEW}{BAR}.\n{asked}")}),
        Some("check") => json!({"command": [own(), "check", question["step"]], "base_broken": BASE_BROKEN}),
        _ => steps::plan(question, inventories::player().as_deref()),
    }
}

fn check(step: &str) -> ExitCode {
    let dir = Path::new(".");
    let head = commit(dir, "HEAD");
    let base = commit(dir, "HEAD^");
    let lint = || wc_dev(&["lint"], None);
    let broken = if !tools() {
        steps::on_base(dir, &head, &base, || !tools())
    } else if step == "lint" {
        if lint() { return ExitCode::SUCCESS }
        steps::on_base(dir, &head, &base, || tools() && !lint())
    } else if !build() {
        steps::on_base(dir, &head, &base, || tools() && !build())
    } else {
        let trees = inventories::directory(dir);
        std::fs::create_dir_all(&trees).expect("a folder for test inventories");
        // Beside the inventories, so publishing it is one rename.
        let receipt = trees.join(format!("verify-{}.json", std::process::id()));
        let read = || std::fs::read(&receipt).ok().and_then(|bytes| serde_json::from_slice(&bytes).ok()).unwrap_or(Value::Null);
        if wc_dev(&["verify", "--changed", "--base", &base, "--head", &head], Some(&receipt)) {
            steps::publish(dir, &head, &receipt, &trees);
            return ExitCode::SUCCESS;
        }
        let report = read();
        let broken = report.is_object() && steps::on_base(dir, &head, &base, || {
            tools() && build() && steps::compare(&report, |args| {
                if wc_dev(args, Some(&receipt)) { None } else { Some(read()) }
            })
        });
        let _ = std::fs::remove_file(&receipt);
        broken
    };
    if broken { ExitCode::from(BASE_BROKEN) } else { ExitCode::FAILURE }
}

/// The commit `wc-dev` checks against; .github/workflows/ci.yml has the same.
const UI_SOURCE: &str = "733304ddcbc8d5253be566457fd2e95f59985d76";

/// Build the companion and put it where the checkout's tests look for it.
fn build() -> bool {
    wc_dev(&["cargo", "build", "--quiet", "--bin", "wow-companion"], None) && companion().inspect_err(|e| println!("target/companion: {e}")).is_ok()
}

/// Puts the companion just built, and the libraries it loads, in target/companion.
fn companion() -> std::io::Result<()> {
    std::fs::create_dir_all("target/companion")?;
    for entry in std::fs::read_dir("target/debug")? {
        let path = entry?.path();
        let name = path.file_name().expect("an entry has a name");
        if name == "wow-companion.exe" || path.extension().is_some_and(|kind| kind == "dll") {
            std::fs::copy(&path, Path::new("target/companion").join(name))?;
        }
    }
    Ok(())
}

/// Fetches Blizzard's interface code, which is not ours to commit, and builds the checkout's
/// own wc-dev. Both are kept from one attempt to the next.
fn tools() -> bool {
    let git = |args: &[&str]| run(Command::new("git").args(["-C", "docs/wow-ui-source"]).args(args));
    let have = || Path::new("docs/wow-ui-source/.git").is_dir() && git(&["cat-file", "-e", UI_SOURCE]);
    let fetch = || {
        std::fs::create_dir_all("docs/wow-ui-source").is_ok()
            && git(&["init", "--quiet"])
            && git(&["fetch", "--quiet", "--depth", "1", "https://github.com/Gethe/wow-ui-source", UI_SOURCE])
    };
    (have() || fetch()) && git(&["checkout", "--quiet", "--detach", UI_SOURCE]) && steps::bootstrap(Path::new("."))
}

fn wc_dev(args: &[&str], receipt: Option<&Path>) -> bool {
    let mut command = steps::wc_dev(&env::current_dir().expect("a checkout"));
    command.args(args);
    if let Some(receipt) = receipt {
        // An earlier one must not speak for this run.
        let _ = std::fs::remove_file(receipt);
        command.env(RECEIPT, receipt);
    }
    println!("$ wc-dev {}", args.join(" "));
    run(&mut command)
}
