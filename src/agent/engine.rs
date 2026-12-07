//! Other agent CLIs than `claude -p` (being built).

#[cfg(test)]
mod tests {
    use super::super::Session;


    /// What `claude` was started with, as the stand-in below saw it: one JSON object a run.
    const STAND_IN: &str = r#"
const fs = require('fs');
let stdin = '';
process.stdin.on('data', d => stdin += d).on('end', () => {
  const argv = process.argv.slice(2);
  const after = flag => { const at = argv.indexOf(flag); return at < 0 ? null : argv[at + 1]; };
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (/^(WOW_COMPANION|CLAUDE|ENABLE_TOOL|ANTHROPIC)/i.test(k)) env[k] = v;
  }
  const appended = after('--append-system-prompt-file');
  process.stdout.write(JSON.stringify({ argv, cwd: process.cwd(), env, stdin,
    appended: appended && fs.readFileSync(appended, 'utf8') }) + '\n');
});
"#;

    /// The child: three runs of the default engine in a companion folder of its own, a
    /// stand-in `claude` on PATH; each run's record printed between markers.
    #[test]
    #[ignore = "run by the_default_slot_runs_claude_exactly_as_before, in a process of its own"]
    fn default_runs_recorded() {
        let Some(out) = std::env::var_os("WC_PIN_CHILD") else { return };
        let _ = out;
        let dir = wow_companion_settings::made_dir().unwrap();
        std::fs::write(dir.join("thread-quick.txt"), "T-quick").unwrap();
        std::fs::write(dir.join("rules-seen-quick.txt"), "4102444800").unwrap();
        let context = "-- WowCompanion context, 2026-12-01 10:00:00\n== character ==\nDruid 22\n== bags ==\na".to_string();
        let mut records = Vec::new();
        let mut record = |run: crate::runs::Run| {
            crate::runs::follow(&run, || false, |_| {}).unwrap();
            records.push(crate::runs::transcript(&run).unwrap());
            crate::runs::finished(run.job);
        };
        let mut main = Session::resumed_slot("");
        main.setup = "SETUP".into();
        record(main.start(11, 0, "<player>hello</player>", Some(context.clone())).unwrap());
        let mut quick = Session::resumed_slot("quick");
        quick.setup = "SETUP".into();
        record(quick.start(12, 1, "<companion>carry on</companion>", Some(context)).unwrap());
        let mut thinking = Session::resumed_slot("r1");
        thinking.setup = "SETUP".into();
        thinking.thinking = "sonnet".into();
        record(thinking.start_thinking(13, "<companion>a scan</companion>").unwrap());
        println!("<<<PIN\n{}PIN>>>", records.concat());
    }

    /// Every string in `value` with this run's own paths named, so the record is the same
    /// on any machine.
    fn named(value: &mut serde_json::Value, paths: &[(&str, &str)]) {
        match value {
            serde_json::Value::String(text) => {
                for (path, name) in paths {
                    *text = text.replace(path, name).replace(&path.replace('\\', "\\\\"), name);
                }
            }
            serde_json::Value::Array(items) => items.iter_mut().for_each(|item| named(item, paths)),
            serde_json::Value::Object(fields) => fields.values_mut().for_each(|item| named(item, paths)),
            _ => {}
        }
    }

    /// The records the child printed, its paths named.
    fn recorded() -> Vec<serde_json::Value> {
        let node = wow_companion_settings::platform::find_program("node").expect("node on PATH");
        let root = std::env::temp_dir().join(format!("wc-pin-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let bin = root.join("bin");
        std::fs::create_dir_all(&bin).unwrap();
        std::fs::write(bin.join("stand-in.js"), STAND_IN).unwrap();
        std::fs::write(bin.join("claude.cmd"), "@node \"%~dp0stand-in.js\" %*\r\n").unwrap();
        let local = root.join("local");
        std::fs::create_dir_all(&local).unwrap();
        // a home of the companion's files with no player's data, whichever checkout runs this
        let home = root.join("home");
        std::fs::create_dir_all(home.join("addon").join("WowCompanion")).unwrap();
        std::fs::create_dir_all(home.join("agent")).unwrap();
        for rules in ["rules.md", "quick.md", "think.md"] {
            std::fs::copy(wow_companion_settings::home().join("agent").join(rules), home.join("agent").join(rules)).unwrap();
        }
        let path = std::env::join_paths([bin.clone(), node.parent().unwrap().to_path_buf()]).unwrap();
        let exe = std::env::current_exe().unwrap();
        let mut child = std::process::Command::new(&exe);
        child.args(["--exact", "agent::engine::tests::default_runs_recorded", "--ignored", "--nocapture", "--test-threads", "1"]);
        for (key, _) in std::env::vars_os() {
            let key = key.to_string_lossy().to_string();
            if ["WOW_COMPANION", "CLAUDE", "ENABLE_TOOL", "ANTHROPIC"].iter().any(|start| key.to_ascii_uppercase().starts_with(start)) {
                child.env_remove(&key);
            }
        }
        child.env(wow_companion_settings::SOURCE_EXE, home.join("wow-companion.exe"));
        let out = child.env("WC_PIN_CHILD", "1").env("LOCALAPPDATA", &local).env("PATH", path).output().unwrap();
        let text = String::from_utf8_lossy(&out.stdout).to_string();
        let block = text.split("<<<PIN\n").nth(1).and_then(|rest| rest.split("PIN>>>").next()).unwrap_or_else(|| {
            panic!("the child recorded nothing: {text}\n{}", String::from_utf8_lossy(&out.stderr))
        });
        // Quick's rules go in as the file holds them, whatever they say by then
        let quick = std::fs::read_to_string(home.join("agent").join("quick.md")).unwrap();
        let names = [
            (quick, "<agent/quick.md>"),
            (exe.display().to_string(), "<EXE>"),
            (local.join("wow-companion").display().to_string(), "<COMPANION>"),
            (home.display().to_string(), "<HOME>"),
        ];
        let names: Vec<(&str, &str)> = names.iter().map(|(path, name)| (path.as_str(), *name)).collect();
        let records = block
            .lines()
            .filter(|line| !line.trim().is_empty())
            .map(|line| {
                let mut value: serde_json::Value = serde_json::from_str(line).unwrap();
                named(&mut value, &names);
                value
            })
            .collect();
        let _ = std::fs::remove_dir_all(&root);
        records
    }

    /// A conversation on no other engine is `claude -p` exactly as before engines were
    /// added: its arguments, environment, folder, stdin and appended system prompt, for a
    /// fresh Main, a resumed Quick and a thinking time. `default_runs.json` was recorded
    /// from origin/main's agent.rs (a7d3d82c) by this test's child, before any engine
    /// code existed; it is never rewritten from the code under test. Needs node on PATH.
    #[cfg(windows)]
    #[test]
    fn the_default_slot_runs_claude_exactly_as_before() {
        let pinned: serde_json::Value = serde_json::from_str(include_str!("engine/default_runs.json")).unwrap();
        assert_eq!(serde_json::Value::Array(recorded()), pinned);
    }
}
