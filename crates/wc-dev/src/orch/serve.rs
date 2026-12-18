//! Minimal zero-dependency localhost (`127.0.0.1`) HTTP + SSE server for the Kanban card board.
//! Fronted by plain $0 Cloudflare Tunnel (`orch.piefayth.dev`) with a 4-word passphrase cookie.
use crate::orch::{
    metrics,
    state::{Store, Task, kill_process_tree},
};
use anyhow::{Context, Result};
use std::{
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    path::PathBuf,
    sync::Arc,
    thread,
    time::Duration,
};

/// The board page, read from the checkout on every request so an edit shows on the next refresh.
const BOARD_HTML: &str = "crates/wc-dev/src/orch/board.html";
const COOKIE_NAME: &str = "wc_orch_auth";
const LOGIN_HTML: &str = r#"<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>WC Orch — Sign In</title>
<style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0f1217;color:#e6ecf5;font:15px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
form{background:#171c24;border:1px solid #2a3342;border-radius:12px;padding:22px;width:min(340px,92vw);display:flex;flex-direction:column;gap:12px}
h1{margin:0;font-size:17px}
input{background:#0f1217;color:#e6ecf5;border:1px solid #2a3342;border-radius:8px;padding:10px 12px;font-size:16px}
button{background:#1e3a5f;color:#e6ecf5;border:1px solid #5aa9ff;border-radius:8px;padding:10px;font-size:15px;font-weight:600;cursor:pointer}
.err{color:#f26464;font-size:13px;min-height:18px}
</style></head><body>
<form method="POST" action="/api/login">
<h1>WC Orch</h1>
<input name="token" type="password" placeholder="Passphrase (e.g. word-word-word-word)" autocomplete="current-password" autofocus required>
<button type="submit">Unlock Board</button>
<div class="err" id="e"></div>
</form>
<script>if(location.search.includes('bad=1'))document.getElementById('e').textContent='Invalid passphrase';</script>
</body></html>"#;

struct ServerCtx {
    orch_dir: PathBuf,
    pool_dir: PathBuf,
    repo_root: PathBuf,
    auth_hash: Option<blake3::Hash>,
    fixture: Option<PathBuf>,
}

impl ServerCtx {
    fn store(&self) -> Result<Store> {
        Store::open(Some(self.orch_dir.clone()), Some(self.pool_dir.clone()))
    }

    fn token_matches(&self, candidate: &str) -> bool {
        let Some(expected) = self.auth_hash else {
            return true;
        };
        blake3::hash(candidate.trim().as_bytes()) == expected
    }
}

pub fn run(store: &Store, repo_root: PathBuf, port: u16, fixture: Option<PathBuf>) -> Result<()> {
    let addr = format!("127.0.0.1:{port}");
    let listener = TcpListener::bind(&addr).with_context(|| format!("binding {addr}"))?;
    let auth_hash = if fixture.is_some() {
        None
    } else {
        let token = ensure_auth_token(&store.root)?;
        Some(blake3::hash(token.trim().as_bytes()))
    };
    let ctx = Arc::new(ServerCtx {
        orch_dir: store.root.clone(),
        pool_dir: store.pool.clone(),
        repo_root,
        auth_hash,
        fixture: fixture.clone(),
    });
    if let Some(fix) = &fixture {
        println!(
            "wc-dev orch Kanban board listening on http://{addr}/ (fixture mode: {}, no auth)",
            fix.display()
        );
    } else {
        println!(
            "wc-dev orch Kanban board listening on http://{addr}/ (token auth active via {})",
            store.root.join("auth.token").display()
        );
    }
    for stream in listener.incoming() {
        let Ok(stream) = stream else {
            continue;
        };
        let ctx = Arc::clone(&ctx);
        thread::spawn(move || {
            let _ = handle_client(stream, &ctx);
        });
    }
    Ok(())
}

/// Spawn a no-auth loopback board server on an ephemeral port (`127.0.0.1:0`) for `wc-dev orch shot`,
/// serving either a static `--fixture` JSON file or the live `Store` + `metrics.jsonl`.
pub fn spawn_ephemeral(store: &Store, repo_root: PathBuf, fixture: Option<PathBuf>) -> Result<u16> {
    let listener = TcpListener::bind("127.0.0.1:0").context("binding ephemeral shot server")?;
    let port = listener.local_addr()?.port();
    let ctx = Arc::new(ServerCtx {
        orch_dir: store.root.clone(),
        pool_dir: store.pool.clone(),
        repo_root,
        auth_hash: None,
        fixture,
    });
    thread::spawn(move || {
        for stream in listener.incoming() {
            let Ok(stream) = stream else {
                continue;
            };
            let ctx = Arc::clone(&ctx);
            thread::spawn(move || {
                let _ = handle_client(stream, &ctx);
            });
        }
    });
    Ok(port)
}

fn ensure_auth_token(orch_dir: &std::path::Path) -> Result<String> {
    let path = orch_dir.join("auth.token");
    if let Ok(existing) = std::fs::read_to_string(&path) {
        let trimmed = existing.trim();
        if !trimmed.is_empty() {
            return Ok(trimmed.to_string());
        }
    }
    let token = generate_passphrase();
    std::fs::write(&path, format!("{token}\n"))
        .with_context(|| format!("writing {}", path.display()))?;
    Ok(token)
}

fn generate_passphrase() -> String {
    const WORDS: &[&str] = &[
        "amber", "anvil", "aspen", "atlas", "badge", "basalt", "beacon", "birch",
        "blade", "blaze", "brook", "cairn", "cedar", "cinder", "cliff", "clover",
        "cobalt", "comet", "copper", "coral", "crest", "crown", "delta", "drift",
        "dune", "echo", "elder", "ember", "falcon", "fern", "fjord", "flint",
        "forge", "frost", "gale", "garnet", "glade", "glint", "granite", "grove",
        "harbor", "haven", "hazel", "hearth", "helm", "heron", "hollow", "horizon",
        "indigo", "iron", "ivory", "jade", "jasper", "kelp", "kestrel", "kindle",
        "lantern", "larch", "laurel", "ledge", "lichen", "linden", "lotus", "lunar",
        "maple", "marble", "marsh", "meadow", "mesa", "mist", "moss", "nebula",
        "north", "oak", "obsidian", "ochre", "olive", "onyx", "opal", "orbit",
        "osprey", "otter", "peak", "pebble", "pelican", "perch", "pine", "plume",
        "prism", "pulse", "quartz", "quill", "raven", "reef", "ridge", "ripple",
        "river", "robin", "rowan", "ruby", "rune", "sable", "sage", "salmon",
        "sand", "sapphire", "scout", "sequoia", "shade", "shale", "shore", "silver",
        "slate", "solar", "sparrow", "spire", "spruce", "star", "steel", "stone",
        "storm", "summit", "swift", "talon", "thistle", "thorn", "tide", "timber",
        "topaz", "torch", "trail", "tundra", "umber", "vale", "vapor", "velvet",
        "verge", "vortex", "walnut", "warden", "watch", "wave", "willow", "zephyr",
    ];
    let mut hasher = blake3::Hasher::new();
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    hasher.update(&nanos.to_le_bytes());
    hasher.update(&std::process::id().to_le_bytes());
    let stack_addr = (&nanos as *const u128) as usize;
    hasher.update(&stack_addr.to_le_bytes());
    let seed = hasher.finalize();
    let b = seed.as_bytes();
    (0..4)
        .map(|i| {
            let idx = u16::from_le_bytes([b[i * 2], b[i * 2 + 1]]) as usize % WORDS.len();
            WORDS[idx]
        })
        .collect::<Vec<_>>()
        .join("-")
}

fn handle_client(mut stream: TcpStream, ctx: &ServerCtx) -> Result<()> {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let mut reader = BufReader::new(stream.try_clone()?);

    let mut req_line = String::new();
    if reader.read_line(&mut req_line)? == 0 {
        return Ok(());
    }
    let parts: Vec<&str> = req_line.split_whitespace().collect();
    if parts.len() < 2 {
        return write_response(&mut stream, "400 Bad Request", "text/plain", b"bad request");
    }
    let method = parts[0];
    let (raw_path, query) = match parts[1].split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (parts[1], None),
    };

    let mut content_len: usize = 0;
    let mut cookie_hdr = String::new();
    let mut forwarded_proto = String::new();
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line)? == 0 || line == "\r\n" || line == "\n" {
            break;
        }
        if let Some((k, v)) = line.split_once(':') {
            let k = k.trim();
            let v = v.trim();
            if k.eq_ignore_ascii_case("content-length") {
                content_len = v.parse().unwrap_or(0).min(1_048_576);
            } else if k.eq_ignore_ascii_case("cookie") {
                cookie_hdr = v.to_string();
            } else if k.eq_ignore_ascii_case("x-forwarded-proto") {
                forwarded_proto = v.to_string();
            }
        }
    }
    let mut body = vec![0u8; content_len];
    if content_len > 0 {
        reader.read_exact(&mut body)?;
    }

    let is_https = forwarded_proto.eq_ignore_ascii_case("https");
    let cookie_token = extract_cookie(&cookie_hdr, COOKIE_NAME);
    let authed = cookie_token
        .as_deref()
        .is_some_and(|t| ctx.token_matches(t))
        || ctx.auth_hash.is_none();

    // One-tap login link: GET /?token=<passphrase> sets cookie and redirects cleanly to /
    if method == "GET" && (raw_path == "/" || raw_path == "/index.html")
        && let Some(q) = query
        && let Some(tok) = extract_form_field(q, "token")
    {
        if ctx.token_matches(&tok) {
            return write_login_redirect(&mut stream, &tok, is_https);
        }
        thread::sleep(Duration::from_secs(1));
        return write_redirect(&mut stream, "/?bad=1");
    }

    if method == "POST" && raw_path == "/api/login" {
        let raw_body = String::from_utf8_lossy(&body);
        let tok = extract_form_field(&raw_body, "token")
            .or_else(|| {
                serde_json::from_slice::<serde_json::Value>(&body)
                    .ok()
                    .and_then(|v| v.get("token").and_then(|s| s.as_str()).map(String::from))
            })
            .unwrap_or_default();
        if ctx.token_matches(&tok) {
            return write_login_redirect(&mut stream, &tok, is_https);
        }
        thread::sleep(Duration::from_secs(1));
        return write_redirect(&mut stream, "/?bad=1");
    }

    if !authed {
        if method == "GET" && (raw_path == "/" || raw_path == "/index.html") {
            return write_response(&mut stream, "401 Unauthorized", "text/html; charset=utf-8", LOGIN_HTML.as_bytes());
        }
        return write_response(&mut stream, "401 Unauthorized", "application/json", br#"{"error":"unauthorized"}"#);
    }

    match (method, raw_path) {
        ("GET", "/") | ("GET", "/index.html") => match std::fs::read(ctx.repo_root.join(BOARD_HTML)) {
            Ok(page) => write_response(&mut stream, "200 OK", "text/html; charset=utf-8", &page),
            Err(e) => {
                let msg = format!("reading {}: {e}", ctx.repo_root.join(BOARD_HTML).display());
                write_response(&mut stream, "500 Internal Server Error", "text/plain", msg.as_bytes())
            }
        },
        ("GET", "/api/state") => {
            if let Some(fix) = &ctx.fixture {
                let bytes = std::fs::read(fix).with_context(|| format!("reading fixture {}", fix.display()))?;
                return write_response(&mut stream, "200 OK", "application/json", &bytes);
            }
            let store = ctx.store()?;
            let snap = store.snapshot(Some(&ctx.repo_root), 8)?;
            let json = serde_json::to_vec(&snap)?;
            write_response(&mut stream, "200 OK", "application/json", &json)
        }
        ("GET", "/api/events") => serve_sse(&mut stream, ctx),
        ("GET", "/api/metrics") => {
            if let Some(fix) = &ctx.fixture {
                let v: serde_json::Value = serde_json::from_slice(&std::fs::read(fix)?)?;
                if let Some(explicit) = v.get("metrics_summary") {
                    return write_response(&mut stream, "200 OK", "application/json", &serde_json::to_vec(explicit)?);
                }
                let entries: Vec<metrics::CardMetrics> = v
                    .get("tasks")
                    .and_then(|a| a.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|it| it.get("metrics").cloned())
                            .filter_map(|m| serde_json::from_value(m).ok())
                            .collect()
                    })
                    .unwrap_or_default();
                let summary = metrics::summarize(&entries);
                return write_response(&mut stream, "200 OK", "application/json", &serde_json::to_vec(&summary)?);
            }
            let summary = metrics::summarize(&metrics::load_all(&ctx.orch_dir));
            write_response(&mut stream, "200 OK", "application/json", &serde_json::to_vec(&summary)?)
        }
        ("GET", p) if p.starts_with("/api/feed/") => {
            let id = percent_decode(&p["/api/feed/".len()..]);
            if let Some(fix) = &ctx.fixture {
                let v: serde_json::Value = serde_json::from_slice(&std::fs::read(fix)?)?;
                let feed = v
                    .get("tasks")
                    .and_then(|a| a.as_array())
                    .and_then(|arr| arr.iter().find(|it| it.pointer("/task/id").and_then(|s| s.as_str()) == Some(id.as_str())))
                    .and_then(|it| it.get("feed"))
                    .cloned()
                    .unwrap_or_else(|| serde_json::json!([]));
                return write_response(&mut stream, "200 OK", "application/json", &serde_json::to_vec(&feed)?);
            }
            let store = ctx.store()?;
            let events = store.read_feed(&id, 200);
            let json = serde_json::to_vec(&events)?;
            write_response(&mut stream, "200 OK", "application/json", &json)
        }
        ("GET", p) if p.starts_with("/api/card/") => {
            let id = percent_decode(&p["/api/card/".len()..]);
            if let Some(fix) = &ctx.fixture {
                let v: serde_json::Value = serde_json::from_slice(&std::fs::read(fix)?)?;
                let Some(item) = v
                    .get("tasks")
                    .and_then(|a| a.as_array())
                    .and_then(|arr| arr.iter().find(|it| it.pointer("/task/id").and_then(|s| s.as_str()) == Some(id.as_str())))
                else {
                    return write_response(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#);
                };
                let payload = serde_json::json!({
                    "task": item.get("task").cloned().unwrap_or_default(),
                    "spec": item.get("spec").cloned().unwrap_or(serde_json::Value::Null),
                    "feed": item.get("feed").cloned().unwrap_or_else(|| serde_json::json!([])),
                    "decisions": v.get("decisions").cloned().unwrap_or_else(|| serde_json::json!([])),
                    "metrics": item.get("metrics").cloned().unwrap_or(serde_json::Value::Null),
                    "cycles": item.get("cycles").cloned().unwrap_or(serde_json::Value::Null),
                });
                return write_response(&mut stream, "200 OK", "application/json", &serde_json::to_vec(&payload)?);
            }
            let store = ctx.store()?;
            let q = store.load_queue()?;
            let Some(task) = q.tasks.into_iter().find(|t| t.id == id) else {
                return write_response(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#);
            };
            let spec = std::fs::read_to_string(store.spec_path(&id)).ok();
            let (cycles, feed) = store.read_activity(&id, 200, true);
            let decisions = store.matching_decisions(&task).unwrap_or_default();
            let card_metrics = metrics::latest_for_task(&store.root, &id);
            let payload = serde_json::json!({
                "task": task,
                "spec": spec,
                "feed": feed,
                "cycles": cycles,
                "decisions": decisions,
                "metrics": card_metrics,
            });
            write_response(&mut stream, "200 OK", "application/json", &serde_json::to_vec(&payload)?)
        }
        ("POST", "/api/pause") => {
            ctx.store()?.set_paused(true)?;
            write_json_ok(&mut stream, r#"{"paused":true}"#)
        }
        ("POST", "/api/resume") => {
            ctx.store()?.set_paused(false)?;
            write_json_ok(&mut stream, r#"{"paused":false}"#)
        }
        ("POST", p) if p.starts_with("/api/approve/") => {
            let id = percent_decode(&p["/api/approve/".len()..]);
            let v: serde_json::Value = if body.iter().all(|b| b.is_ascii_whitespace()) {
                serde_json::Value::Null
            } else {
                match serde_json::from_slice(&body) {
                    Ok(v) => v,
                    Err(_) => {
                        return write_response(
                            &mut stream,
                            "400 Bad Request",
                            "application/json",
                            br#"{"error":"invalid json body"}"#,
                        );
                    }
                }
            };
            let answer = v.get("answer").and_then(|s| s.as_str()).unwrap_or("").trim().to_string();
            approve_task(&ctx.store()?, &id, (!answer.is_empty()).then_some(answer.as_str()))?;
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/park/") => {
            let id = percent_decode(&p["/api/park/".len()..]);
            let store = ctx.store()?;
            store.update_task(&id, |t| t.status = "parked".into())?;
            let _ = store.append_step(&id, "info", "parked", None, "Parked from board");
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/requeue/") => {
            let id = percent_decode(&p["/api/requeue/".len()..]);
            let store = ctx.store()?;
            store.update_task(&id, |t| t.status = "queued".into())?;
            let _ = store.append_step(&id, "info", "requeued", None, "Re-queued from board");
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/stop/") => {
            let id = percent_decode(&p["/api/stop/".len()..]);
            stop_task(&ctx.store()?, &id)?;
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/priority/") => {
            let id = percent_decode(&p["/api/priority/".len()..]);
            let v: serde_json::Value = serde_json::from_slice(&body).unwrap_or_default();
            let priority = v.get("priority").and_then(|s| s.as_str()).unwrap_or("").trim();
            if !matches!(priority, "P0" | "P1" | "P2") {
                return write_response(
                    &mut stream,
                    "400 Bad Request",
                    "application/json",
                    br#"{"error":"priority must be P0, P1, or P2"}"#,
                );
            }
            match set_priority(&ctx.store()?, &id, priority) {
                Ok(()) => write_json_ok(&mut stream, &serde_json::json!({ "ok": true, "priority": priority }).to_string()),
                Err(_) => write_response(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#),
            }
        }
        ("POST", "/api/enqueue") => {
            let v: serde_json::Value = serde_json::from_slice(&body).unwrap_or_default();
            let title = v.get("title").and_then(|s| s.as_str()).unwrap_or("").trim();
            if title.is_empty() {
                return write_response(&mut stream, "400 Bad Request", "application/json", br#"{"error":"missing title"}"#);
            }
            let priority = v.get("priority").and_then(|s| s.as_str()).unwrap_or("P1").to_string();
            let notes = v.get("notes").and_then(|s| s.as_str()).map(str::trim).filter(|s| !s.is_empty()).map(String::from);
            let id = enqueue_task(&ctx.store()?, title, &priority, notes)?;
            write_json_ok(&mut stream, &serde_json::json!({ "ok": true, "id": id }).to_string())
        }
        ("POST", "/api/decision") => {
            let v: serde_json::Value = serde_json::from_slice(&body).unwrap_or_default();
            let rule = v.get("rule").and_then(|s| s.as_str()).unwrap_or("").trim();
            if rule.is_empty() {
                return write_response(&mut stream, "400 Bad Request", "application/json", br#"{"error":"missing rule"}"#);
            }
            let quote = v.get("quote").and_then(|s| s.as_str()).unwrap_or(rule).trim();
            let tags: Vec<String> = v
                .get("tags")
                .and_then(|a| a.as_array())
                .map(|arr| arr.iter().filter_map(|x| x.as_str().map(String::from)).collect())
                .unwrap_or_else(|| vec!["orchestration".into()]);
            let d = ctx.store()?.append_decision(quote, rule, tags)?;
            write_json_ok(&mut stream, &serde_json::to_string(&d)?)
        }
        _ => write_response(&mut stream, "404 Not Found", "text/plain", b"not found"),
    }
}

fn serve_sse(stream: &mut TcpStream, ctx: &ServerCtx) -> Result<()> {
    let _ = stream.set_read_timeout(None);
    let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
    stream.write_all(
        b"HTTP/1.1 200 OK\r\n\
          Content-Type: text/event-stream\r\n\
          Cache-Control: no-cache\r\n\
          Connection: keep-alive\r\n\
          X-Accel-Buffering: no\r\n\r\n",
    )?;
    stream.flush()?;

    let mut last_fp: u64 = 0;
    let mut ticks: u32 = 0;
    loop {
        if let Some(fix) = &ctx.fixture {
            let bytes = std::fs::read(fix).unwrap_or_default();
            let fp = u64::from_le_bytes(blake3::hash(&bytes).as_bytes()[..8].try_into().unwrap());
            if fp != last_fp || ticks == 0 {
                last_fp = fp;
                let text = String::from_utf8_lossy(&bytes).replace(['\r', '\n'], " ");
                let payload = format!("data: {text}\n\n");
                if stream.write_all(payload.as_bytes()).is_err() || stream.flush().is_err() {
                    break;
                }
            } else if ticks.is_multiple_of(20) {
                if stream.write_all(b": keepalive\n\n").is_err() || stream.flush().is_err() {
                    break;
                }
            }
            ticks = ticks.wrapping_add(1);
            thread::sleep(Duration::from_millis(500));
            continue;
        }
        let store = ctx.store()?;
        let fp = store.fingerprint();
        let has_active = store
            .load_runtime()
            .ok()
            .is_some_and(|rt| rt.slots.values().any(|s| s.task_id.is_some()));
        // Push immediately on any file change, or every 5s while a slot is active so elapsed/idle stay live.
        if fp != last_fp || ticks == 0 || (has_active && ticks.is_multiple_of(10)) {
            last_fp = fp;
            let snap = store.snapshot(Some(&ctx.repo_root), 8)?;
            let payload = format!("data: {}\n\n", serde_json::to_string(&snap)?);
            if stream.write_all(payload.as_bytes()).is_err() || stream.flush().is_err() {
                break;
            }
        } else if ticks.is_multiple_of(20) {
            if stream.write_all(b": keepalive\n\n").is_err() || stream.flush().is_err() {
                break;
            }
        }
        ticks = ticks.wrapping_add(1);
        thread::sleep(Duration::from_millis(500));
    }
    Ok(())
}

pub fn approve_task(store: &Store, id: &str, answer: Option<&str>) -> Result<()> {
    // Card-specific approval answers stay scoped to this task's `decision_answer` (never appended
    // to global `decisions.toml`, which is reserved for project-wide rules via `/api/decision`).
    // Explicit human approval extends the monotonic attempt budget by exactly +1 attempt.
    let policy_max = store
        .load_queue()
        .map(|q| q.policy.max_attempts.max(1))
        .unwrap_or(4);
    store.update_task(id, |t| {
        t.status = "queued".into();
        t.decision_prompt = None;
        t.merge_retries = 0;
        t.merge_feedback = None;
        let cur_budget = t.attempt_budget.unwrap_or(policy_max);
        if t.attempts >= cur_budget {
            t.attempt_budget = Some(t.attempts + 1);
        }
        if let Some(ans) = answer {
            t.decision_answer = Some(ans.to_string());
        }
    })?;
    let msg = match answer {
        Some(ans) => format!("Approved & re-queued with decision: {ans}"),
        None => "Approved & re-queued".into(),
    };
    store.append_step(id, "info", "requeued", None, msg)?;
    Ok(())
}

pub fn set_priority(store: &Store, id: &str, priority: &str) -> Result<()> {
    let mut prev = String::new();
    store.update_task(id, |t| {
        prev = std::mem::replace(&mut t.priority, priority.to_string());
    })?;
    if prev != priority {
        let _ = store.append_feed(id, "info", format!("Priority {prev} → {priority} from board"));
    }
    Ok(())
}

pub fn stop_task(store: &Store, id: &str) -> Result<()> {
    // Write cancel request FIRST so the worker's phase loop catches it cleanly, autosaves WIP,
    // and never transitions into VERIFY after the child process tree is killed.
    store.request_cancel(id)?;
    let mut killed_pids = Vec::new();
    let mut had_slot = false;
    store.mutate_runtime(|rt| {
        for slot in rt.slots.values_mut() {
            if slot.task_id.as_deref() == Some(id) {
                had_slot = true;
                if let Some(pid) = slot.pid {
                    killed_pids.push(pid);
                }
                slot.last_line = format!("Stopping {id}...");
            }
        }
    })?;
    for pid in killed_pids {
        let _ = kill_process_tree(pid);
    }
    store.update_task(id, |t| t.status = "parked".into())?;
    if !had_slot {
        // No active worker thread to consume the cancel flag.
        store.clear_cancel(id);
        store.append_step(id, "warn", "parked", None, "Stopped & parked by operator")?;
    } else {
        store.append_feed(id, "warn", "Stop requested — terminating process tree and saving WIP")?;
    }
    Ok(())
}

pub fn enqueue_task(store: &Store, title: &str, priority: &str, notes: Option<String>) -> Result<String> {
    store.with_lock(|| {
        let mut q = store.load_queue()?;
        let slug: String = title
            .to_lowercase()
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect();
        let slug: String = slug
            .split('-')
            .filter(|s| !s.is_empty())
            .take(4)
            .collect::<Vec<_>>()
            .join("-");
        let base = if slug.is_empty() { "task".to_string() } else { slug };
        let mut id = base.clone();
        let mut n = 2;
        while q.tasks.iter().any(|t| t.id == id) {
            id = format!("{base}-{n}");
            n += 1;
        }
        q.tasks.push(Task {
            id: id.clone(),
            priority: priority.to_string(),
            status: "queued".into(),
            title: title.to_string(),
            design_ref: None,
            depends_on: Vec::new(),
            worker: Some("astra".into()),
            reviewer: Some("opus-diff-only".into()),
            deletes: None,
            proof: None,
            branch: None,
            lane: None,
            commit: None,
            started_at: None,
            merged_at: None,
            tags: Vec::new(),
            notes,
            decision_prompt: None,
            decision_answer: None,
            merge_retries: 0,
            merge_feedback: None,
            attempts: 0,
            attempt_budget: None,
            review_backlog: Vec::new(),
        });
        store.save_queue(&q)?;
        store.append_feed(&id, "info", format!("Enqueued ({priority}): {title}"))?;
        Ok(id)
    })
}

fn write_login_redirect(stream: &mut TcpStream, token: &str, is_https: bool) -> Result<()> {
    let secure = if is_https { "; Secure" } else { "" };
    let resp = format!(
        "HTTP/1.1 303 See Other\r\nLocation: /\r\nSet-Cookie: {COOKIE_NAME}={}; Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict{secure}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
        token.trim()
    );
    stream.write_all(resp.as_bytes())?;
    stream.flush()?;
    Ok(())
}

fn write_redirect(stream: &mut TcpStream, location: &str) -> Result<()> {
    let resp = format!(
        "HTTP/1.1 303 See Other\r\nLocation: {location}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    );
    stream.write_all(resp.as_bytes())?;
    stream.flush()?;
    Ok(())
}

fn extract_cookie(header: &str, name: &str) -> Option<String> {
    for part in header.split(';') {
        if let Some((k, v)) = part.trim().split_once('=')
            && k.trim() == name
        {
            return Some(v.trim().to_string());
        }
    }
    None
}

fn extract_form_field(qs: &str, key: &str) -> Option<String> {
    for pair in qs.split('&') {
        if let Some((k, v)) = pair.split_once('=')
            && k == key
        {
            return Some(percent_decode(v));
        }
    }
    None
}

fn write_json_ok(stream: &mut TcpStream, body: &str) -> Result<()> {
    write_response(stream, "200 OK", "application/json", body.as_bytes())
}

fn write_response(stream: &mut TcpStream, status: &str, content_type: &str, body: &[u8]) -> Result<()> {
    let header = format!(
        "HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes())?;
    stream.write_all(body)?;
    stream.flush()?;
    let _ = stream.shutdown(std::net::Shutdown::Write);
    Ok(())
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3])
                && let Ok(b) = u8::from_str_radix(hex, 16)
            {
                out.push(b);
                i += 3;
                continue;
            }
        } else if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    use super::{
        ServerCtx, approve_task, enqueue_task, extract_cookie, extract_form_field,
        generate_passphrase, handle_client, percent_decode, stop_task,
    };
    use crate::orch::state::Store;
    use std::{
        fs,
        io::{Read, Write},
        net::{TcpListener, TcpStream},
        path::PathBuf,
        sync::Arc,
        thread,
    };

    fn http_get(ctx: Arc<ServerCtx>, req: &str) -> String {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let h = thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let _ = handle_client(stream, &ctx);
        });
        let mut client = TcpStream::connect(addr).unwrap();
        client.write_all(req.as_bytes()).unwrap();
        let _ = client.shutdown(std::net::Shutdown::Write);
        let mut resp = String::new();
        client.read_to_string(&mut resp).unwrap();
        h.join().unwrap();
        resp
    }

    #[test]
    fn fixture_mode_serves_state_and_card_without_auth() -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("wc-orch-fixture-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(&base)?;
        let fix = base.join("fixture.json");
        fs::write(
            &fix,
            r#"{"paused":true,"tasks":[{"task":{"id":"t1","priority":"P0","status":"queued","title":"Demo"},"column":"queued","runnable":false,"held_by":"paused","has_spec":false,"feed":[]}],"slots":[],"decisions":[]}"#,
        )?;
        let ctx = Arc::new(ServerCtx {
            orch_dir: base.join("orch"),
            pool_dir: base.join("pool"),
            repo_root: PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../.."),
            auth_hash: None,
            fixture: Some(fix),
        });
        let st = http_get(Arc::clone(&ctx), "GET /api/state HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(st.starts_with("HTTP/1.1 200 OK"), "{st}");
        assert!(st.contains("\"held_by\":\"paused\""));

        let card = http_get(Arc::clone(&ctx), "GET /api/card/t1 HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(card.starts_with("HTTP/1.1 200 OK"), "{card}");
        assert!(card.contains("\"title\":\"Demo\""));

        let met = http_get(Arc::clone(&ctx), "GET /api/metrics HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(met.starts_with("HTTP/1.1 200 OK"), "{met}");
        assert!(met.contains("\"runs\":0"));

        let _ = fs::remove_dir_all(&base);
        Ok(())
    }

    #[test]
    fn stop_task_sets_cancel_flag_when_slot_active_and_parks() -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("wc-orch-stop-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let store = Store::open(Some(base.join("orch")), Some(base.join("pool")))?;
        let id = enqueue_task(&store, "Active card", "P0", None)?;
        store.mutate_runtime(|rt| {
            rt.slots.insert(
                "slot-1".into(),
                crate::orch::state::SlotState {
                    slot: "slot-1".into(),
                    task_id: Some(id.clone()),
                    branch: Some("orch/active".into()),
                    phase: "VERIFY".into(),
                    worker: Some("astra".into()),
                    pid: None,
                    owner_pid: None,
                    started_at: 100,
                    last_activity: 100,
                    turns: 5,
                    tokens: 1200,
                    ci_round: 0,
                    verify_done: None,
                    verify_total: None,
                    waiting_verify: false,
                    last_line: "Running verify".into(),
                },
            );
        })?;
        stop_task(&store, &id)?;
        assert!(store.is_cancelled(&id), "cancel flag must remain set for active worker loop");
        let q = store.load_queue()?;
        assert_eq!(q.tasks.iter().find(|t| t.id == id).unwrap().status, "parked");
        let _ = fs::remove_dir_all(&base);
        Ok(())
    }

    #[test]
    fn approve_task_does_not_leak_into_global_decisions_and_extends_budget_by_one() -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("wc-orch-approve-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let store = Store::open(Some(base.join("orch")), Some(base.join("pool")))?;
        let id = enqueue_task(&store, "Card A", "P0", None)?;
        store.update_task(&id, |t| {
            t.status = "blocked_on_decision".into();
            t.attempts = 4;
        })?;
        approve_task(&store, &id, Some("Card-only instruction"))?;
        assert!(
            store.load_decisions()?.decision.is_empty(),
            "card approval answer must never be appended to global decisions.toml"
        );
        let t = store.load_queue()?.tasks.into_iter().find(|t| t.id == id).unwrap();
        assert_eq!(t.status, "queued");
        assert_eq!(t.attempts, 4, "attempts must stay monotonic");
        assert_eq!(t.attempt_budget, Some(5), "approval extends budget by +1");
        assert_eq!(t.decision_answer.as_deref(), Some("Card-only instruction"));
        let _ = fs::remove_dir_all(&base);
        Ok(())
    }

    #[test]
    fn passphrase_and_cookie_extraction_work() {
        let phrase = generate_passphrase();
        let parts: Vec<&str> = phrase.split('-').collect();
        assert_eq!(parts.len(), 4);
        assert!(parts.iter().all(|w| !w.is_empty() && w.chars().all(|c| c.is_ascii_lowercase())));
        assert_eq!(
            extract_cookie("a=1; wc_orch_auth=amber-anvil-ridge-pine; b=2", "wc_orch_auth").as_deref(),
            Some("amber-anvil-ridge-pine")
        );
        assert_eq!(
            extract_form_field("foo=1&token=amber-anvil-ridge-pine", "token").as_deref(),
            Some("amber-anvil-ridge-pine")
        );
    }

    #[test]
    fn percent_decode_handles_encoded_task_ids() {
        assert_eq!(percent_decode("msg-step-3%20foo+bar"), "msg-step-3 foo bar");
    }

    #[test]
    fn enqueue_and_approve_roundtrip_in_temp_store() -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("wc-orch-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let store = Store::open(Some(base.join("orch")), Some(base.join("pool")))?;
        let id = enqueue_task(&store, "Fix nav corner case", "P1", Some("note".into()))?;
        assert_eq!(id, "fix-nav-corner-case");

        store.update_task(&id, |t| {
            t.status = "blocked_on_decision".into();
            t.decision_prompt = Some("Keep old fallback?".into());
        })?;
        approve_task(&store, &id, Some("No fallback, delete it"))?;

        let q = store.load_queue()?;
        let t = q.tasks.iter().find(|x| x.id == id).unwrap();
        assert_eq!(t.status, "queued");
        assert!(t.decision_prompt.is_none());
        assert_eq!(t.decision_answer.as_deref(), Some("No fallback, delete it"));
        assert_eq!(store.load_decisions()?.decision.len(), 0);
        let _ = fs::remove_dir_all(&base);
        Ok(())
    }

    #[test]
    fn post_priority_updates_task_and_validates_values() -> anyhow::Result<()> {
        let base = std::env::temp_dir().join(format!("wc-orch-prio-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let store = Store::open(Some(base.join("orch")), Some(base.join("pool")))?;
        let id = enqueue_task(&store, "Test priority card", "P2", None)?;
        let ctx = Arc::new(ServerCtx {
            orch_dir: base.join("orch"),
            pool_dir: base.join("pool"),
            repo_root: PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../.."),
            auth_hash: None,
            fixture: None,
        });

        let bad_body = r#"{"priority":"P0-PRE"}"#;
        let bad_req = format!(
            "POST /api/priority/{id} HTTP/1.1\r\nHost: localhost\r\nContent-Length: {}\r\n\r\n{bad_body}",
            bad_body.len()
        );
        let bad = http_get(Arc::clone(&ctx), &bad_req);
        assert!(bad.starts_with("HTTP/1.1 400 Bad Request"), "{bad}");

        let ok_body = r#"{"priority":"P0"}"#;
        let ok_req = format!(
            "POST /api/priority/{id} HTTP/1.1\r\nHost: localhost\r\nContent-Length: {}\r\n\r\n{ok_body}",
            ok_body.len()
        );
        let ok = http_get(Arc::clone(&ctx), &ok_req);
        assert!(ok.starts_with("HTTP/1.1 200 OK"), "{ok}");

        let q = store.load_queue()?;
        let t = q.tasks.iter().find(|x| x.id == id).unwrap();
        assert_eq!(t.priority, "P0");
        let feed = store.read_feed(&id, 5);
        assert!(feed.iter().any(|ev| ev.msg == "Priority P2 → P0 from board"));
        let _ = fs::remove_dir_all(&base);
        Ok(())
    }
}
