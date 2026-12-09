//! Stream-JSON reader for `claude -p` runs, progress summaries, and error formatting
//! shared with other agent CLI engines.

use std::io;

use serde_json::Value;

use super::spoken::{Spoken, spoken};

/// What a run tells the player while it works.
pub enum Progress<'a> {
    /// a progress line: what it is doing now
    Doing(&'a str),
    /// its conversation is being compacted (asked for, or at the threshold)
    Compacting,
    /// the compaction is done: the conversation's size now, in tokens
    Compacted(u64),
}

pub(super) struct Answer {
    pub(super) spoken: Spoken,
    pub(super) thread: Option<String>,
    /// the conversation's size at the turn's last call, and the model's window
    pub(super) context: Option<(u64, u64)>,
}

/// One line for the player about a tool call: what, not how. None for a call
/// with nothing to say to them: a command the agent gave no description (its
/// first line is `python - <<'EOF'` or `cd \`), a tool they would not know.
fn describe(tool: &str, input: &Value) -> Option<String> {
    let get = |key: &str| input.get(key).and_then(Value::as_str).unwrap_or("");
    let short = |text: &str| -> String {
        let text = text.lines().next().unwrap_or("").trim();
        if text.chars().count() > 70 { format!("{}...", text.chars().take(70).collect::<String>()) } else { text.to_string() }
    };
    let file = |path: &str| path.rsplit(['/', '\\']).next().unwrap_or(path).to_string();
    Some(match tool {
        "Read" => format!("reading {}", file(get("file_path"))),
        "Grep" => format!("searching for {}", short(get("pattern"))),
        "Glob" => format!("looking for {}", short(get("pattern"))),
        "WebSearch" => format!("searching the web: {}", short(get("query"))),
        "WebFetch" => format!("reading {}", short(get("url").trim_start_matches("https://"))),
        "Edit" | "Write" | "MultiEdit" => format!("editing {}", file(get("file_path"))),
        "Bash" | "PowerShell" if !get("description").is_empty() => format!("running: {}", short(get("description"))),
        "Agent" | "Task" => format!("asking a helper: {}", short(get("description"))),
        _ => return None,
    })
}

/// `12345` as `12,345`.
fn grouped(n: u64) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push(',');
        }
        out.push(c);
    }
    out
}

/// A run's stream without its partial events (each token of text and reasoning as it
/// streamed): the whole messages hold the same, and the log stays readable.
pub(super) fn kept(stream: &str) -> String {
    stream.lines().filter(|line| !line.starts_with("{\"type\":\"stream_event\"")).map(|line| format!("{line}\n")).collect()
}

/// The last whole sentence of a reasoning summary still being written, at most
/// about 110 characters; None before the first one ends.
fn latest_sentence(text: &str) -> Option<String> {
    let mut end = None;
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    for (i, &(at, c)) in chars.iter().enumerate() {
        let next = chars.get(i + 1).map(|&(_, n)| n);
        if (matches!(c, '.' | '?' | '!' | ':') && next.map_or(false, char::is_whitespace)) || c == '\n' {
            end = Some(at + c.len_utf8());
        }
    }
    let upto = &text[..end?];
    let start = upto.trim_end().trim_end_matches(['.', '?', '!', ':', '\n']).rfind(['.', '?', '!', ':', '\n']).map_or(0, |at| at + 1);
    let sentence = upto[start..].trim().trim_matches(['*', '#', '-', ' ']).trim();
    if sentence.len() < 12 {
        return None;
    }
    Some(if sentence.chars().count() > 110 { format!("{}…", sentence.chars().take(109).collect::<String>().trim_end()) } else { sentence.to_string() })
}

/// `939,512` as `940k`.
fn thousands(tokens: u64) -> String {
    format!("{}k", (tokens + 500) / 1000)
}

/// Whether a result carries the schema'd answer.
fn answers(result: &Value) -> bool {
    matches!(result.get("structured_output"), Some(Value::Object(_)))
}

pub(super) fn read(run: &crate::runs::Run, progress: impl FnMut(Progress), leave: impl Fn() -> bool) -> io::Result<Option<Answer>> {
    read_stream(|line| crate::runs::follow(run, leave, line), || crate::runs::complaints(run), progress)
}

/// The run's memory limit, when its tree reached it (src/runs.rs, Contained):
/// first in any error, being the likeliest cause of the rest.
pub(super) fn memory_limit(ending: crate::runs::Ending) -> Option<String> {
    (ending.refused > 0).then(|| format!("memory limit: {} allocations refused (src/runs.rs: EACH_GB a process, TOTAL_GB the run)", ending.refused))
}

/// Why a round ended with no result, from all it left: its memory limit if it
/// reached it, how its process exited, what it wrote to stderr, and the last lines
/// of its output that were not the stream's JSON. A process the system ended (out
/// of memory, 2026-12-05) leaves only its exit code.
fn no_result(ending: crate::runs::Ending, complaints: &str, unread: &[String]) -> String {
    format!("claude gave no result: {}", why_none(ending, complaints, unread))
}

/// `no_result`'s reasons, joined.
pub(super) fn why_none(ending: crate::runs::Ending, complaints: &str, unread: &[String]) -> String {
    let mut why: Vec<String> = memory_limit(ending).into_iter().collect();
    let said = why.len();
    why.push(match ending.exit {
        // an NTSTATUS (a crash, or killed) reads in hex, as Windows prints it
        Some(code) if code >= 0xC000_0000 => format!("it exited with 0x{code:08X}"),
        Some(code) => format!("it exited with {code}"),
        None => "its exit code could not be read".to_string(),
    });
    let complaints = complaints.trim();
    if !complaints.is_empty() {
        why.push(format!("stderr: {}", tail(complaints)));
    }
    if !unread.is_empty() {
        why.push(format!("output that was not JSON: {}", tail(&unread.join("\n"))));
    }
    if why.len() == said + 1 {
        why.push("nothing on stderr".to_string());
    }
    why.join("; ")
}

/// The last 600 characters of `text`, where its newest words are.
pub(super) fn tail(text: &str) -> String {
    let count = text.chars().count();
    if count <= 600 { text.to_string() } else { format!("...{}", text.chars().skip(count - 600).collect::<String>()) }
}

/// A run's answer from its stream, each line handed in by `follow` (the run's
/// file as it is written; a fixture in the tests), `complaints` its stderr.
fn read_stream(
    follow: impl FnOnce(&mut dyn FnMut(&str)) -> io::Result<crate::runs::Followed>,
    complaints: impl FnOnce() -> String,
    mut progress: impl FnMut(Progress),
) -> io::Result<Option<Answer>> {
    let mut envelope: Option<Value> = None;
    let (mut size, mut model): (Option<u64>, Option<String>) = (None, None);
    let mut compacted: Option<(u64, u64, bool)> = None;
    const LIVE: std::time::Duration = std::time::Duration::from_secs(10);
    let mut last_line = String::new();
    let mut live_at = std::time::Instant::now();
    let mut running: Vec<(String, String)> = Vec::new();
    let mut thought = String::new();
    let mut thought_at: Option<std::time::Instant> = None;
    let summary = |running: &Vec<(String, String)>| -> Option<String> {
        let (_, newest) = running.last()?;
        Some(if running.len() == 1 { newest.clone() } else { format!("{} steps at once · newest: {newest}", running.len()) })
    };
    let mut unread: Vec<String> = Vec::new();
    let followed = follow(&mut |line: &str| {
        let Ok(event) = serde_json::from_str::<Value>(line) else {
            if !line.trim().is_empty() {
                if unread.len() == 5 {
                    unread.remove(0);
                }
                unread.push(line.to_string());
            }
            return;
        };
        match (event.get("type").and_then(Value::as_str), event.get("subtype").and_then(Value::as_str)) {
            (Some("system"), Some("init")) => {
                model = event.get("model").and_then(Value::as_str).map(str::to_string);
            }
            (Some("system"), Some("status")) if event.get("status").and_then(Value::as_str) == Some("compacting") => {
                progress(Progress::Compacting);
            }
            (Some("system"), Some("thinking_tokens")) => {
                let tokens = event.get("estimated_tokens").and_then(Value::as_u64).unwrap_or(0);
                let quiet = thought_at.map_or(true, |at| at.elapsed() >= LIVE * 3);
                if quiet && live_at.elapsed() >= LIVE && tokens >= 200 {
                    live_at = std::time::Instant::now();
                    let words = format!("reasoning, ~{} words", grouped(tokens * 3 / 4 / 50 * 50));
                    let shown = if last_line.is_empty() { words } else { format!("{last_line} · then {words}") };
                    progress(Progress::Doing(&shown));
                }
            }
            (Some("stream_event"), _) => {
                let kind = |key: &str| event.pointer(&format!("/event/{key}/type")).and_then(Value::as_str);
                if kind("content_block") == Some("thinking") {
                    thought.clear();
                }
                if kind("delta") == Some("thinking_delta") {
                    thought.push_str(event.pointer("/event/delta/thinking").and_then(Value::as_str).unwrap_or(""));
                    thought_at = Some(std::time::Instant::now());
                    if live_at.elapsed() >= LIVE {
                        if let Some(sentence) = latest_sentence(&thought) {
                            live_at = std::time::Instant::now();
                            progress(Progress::Doing(&format!("thinking: {sentence}")));
                        }
                    }
                }
            }
            (Some("user"), _) => {
                let content = event.pointer("/message/content").and_then(Value::as_array);
                let before = running.len();
                for part in content.into_iter().flatten() {
                    if let Some(id) = part.get("tool_use_id").and_then(Value::as_str) {
                        running.retain(|(r, _)| r != id);
                    }
                }
                if running.len() < before && running.len() > 1 {
                    if let Some(shown) = summary(&running) {
                        progress(Progress::Doing(&shown));
                        last_line = shown;
                    }
                }
            }
            (Some("system"), Some("compact_boundary")) => {
                let count = |key: &str| event.pointer(&format!("/compact_metadata/{key}")).and_then(Value::as_u64).unwrap_or(0);
                let manual = event.pointer("/compact_metadata/trigger").and_then(Value::as_str) == Some("manual");
                compacted = Some((count("pre_tokens"), count("post_tokens"), manual));
                size = Some(count("post_tokens"));
                progress(Progress::Compacted(count("post_tokens")));
            }
            (Some("assistant"), _) => {
                if let Some(usage) = event.pointer("/message/usage") {
                    let count = |key: &str| usage.get(key).and_then(Value::as_u64).unwrap_or(0);
                    size = Some(count("input_tokens") + count("cache_read_input_tokens") + count("cache_creation_input_tokens"));
                }
                let content = event.pointer("/message/content").and_then(Value::as_array);
                for part in content.into_iter().flatten() {
                    match part.get("type").and_then(Value::as_str) {
                        Some("tool_use") => {
                            let name = part.get("name").and_then(Value::as_str).unwrap_or("");
                            if name != "StructuredOutput" {
                                if let Some(line) = describe(name, part.get("input").unwrap_or(&Value::Null)) {
                                    let id = part.get("id").and_then(Value::as_str).unwrap_or("").to_string();
                                    running.push((id, line));
                                    let shown = summary(&running).unwrap_or_default();
                                    progress(Progress::Doing(&shown));
                                    last_line = shown;
                                    live_at = std::time::Instant::now();
                                }
                            }
                        }
                        Some("text") => {
                            let text = part.get("text").and_then(Value::as_str).unwrap_or("").trim();
                            if !text.is_empty() {
                                let first = text.lines().next().unwrap_or(text);
                                progress(Progress::Doing(first));
                                last_line = first.chars().take(70).collect();
                                live_at = std::time::Instant::now();
                            }
                        }
                        _ => {}
                    }
                }
            }
            (Some("result"), _) if envelope.as_ref().map_or(true, |kept| !answers(kept)) => envelope = Some(event),
            (Some("result"), _) => {
                let later = event.get("result").and_then(Value::as_str).unwrap_or("");
                println!("  a later result from the same turn, not delivered: {}", later.chars().take(160).collect::<String>());
            }
            _ => {}
        }
    })?;
    let ending = match followed {
        crate::runs::Followed::Left => return Ok(None),
        crate::runs::Followed::Ended(ending) => ending,
    };
    let envelope = envelope.ok_or_else(|| io::Error::other(no_result(ending, &complaints(), &unread)))?;
    let thread = envelope.get("session_id").and_then(Value::as_str).map(str::to_string);
    let window = model.and_then(|model| envelope.pointer(&format!("/modelUsage/{model}/contextWindow"))?.as_u64());
    let context = size.zip(window);
    if envelope.get("subtype").and_then(Value::as_str) == Some("error_max_turns") {
        let spoken = Spoken { say: String::new(), inbox: None, look: false, fresh: false, modules: Vec::new(), out_of_steps: true };
        return Ok(Some(Answer { spoken, thread, context }));
    }
    if envelope.get("is_error").and_then(Value::as_bool) == Some(true) {
        let said = envelope.get("result").and_then(Value::as_str).unwrap_or("").trim();
        let reason = envelope.get("terminal_reason").or(envelope.get("subtype")).and_then(Value::as_str).unwrap_or("");
        let status = envelope.get("api_error_status").and_then(Value::as_u64).map(|status| format!(", API status {status}")).unwrap_or_default();
        let limit = memory_limit(ending).map(|limit| format!("{limit}; ")).unwrap_or_default();
        return Err(io::Error::other(format!("{limit}claude reported an error: {said} ({reason}{status})")));
    }
    if let (false, Some((before, after, true))) = (answers(&envelope), compacted) {
        let say = format!("Compacted: {} to {} tokens.", thousands(before), thousands(after));
        let spoken = Spoken { say, inbox: None, look: false, fresh: false, modules: Vec::new(), out_of_steps: false };
        return Ok(Some(Answer { spoken, thread, context }));
    }
    let command: Value = match envelope.get("structured_output") {
        Some(Value::Object(fields)) => Value::Object(fields.clone()),
        _ => match envelope.get("result") {
            Some(Value::String(text)) => serde_json::from_str(text).map_err(|err| {
                io::Error::other(format!("result wasn't the schema: {err}: {text}"))
            })?,
            _ => return Err(io::Error::other(format!("no usable output in {envelope}"))),
        },
    };

    Ok(Some(Answer { spoken: spoken(&command)?, thread, context }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read_fixture(lines: &[&str], left: bool) -> (std::io::Result<Option<Answer>>, Vec<String>) {
        let mut said = Vec::new();
        let answer = read_stream(
            |line| {
                for text in lines {
                    line(text);
                }
                Ok(if left { crate::runs::Followed::Left } else { crate::runs::Followed::Ended(crate::runs::Ending { exit: Some(0xC000_012D), refused: 0 }) })
            },
            || "its stderr".to_string(),
            |progress| {
                if let Progress::Doing(text) = progress {
                    said.push(text.to_string());
                }
            },
        );
        (answer, said)
    }

    const INIT: &str = r#"{"type":"system","subtype":"init","model":"m"}"#;
    const READS: &str = r#"{"type":"assistant","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":90},"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"S:/x/StanceBar.lua"}}]}}"#;

    #[test]
    fn the_answer_is_the_result_that_carries_one() {
        let empty = r#"{"type":"result","subtype":"success","result":"","session_id":"s0"}"#;
        let real = r#"{"type":"result","subtype":"success","session_id":"s1","structured_output":{"say":"Done.","steps":[{"kind":"chat","text":"hi"}]},"modelUsage":{"m":{"contextWindow":200000}}}"#;
        let (answer, said) = read_fixture(&[INIT, READS, empty, real], false);
        let answer = answer.unwrap().unwrap();
        assert_eq!(answer.spoken.say, "Done.");
        assert!(answer.spoken.inbox.is_some() && !answer.spoken.out_of_steps);
        assert_eq!(answer.thread.as_deref(), Some("s1"));
        assert_eq!(answer.context, Some((100, 200000)));
        assert_eq!(said, ["reading StanceBar.lua"]);
    }

    #[test]
    fn a_turn_out_of_steps_is_not_an_error() {
        let limit = r#"{"type":"result","subtype":"error_max_turns","is_error":true,"session_id":"s2"}"#;
        let answer = read_fixture(&[INIT, limit], false).0.unwrap().unwrap();
        assert!(answer.spoken.out_of_steps && answer.spoken.say.is_empty());
    }

    #[test]
    fn no_result_is_an_error_and_a_copy_that_left_answers_nothing() {
        let err = read_fixture(&[INIT, "Error: out of memory", READS], false).0.err().unwrap().to_string();
        for part in ["0xC000012D", "its stderr", "Error: out of memory"] {
            assert!(err.contains(part), "{part} in {err}");
        }
        assert!(read_fixture(&[INIT], true).0.unwrap().is_none());
    }

    #[test]
    fn a_silent_death_still_says_why() {
        let ended = |exit, refused| crate::runs::Ending { exit, refused };
        assert_eq!(no_result(ended(Some(1), 0), "", &[]), "claude gave no result: it exited with 1; nothing on stderr");
        assert_eq!(no_result(ended(None, 0), " \n", &[]), "claude gave no result: its exit code could not be read; nothing on stderr");
        let limited = no_result(ended(Some(0xC000_0005), 3), "", &[]);
        assert!(limited.starts_with("claude gave no result: memory limit: 3 allocations refused"), "{limited}");
        assert!(limited.ends_with("it exited with 0xC0000005; nothing on stderr"), "{limited}");
    }

    #[test]
    fn a_reported_error_is_said_in_its_own_words() {
        let error = r#"{"type":"result","subtype":"success","is_error":true,"terminal_reason":"api_error","api_error_status":404,"result":"There's an issue with the selected model (m)."}"#;
        let err = read_fixture(&[INIT, error], false).0.err().unwrap().to_string();
        assert_eq!(err, "claude reported an error: There's an issue with the selected model (m). (api_error, API status 404)");
    }

    #[test]
    fn two_buttons_in_one_answer_are_refused() {
        let two = r#"{"type":"result","subtype":"success","structured_output":{"say":"x","steps":[{"kind":"reload"},{"kind":"reload"}]}}"#;
        assert!(read_fixture(&[INIT, two], false).0.is_err());
    }

    #[test]
    fn latest_sentence_is_the_last_whole_one() {
        assert_eq!(latest_sentence("Checking the salmon by auction"), None);
        let text = "Two things turned up: someone bought raw salmon overnight. I'm checking both by auction ID now. Then the Bat";
        assert_eq!(latest_sentence(text).as_deref(), Some("I'm checking both by auction ID now."));
        assert_eq!(latest_sentence("**Weighing the post**\n\nThe floor is 3s 85c").as_deref(), Some("Weighing the post"));
    }
}
