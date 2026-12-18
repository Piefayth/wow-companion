//! Read account windows once per provider. Context belongs to a single saved thread.
use crate::{conversation::Conversation, wire::Reading};
use serde_json::{Value, json};
use std::{
    fs,
    io::{BufRead, BufReader, Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    process::Command,
    time::Duration,
};
use wow_companion_settings::platform;

const TIMEOUT: Duration = Duration::from_secs(12);
type Window = (Option<u64>, Option<u64>);

#[derive(Default)]
pub(super) struct Report {
    windows: std::collections::HashMap<String, Window>,
    sessions: Option<PathBuf>,
}

fn epoch(value: &Value) -> Option<u64> {
    let t = match value.as_str() {
        Some(s) => time::OffsetDateTime::parse(s, &time::format_description::well_known::Rfc3339)
            .ok()?
            .unix_timestamp()
            .try_into()
            .ok()?,
        None => value.as_u64()?,
    };
    (1..253402300800).contains(&t).then_some(t)
}

impl Report {
    fn add(&mut self, key: &str, left: Option<f64>, reset: &Value) {
        let n = left.filter(|n| (0.0..=100.0).contains(n)).map(|n| n.round() as u64);
        self.windows.insert(key.into(), (n, epoch(reset)));
    }

    fn parse(&mut self, cli: &str, msg: &Value) {
        match cli {
            "claude" if msg["type"] == "control_response" && msg["response"]["request_id"] == "quota" => {
                for (key, name) in [("5h", "five_hour"), ("weekly", "seven_day")] {
                    let w = &msg["response"]["response"]["rate_limits"][name];
                    self.add(key, w["utilization"].as_f64().map(|x| 100. - x), &w["resets_at"]);
                }
            }
            "codex" => {
                if msg["id"] == 1 {
                    self.sessions = msg["result"]["codexHome"]
                        .as_str()
                        .map(|s| Path::new(s).join("sessions"));
                } else if msg["id"] == 2 {
                    for name in ["primary", "secondary"] {
                        let w = &msg["result"]["rateLimits"][name];
                        let key = match w["windowDurationMins"].as_u64() {
                            Some(300) => "5h",
                            Some(10080) => "weekly",
                            _ => continue,
                        };
                        self.add(key, w["usedPercent"].as_f64().map(|x| 100. - x), &w["resetsAt"]);
                    }
                }
            }
            "agy" => {
                for group in msg["command"]["data"]["groups"].as_array().into_iter().flatten() {
                    for b in group["buckets"].as_array().into_iter().flatten() {
                        if let (Some(id), Some(f)) = (b["id"].as_str(), b["remaining_fraction"].as_f64()) {
                            self.add(id, Some(f * 100.), &b["reset_time"]);
                        }
                    }
                }
            }
            _ => {}
        }
    }

    pub(super) fn reading(&self, slot: &str, cli: &str, model: &str) -> Reading {
        let mut row = Reading::empty(slot, cli);
        let pool = match (cli, model.trim().to_ascii_lowercase().split('-').next().unwrap()) {
            ("agy", "" | "gemini") => "gemini-",
            ("agy", "claude" | "gpt") => "3p-",
            ("agy", _) => return self.context(row),
            _ => "",
        };
        let get = |name| self.windows.get(&format!("{pool}{name}")).copied().unwrap_or_default();
        (row.five, row.five_reset) = get("5h");
        (row.week, row.week_reset) = get("weekly");
        self.context(row)
    }

    fn context(&self, mut row: Reading) -> Reading {
        if let Some(root) = &self.sessions
            && let Some(id) = Conversation::load(&row.engine, &row.slot).ok().and_then(|c| c.thread)
            && let Ok(thread) = uuid::Uuid::parse_str(&id)
        {
            let estimated = row.engine == "agy";
            let counts = if estimated {
                agy_context(&root.join(format!("{thread}.db")))
            } else {
                codex_context(root, &thread.to_string())
            };
            if let Some((used, cap)) = counts.filter(|&(_, cap)| cap > 0) {
                row.tokens = Some(used);
                row.window = Some(cap);
                row.estimated = estimated;
            }
        }
        row
    }
}

pub(super) fn poll(cli: &str) -> Report {
    let mut report = Report::default();
    if cli == "agy" {
        report.sessions = std::env::home_dir().map(|p| p.join(".gemini/antigravity-cli/conversations"));
    }
    let Some(exe) = platform::find_program(cli) else {
        return report;
    };
    let mut command = Command::new(exe);
    let args: &[&str] = match cli {
        "claude" => &[
            "-p",
            "--no-session-persistence",
            "--strict-mcp-config",
            "--verbose",
            "--input-format",
            "stream-json",
            "--output-format",
            "stream-json",
        ],
        "agy" => &["usage", "--json"],
        "codex" => &["app-server"],
        _ => return report,
    };
    command.args(args);
    let cli = cli.to_owned();
    let Ok((job, mut input, output)) = platform::piped(&command, platform::Priority::Background, 2 << 30, 4 << 30)
    else {
        return report;
    };
    let (send, replies) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        if cli == "agy" {
            drop(input);
            if let Ok(msg) = serde_json::from_reader(BufReader::new(output)) {
                report.parse(&cli, &msg);
            }
            let _ = send.send(report);
            return;
        }
        let mut lines = BufReader::new(output)
            .lines()
            .map_while(Result::ok)
            .filter_map(|s| serde_json::from_str::<Value>(&s).ok());
        if cli == "codex" {
            let _ = writeln!(
                input,
                "{}",
                json!({"method":"initialize","id":1,"params":{"clientInfo":{"name":"wow_companion","version":"1"}}})
            );
            if let Some(init) = lines.find(|v| v["id"] == 1) {
                report.parse("codex", &init);
                let _ = writeln!(input, "{}", json!({"method":"initialized","params":{}}));
                let _ = writeln!(
                    input,
                    "{}",
                    json!({"method":"account/rateLimits/read","id":2,"params":{}})
                );
                if let Some(limits) = lines.find(|v| v["id"] == 2) {
                    report.parse("codex", &limits);
                }
            }
        } else {
            let _ = writeln!(
                input,
                "{}",
                json!({"type":"control_request","request_id":"quota","request":{"subtype":"get_usage","skip_behaviors":true}})
            );
            drop(input);
            for msg in lines {
                report.parse(&cli, &msg);
            }
        }
        let _ = send.send(report);
    });
    let answer = replies.recv_timeout(TIMEOUT).unwrap_or_default();
    drop(job);
    answer
}

fn codex_context(root: &Path, thread: &str) -> Option<(u64, u64)> {
    let entries = |dir: PathBuf| fs::read_dir(dir).into_iter().flatten().flatten().map(|e| e.path());
    let suffix = format!("-{thread}.jsonl");
    let path = entries(root.to_owned())
        .flat_map(entries)
        .flat_map(entries)
        .flat_map(entries)
        .find(|p| {
            p.file_name()
                .and_then(|s| s.to_str())
                .is_some_and(|s| s.starts_with("rollout-") && s.ends_with(&suffix))
        })?;
    let mut f = fs::File::open(path).ok()?;
    let mut end = f.metadata().ok()?.len();
    let mut rest = Vec::new();
    while end > 0 {
        let len = end.min(65536);
        end -= len;
        f.seek(SeekFrom::Start(end)).ok()?;
        let mut block = vec![0; len as usize];
        f.read_exact(&mut block).ok()?;
        block.append(&mut rest);
        let mut lines = block.split(|b| *b == b'\n');
        if end != 0 {
            rest = lines.next()?.to_vec();
        }
        for line in lines.rev() {
            let Ok(msg) = serde_json::from_slice::<Value>(line) else {
                continue;
            };
            let p = &msg["payload"];
            if msg["type"] == "event_msg" && p["type"] == "token_count" && p["info"].is_object() {
                let info = &p["info"];
                return Some((
                    info["last_token_usage"]["total_tokens"].as_u64()?,
                    info["model_context_window"].as_u64()?,
                ));
            }
        }
    }
    None
}

// Skip unrelated protobuf fields without decoding any of the conversation text.
fn varint(data: &mut &[u8]) -> Option<u64> {
    let mut value = 0;
    for shift in (0..64).step_by(7) {
        let (&byte, tail) = data.split_first()?;
        *data = tail;
        if shift == 63 && byte > 1 {
            return None;
        }
        value |= u64::from(byte & 127) << shift;
        if byte < 128 {
            return Some(value);
        }
    }
    None
}

fn field(mut data: &[u8], tag: u64) -> Option<&[u8]> {
    loop {
        let key = varint(&mut data)?;
        let size = match key & 7 {
            0 => {
                let mut tail = data;
                varint(&mut tail)?;
                data.len() - tail.len()
            }
            1 => 8,
            2 => varint(&mut data)?.try_into().ok()?,
            5 => 4,
            _ => return None,
        };
        let (bytes, tail) = data.split_at_checked(size)?;
        if tag == key {
            return Some(bytes);
        }
        data = tail;
    }
}

fn agy_context(path: &Path) -> Option<(u64, u64)> {
    let db = rusqlite::Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).ok()?;
    db.busy_timeout(Duration::from_millis(100)).ok()?;
    let mut stmt = db.prepare("SELECT data FROM gen_metadata ORDER BY idx DESC").ok()?;
    let mut rows = stmt.query([]).ok()?;
    while let Some(row) = rows.next().ok()? {
        let Some(chat) = field(row.get_ref(0).ok()?.as_blob().ok()?, 10) else {
            continue;
        };
        let window = field(field(chat, 74)?, 82)?;
        return Some((varint(&mut field(window, 8)?)?, varint(&mut field(window, 32)?)?));
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn windows_are_reported_and_model_specific() {
        let mut r = Report::default();
        r.parse(
            "agy",
            &json!({"command":{"data":{"groups":[null,{"buckets":[
            {"id":"gemini-5h","remaining_fraction":0,"reset_time":111},
            {"id":"3p-weekly","remaining_fraction":0.95}]}]}}}),
        );
        assert_eq!(r.reading("", "agy", "Gemini-4").five, Some(0));
        assert_eq!(r.reading("", "agy", "").five_reset, Some(111));
        assert_eq!(r.reading("", "agy", "Claude-Opus").week, Some(95));
        assert_eq!(r.reading("", "agy", "unknown").week, None);
        r.parse(
            "claude",
            &json!({"type":"control_response","response":{"request_id":"quota","response":{
            "rate_limits":{"five_hour":{"utilization":25.4,"resets_at":"2026-12-13T19:41:37Z"},"seven_day":null}}}}),
        );
        let row = r.reading("", "claude", "");
        assert_eq!(
            (row.five, row.week, row.five_reset),
            (Some(75), None, epoch(&json!("2026-12-13T13:41:37-06:00")))
        );
        assert_eq!(epoch(&json!("2026-12-13")), None);
        r.parse(
            "codex",
            &json!({"id":2,"result":{"rateLimits":{"secondary":{"windowDurationMins":10080,"usedPercent":100}}}}),
        );
        assert_eq!(r.reading("", "codex", "").week, Some(0));
    }

    #[test]
    fn only_the_latest_thread_measurement_counts() {
        let root = tempfile::tempdir().unwrap();
        let db = root.path().join("thread.db");
        let conn = rusqlite::Connection::open(&db).unwrap();
        conn.execute_batch(
            "CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);
            INSERT INTO gen_metadata VALUES (1,X'0A084A065204081F2064'),(2,X'3800');",
        )
        .unwrap();
        assert_eq!(agy_context(&db), Some((31, 100)));
        conn.execute_batch("INSERT INTO gen_metadata VALUES (3,X'0A064A045202081F')")
            .unwrap();
        assert_eq!(agy_context(&db), None);
        let day = root.path().join("2026/12/07");
        fs::create_dir_all(&day).unwrap();
        let sample = |n| {
            json!({"type":"event_msg","payload":{"type":"token_count","info":{
            "last_token_usage":{"total_tokens":n},"total_token_usage":{"total_tokens":2000},"model_context_window":100}}})
        };
        fs::write(
            day.join("rollout-test-thread.jsonl"),
            format!("{}\n{}\n{}", sample(10), sample(30), " ".repeat(80000)),
        )
        .unwrap();
        assert_eq!(codex_context(root.path(), "thread"), Some((30, 100)));
    }
}
