//! Headless Claude Code runs from the repository on the player's subscription. Its hook
//! configuration lives beside the job's stdin. Each round reads fresh system prompt files
//! and receives its reply schema and message as stream-JSON frames on stdin.

use std::{io, path::Path, process::Command};
use super::{Engine, Reader, Turn};
use crate::agent::{AUTOCOMPACT_PCT, ROUND_ENV, schema};

mod stream;

/// Every tool that works in a turn that ends with its answer. Left out, each
/// definition costing every call: what waits or schedules past the turn
/// (Monitor, ScheduleWakeup, the Cron tools, RemoteTrigger, PushNotification;
/// background work is refused anyway, hook.rs, so TaskStop), worktrees,
/// notebooks, the review reporter, design sync, Workflow, Skill (the skills are
/// office documents, browsers and the like), LSP. Measured: 48.7k tokens before
/// the first word with all 29, 37.9k with these (2026-11-13). All of them are
/// loaded from the start (ENABLE_TOOL_SEARCH=false, below), so no ToolSearch: a
/// deferred WebSearch or WebFetch cost a round trip to load, 17 times.
const TOOLS: [&str; 12] =
    ["Task", "Bash", "PowerShell", "Read", "Edit", "Write", "Glob", "Grep", "WebFetch", "WebSearch", "SendMessage", "ListAgents"];

pub(super) const DEFAULT_MODEL: &str = "opus";
const DEFAULT_EFFORT: &str = "medium";

pub(super) struct Claude;

impl Engine for Claude {
    fn catalog(&self) -> super::Catalog {
        super::Catalog {
            cli: "claude", label: "Claude", icon: "Model-Claude-1",
            models: &[("", "Default"), ("sonnet", "Sonnet"), ("opus", "Opus")],
            variants: &[],
            efforts: &["low", "medium", "high"], default_effort: Some(DEFAULT_EFFORT),
        }
    }

    fn differences(&self) -> &'static str { "runs headless with the player's signed-in subscription" }
    fn compacts(&self) -> bool { true }

    fn start(&self, turn: &mut Turn) -> io::Result<(Command, String)> {
        let mut cmd = command_of(&wow_companion_settings::platform::claude()?, turn.folder, turn.exe, turn.launch.is_some())?;
        let model = turn.model.unwrap_or(DEFAULT_MODEL);
        let round = turn.round(model);
        let path = turn.folder.join("mcp.json");
        std::fs::write(&path, serde_json::json!({"mcpServers":turn.servers(&round)}).to_string())?;
        cmd.arg("--mcp-config").arg(path);
        if let Some(thread) = turn.state.thread.as_deref() {
            cmd.args(["--resume", thread]);
        }
        // A resumed conversation otherwise keeps the system prompt it began with.
        cmd.arg("--system-prompt-file").arg(turn.rules).args(["--system-prompt-snapshot", "off"])
            .arg("--append-system-prompt-file").arg(turn.appended);
        let limits = ["--model", model, "--max-turns", turn.turns];
        let formats = ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json"];
        // Keep the CLI invocation order for each kind of round.
        if turn.thinking {
            cmd.args(["--effort", "high"]).args(limits).args(formats);
        } else {
            cmd.args(["--effort", turn.effort.unwrap_or(DEFAULT_EFFORT)]).args(formats).args(limits);
        }
        cmd.env(ROUND_ENV, round);
        Ok((cmd, claude_input(turn.message)))
    }

    fn stream(&self) -> Box<dyn Reader> {
        Box::new(stream::Stream::new())
    }

    fn thinking_log(&self, stream: String) -> String {
        stream::kept(&stream)
    }
}

/// Shared CLI options for a print-mode turn, including npm's Windows launcher.
fn command_of(claude: &Path, dir: &Path, exe: &Path, followups: bool) -> io::Result<Command> {
    let mut claude = Command::new(claude);
    let settings = dir.join("hooks.json");
    std::fs::write(&settings, crate::hook::settings(exe, followups))?;
    claude.arg("--settings").arg(settings);
    claude.env("WOW_COMPANION_EXE", exe);
    // a conversation compacts at a fifth of the window (about 200k tokens of
    // 1M) rather than near its end, where an agent works worse and every step
    // rereads it all (measured: honoured by --print on a resumed session)
    claude.env("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE", AUTOCOMPACT_PCT.to_string());
    // every tool's definition up front: a dozen tools need no deferring
    claude.env("ENABLE_TOOL_SEARCH", "false");
    // no CLAUDE.md loaded by the CLI: the repo's is the developers', and the agent's rules
    // are its system prompt (game code: docs/game-code-rules.md); the user's own file
    // reaches the conversations settings name, on every engine alike, through the appended
    // prompt (player_rules)
    claude.env("CLAUDE_CODE_DISABLE_CLAUDE_MDS", "1");
    // the message goes on stdin (a file, src/runs.rs)
    claude.arg("--print");
    // the repository root: docs, this code, the addon
    claude.current_dir(wow_companion_settings::home());
    claude
        // no prompts: nothing should ever block on a prompt nobody is at the
        // keyboard to answer
        .arg("--dangerously-skip-permissions")
        .args(["--tools", &TOOLS.join(",")])
        // Only the round's explicit MCP config. --tools selects built-ins.
        .arg("--strict-mcp-config")
        // The reader accepts thinking deltas only from this summarized stream.
        .args(["--thinking-display", "summarized", "--include-partial-messages"]);
    Ok(claude)
}

/// Claude's stream initialization carries the schema on stdin, including through npm's
/// Windows batch launcher, whose expanded command line is limited to 8,191 characters.
fn claude_input(message: &str) -> String {
    let initialize = serde_json::json!({"type":"control_request","request_id":"init",
        "request":{"subtype":"initialize","jsonSchema":schema()}});
    let user = serde_json::json!({"type":"user","message":{"role":"user","content":message}});
    format!("{initialize}\n{user}\n")
}

#[cfg(test)]
mod tests {
    use crate::{agent::Session, conversation::Conversation, runs};
    use std::fs;

    #[cfg(windows)]
    #[test]
    fn takeover_uses_the_rounds_recorded_engine_and_prompt_state() {
        let cli = r#"
const args = process.argv.slice(2);
console.log('{"type":"stream_event","event":{}}');
console.log(JSON.stringify({type: 'system', subtype: 'init', model: 'm'}));
console.log(JSON.stringify({type: 'assistant', message: {usage: {input_tokens: 120}}}));
console.log(JSON.stringify({type: 'result', session_id: args[args.indexOf('--effort') + 1],
    modelUsage: {m: {contextWindow: 1000}}, structured_output: {say: args[args.indexOf('--model') + 1], steps: []}}));
"#;
        let files = [("cli.js", cli), ("claude.cmd", "@node \"%~dp0cli.js\" %*\r\n")];
        let (out, own) = super::super::tests::in_own_companion("agent::engine::claude::tests::take_over", &files);
        fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "run by takeover_uses_the_rounds_recorded_engine_and_prompt_state with an isolated CLI"]
    fn take_over() {
        if std::env::var_os(super::super::tests::OWN).is_none() { return; }
        let dir = wow_companion_settings::made_dir().unwrap();
        let settings = dir.join("settings.toml");
        let configured = "agent_cli_l1 = \"claude\"\nagent_model_l1 = \"turn-model\"\nagent_effort_l1 = \"low\"\n";
        fs::write(&settings, configured).unwrap();
        let mut session = Session::resumed_slot("l1");
        session.model = "session-default".into();
        let notes = crate::data::notes_file("l1");
        fs::create_dir_all(notes.parent().unwrap()).unwrap();
        fs::write(&notes, "remember this").unwrap();
        let run = session.start(41, 1, "hello", None).unwrap();
        assert_eq!(run.engine, "claude");
        assert_eq!(Conversation::load("claude", "l1").unwrap(), Conversation::default());
        fs::write(&settings, "agent_cli_l1 = \"unavailable\"\n").unwrap();
        assert!(session.finish(&run, |_| {}, || true).unwrap().is_none());

        let mut recovered = runs::left().pop().unwrap();
        let mut session = Session::resumed_slot("l1");
        let reply = session.finish(&recovered, |_| {}, || false).unwrap().unwrap();
        assert_eq!(reply.say, "turn-model");
        let context = session.context.as_mut().unwrap();
        assert_eq!((context.tokens, context.window), (120, 1000));
        context.answered -= crate::agent::IDLE_COMPACT;
        assert!(!session.idle_compaction_due(), "the selected engine changed");
        let state = Conversation::load("claude", "l1").unwrap();
        assert_eq!(state.thread.as_deref(), Some("low"));
        assert!(state.rules_seen.is_some());
        assert_eq!(state.notes.as_ref().unwrap().requests, 1);
        session.finish(&recovered, |_| {}, || false).unwrap().unwrap();
        assert_eq!(Conversation::load("claude", "l1").unwrap(), state, "replay cannot advance the prompt stamps twice");

        recovered.engine = "unknown".into();
        assert!(session.finish(&recovered, |_| {}, || false).err().unwrap().to_string().contains("unknown"));
        fs::write(&settings, configured).unwrap();
        let context = session.context.as_mut().unwrap();
        context.answered -= crate::agent::IDLE_COMPACT;
        assert!(session.idle_compaction_due());
        let context = session.context.as_mut().unwrap();
        (context.tokens, context.window) = (10, 200);
        session.thinking = "thinking-model".into();
        let thinking = session.start_thinking(42, "consider", "next request").unwrap();
        assert!(matches!(runs::left().into_iter().find(|r| r.job == thinking.job).unwrap().phase,
            runs::Phase::Thinking { then } if then == "next request"));
        let reply = session.finish(&thinking, |_| {}, || false).unwrap().unwrap();
        assert_eq!(reply.say, "thinking-model");
        let context = session.context.as_ref().unwrap();
        assert_eq!((context.tokens, context.window), (10, 200));
        assert_eq!(Conversation::load("claude", "l1").unwrap(), state);
        let log = fs::read_to_string(dir.join("think-l1.log")).unwrap();
        assert!(log.starts_with("\n=== thinking time, job 42 ===\n"));
        assert!(log.contains("thinking-model") && !log.contains("stream_event"));
        fs::write(&settings, "agent_cli_l1 = \"unavailable\"\n").unwrap();
        assert!(session.start(42, 1, "next request", None).is_err());
        let latest = || runs::left().into_iter().find(|r| r.job == 42).unwrap();
        assert!(matches!(latest().phase, runs::Phase::Thinking { then } if then == "next request"));
        fs::write(&settings, configured).unwrap();
        let next = session.start(42, 1, "next request", None).unwrap();
        let published = latest();
        assert!(published.same_process(&next));
        assert_eq!((published.round, published.engine.as_str()), (1, "claude"));
        assert!(matches!(published.phase, runs::Phase::Turn(s) if s.thread.as_deref() == Some("low")));
        assert!(matches!(&next.phase, runs::Phase::Turn(s) if s.notes.as_ref().unwrap().requests == 2));
        session.finish(&next, |_| {}, || false).unwrap().unwrap();
        session.forget_on("claude").unwrap();
        let fresh = session.start(44, 0, "start again", None).unwrap();
        assert!(matches!(&fresh.phase, runs::Phase::Turn(s) if s.thread.is_none() && s.notes.as_ref().unwrap().requests == 1));
        crate::runs::follow(&fresh, || false, |_| {}).unwrap();
        assert_eq!(Conversation::load("claude", "l1").unwrap(), Conversation::default());
    }

    #[cfg(windows)]
    #[test]
    fn handover_between_thinking_and_turn_and_during_continuation_preserves_settings() {
        let cli = r#"
const args = process.argv.slice(2);
const value = key => args[args.indexOf(key) + 1];
const check = require('node:assert/strict');
check.ok(args.includes('--strict-mcp-config'));
check.ok(args.includes('--mcp-config'));
{
  const {mcpServers} = JSON.parse(require('fs').readFileSync(value('--mcp-config')));
  check.deepEqual(Object.keys(mcpServers), ['wow_companion']);
  const {command, args: argv, env} = mcpServers.wow_companion;
  check.equal(command, process.env.WOW_COMPANION_EXE);
  check.deepEqual(argv, ['mcp']);
  check.equal(env.WOW_COMPANION_SLOT, process.env.WOW_COMPANION_SLOT);
  check.equal(env.WOW_COMPANION_ROUND, process.env.WOW_COMPANION_ROUND);
  check.equal(env.WOW_COMPANION_LAUNCH, process.env.WOW_COMPANION_LAUNCH);
  check.equal(!!env.WOW_COMPANION_LAUNCH, value('--effort') !== 'high');
}
const result = {type:'result',session_id:'same-thread'};
check.equal(value('--effort'), process.env.WOW_COMPANION_LAUNCH ? 'low' : 'high');
if (value('--effort') === 'low' && !args.includes('--resume')) result.subtype = 'error_max_turns';
else result.structured_output = {say:value('--model'),steps:[]};
console.log(JSON.stringify(result));
"#;
        let files = [("cli.js", cli), ("claude.cmd", "@node \"%~dp0cli.js\" %*\r\n")];
        let (out, own) = super::super::tests::in_own_companion("agent::engine::claude::tests::round_handover", &files);
        fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}\n{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "run in an isolated companion by handover_between_thinking_and_turn_and_during_continuation_preserves_settings"]
    fn round_handover() {
        if std::env::var_os(super::super::tests::OWN).is_none() { return; }
        use crate::{agent::execution, jobs::Sender, ledger::{self, Submission, Work}, message::State};
        let dir = wow_companion_settings::made_dir().unwrap();
        let settings = dir.join("settings.toml");
        let ui = crate::session::Session { account: None, loads: 0, game: None, began: 0, actions: Default::default() };
        let reopen = || {
            let left = runs::left();
            let ids: Vec<_> = left.iter().filter_map(runs::Run::request).collect();
            let (lines, slots) = ledger::open(&ui, true, &ids, &Default::default(),
                ledger::Outlet { retire: |_,_,_| {}, rewrite: |_, _| Ok(()), post: |_, _| {}, numbered: |_| {} }).unwrap();
            assert!(lines.is_empty());
            slots
        };
        assert!(reopen().is_empty());
        let cancelled = ledger::submit(Submission::Claim("cancel"), "r1", Sender::Player, "stop").unwrap();
        ledger::begin("r1").unwrap();
        execution::cancel("r1", cancelled).unwrap();
        let mut stopped = Session::resumed_slot("r1");
        assert!(stopped.start(cancelled, 0, "stop", None).is_err());
        assert!(runs::left().is_empty());
        assert!(reopen().is_empty());
        assert_eq!(ledger::state("r1", cancelled)[0].2, State::Cancelled);

        for slot in ["l1", "l2"] {
            fs::write(&settings, format!("agent_effort_{slot} = \"low\"\n")).unwrap();
            let mut session = Session::resumed_slot(slot);
            session.model = "original".into();
            session.thinking = "thinking".into();
            let id = ledger::submit(Submission::Claim(slot), slot, Sender::Think, "hello").unwrap();
            let Some(Work::Launch { think: Some(note), said, .. }) = ledger::begin(slot).unwrap() else { panic!() };
            let thinking = session.start_thinking(id, &note, &said).unwrap();
            assert_eq!(session.finish(&thinking, |_| {}, || false).unwrap().unwrap().say, "thinking");
            fs::write(&settings, format!("agent_cli_{slot} = \"unavailable\"\nagent_effort_{slot} = \"medium\"\n")).unwrap();
            if slot == "l2" {
                let main = session.continue_round(&thinking, &said, None).unwrap();
                assert!(session.finish(&main, |_| {}, || false).unwrap().unwrap().out_of_steps);
                let continuation = session.continue_round(&main, "continue", None).unwrap();
                assert!(session.finish(&continuation, |_| {}, || true).unwrap().is_none());
            }
            assert_eq!(reopen(), [slot]);
            let mut next = Session::resumed_slot(slot);
            next.model = "changed".into();
            let delivered = std::cell::Cell::new(0);
            execution::begin(&dir, &mut next, |reply| {
                assert_eq!(reply.text, "original");
                assert_eq!(reply.job, Some((id, State::Answered)));
                assert!(reopen().is_empty(), "after commit the surviving stream has no work");
                delivered.set(delivered.get() + 1);
            }).unwrap();
            assert_eq!(delivered.get(), 1);
            let new_id = ledger::submit(Submission::Automatic, slot, Sender::Player, "new").unwrap();
            ledger::begin(slot).unwrap();
            let error = next.start(new_id, 0, "new request", None).err().unwrap();
            assert!(error.to_string().contains("unavailable"), "new work reads the new setting");
            execution::cancel(slot, new_id).unwrap();
        }
    }

    /// An npm install's claude.cmd (npm's own shim, running node) gets every argument
    /// the agents pass and the prompt on stdin exactly. Needs node on PATH, as an npm
    /// install does.
    #[cfg(windows)]
    #[test]
    fn an_npm_installs_claude_cmd_gets_the_agents_arguments_intact() {
        use std::io::Write;
        let dir = std::env::temp_dir().join(format!("wc-claude-cmd-{}", std::process::id()));
        let cli = dir.join("node_modules").join("fake");
        std::fs::create_dir_all(&cli).unwrap();
        std::fs::write(
            cli.join("cli.js"),
            "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>process.stdout.write(JSON.stringify({argv:process.argv.slice(2),stdin:s})));",
        )
        .unwrap();
        // npm's cmd shim, as it writes one for a package's bin
        let shim = "@ECHO off\r\nGOTO start\r\n:find_dp0\r\nSET dp0=%~dp0\r\nEXIT /b\r\n:start\r\nSETLOCAL\r\nCALL :find_dp0\r\n\r\n\
            IF EXIST \"%dp0%\\node.exe\" (\r\n  SET \"_prog=%dp0%\\node.exe\"\r\n) ELSE (\r\n  SET \"_prog=node\"\r\n  SET PATHEXT=%PATHEXT:;.JS;=;%\r\n)\r\n\r\n\
            endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & \"%_prog%\"  \"%dp0%\\node_modules\\fake\\cli.js\" %*\r\n";
        let program = dir.join("claude.cmd");
        std::fs::write(&program, shim).unwrap();
        let mut claude = super::command_of(&program, &dir, &std::env::current_exe().unwrap(), false).unwrap();
        // node's folder alone: cargo's test PATH outgrows the 8191 characters cmd.exe
        // expands, and cmd then finds nothing
        let node = wow_companion_settings::platform::find_program("node").expect("node on PATH");
        claude.env("PATH", node.parent().unwrap());
        claude
            .arg("--system-prompt-file")
            .arg(r"C:\Users\A Player\AppData\Local\wow-companion\agent-prompt 100% & ^x!.md")
            .args(["--input-format", "stream-json"])
            .args(["--model", "opus", "--tools", ""]);
        let sent: Vec<String> = claude.get_args().map(|arg| arg.to_string_lossy().into_owned()).collect();
        let prompt = "Put \"Moonfire\" on the right bar.\nThen 100% of it & more ^ | <done>\n";
        let prompt = super::claude_input(prompt);
        let mut child = claude
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .expect("a .cmd is spawned, its arguments escaped for it");
        child.stdin.take().unwrap().write_all(prompt.as_bytes()).unwrap();
        let out = child.wait_with_output().unwrap();
        let got: serde_json::Value = serde_json::from_slice(&out.stdout)
            .unwrap_or_else(|_| panic!("node echoed its arguments (is node on PATH?): {}", String::from_utf8_lossy(&out.stderr)));
        assert_eq!(got["argv"], serde_json::json!(sent));
        assert_eq!(got["stdin"], prompt);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
