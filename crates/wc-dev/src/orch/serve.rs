//! Minimal zero-dependency localhost (`127.0.0.1`) HTTP + SSE server for the Kanban card board.
//! Intended to sit behind Cloudflare Tunnel + Cloudflare Access for phone reachability, and
//! consumed locally by `player/tools/orch_bridge.py` for WoW's Dev panel.
use crate::orch::state::{Store, Task, kill_pid};
use anyhow::{Context, Result};
use std::{
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    path::PathBuf,
    sync::Arc,
    thread,
    time::Duration,
};

const BOARD_HTML: &str = include_str!("board.html");

struct ServerCtx {
    orch_dir: PathBuf,
    pool_dir: PathBuf,
    repo_root: PathBuf,
}

impl ServerCtx {
    fn store(&self) -> Result<Store> {
        Store::open(Some(self.orch_dir.clone()), Some(self.pool_dir.clone()))
    }
}

pub fn run(store: &Store, repo_root: PathBuf, port: u16) -> Result<()> {
    let addr = format!("127.0.0.1:{port}");
    let listener = TcpListener::bind(&addr).with_context(|| format!("binding {addr}"))?;
    let ctx = Arc::new(ServerCtx {
        orch_dir: store.root.clone(),
        pool_dir: store.pool.clone(),
        repo_root,
    });
    println!("wc-dev orch Kanban board listening on http://{addr}/ (localhost only; front with Cloudflare Tunnel)");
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
    let raw_path = parts[1].split('?').next().unwrap_or("/");

    let mut content_len: usize = 0;
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line)? == 0 || line == "\r\n" || line == "\n" {
            break;
        }
        if let Some((k, v)) = line.split_once(':')
            && k.trim().eq_ignore_ascii_case("content-length")
        {
            content_len = v.trim().parse().unwrap_or(0).min(1_048_576);
        }
    }
    let mut body = vec![0u8; content_len];
    if content_len > 0 {
        reader.read_exact(&mut body)?;
    }

    match (method, raw_path) {
        ("GET", "/") | ("GET", "/index.html") => {
            write_response(&mut stream, "200 OK", "text/html; charset=utf-8", BOARD_HTML.as_bytes())
        }
        ("GET", "/api/state") => {
            let store = ctx.store()?;
            let snap = store.snapshot(Some(&ctx.repo_root), 8)?;
            let json = serde_json::to_vec(&snap)?;
            write_response(&mut stream, "200 OK", "application/json", &json)
        }
        ("GET", "/api/events") => serve_sse(&mut stream, ctx),
        ("GET", p) if p.starts_with("/api/feed/") => {
            let id = percent_decode(&p["/api/feed/".len()..]);
            let store = ctx.store()?;
            let events = store.read_feed(&id, 200);
            let json = serde_json::to_vec(&events)?;
            write_response(&mut stream, "200 OK", "application/json", &json)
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
            let v: serde_json::Value = serde_json::from_slice(&body).unwrap_or_default();
            let answer = v.get("answer").and_then(|s| s.as_str()).unwrap_or("").trim().to_string();
            approve_task(&ctx.store()?, &id, (!answer.is_empty()).then_some(answer.as_str()))?;
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/park/") => {
            let id = percent_decode(&p["/api/park/".len()..]);
            let store = ctx.store()?;
            store.update_task(&id, |t| t.status = "parked".into())?;
            let _ = store.append_feed(&id, "info", "Parked from board");
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/requeue/") => {
            let id = percent_decode(&p["/api/requeue/".len()..]);
            let store = ctx.store()?;
            store.update_task(&id, |t| t.status = "queued".into())?;
            let _ = store.append_feed(&id, "info", "Re-queued from board");
            write_json_ok(&mut stream, r#"{"ok":true}"#)
        }
        ("POST", p) if p.starts_with("/api/stop/") => {
            let id = percent_decode(&p["/api/stop/".len()..]);
            stop_task(&ctx.store()?, &id)?;
            write_json_ok(&mut stream, r#"{"ok":true}"#)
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
        let store = ctx.store()?;
        let fp = store.fingerprint();
        if fp != last_fp || ticks == 0 {
            last_fp = fp;
            let snap = store.snapshot(Some(&ctx.repo_root), 8)?;
            let payload = format!("data: {}\n\n", serde_json::to_string(&snap)?);
            if stream.write_all(payload.as_bytes()).is_err() || stream.flush().is_err() {
                break;
            }
        } else if ticks.is_multiple_of(20) {
            // 10s keepalive comment so proxies/tunnels never drop idle SSE connections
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
    if let Some(ans) = answer {
        let _ = store.append_decision(ans, ans, vec!["orchestration".into(), id.to_string()]);
    }
    store.update_task(id, |t| {
        t.status = "queued".into();
        t.decision_prompt = None;
        if let Some(ans) = answer {
            t.decision_answer = Some(ans.to_string());
        }
    })?;
    let msg = match answer {
        Some(ans) => format!("Approved & re-queued with decision: {ans}"),
        None => "Approved & re-queued".into(),
    };
    store.append_feed(id, "info", msg)?;
    Ok(())
}

pub fn stop_task(store: &Store, id: &str) -> Result<()> {
    let mut rt = store.load_runtime()?;
    for slot in rt.slots.values_mut() {
        if slot.task_id.as_deref() == Some(id) {
            if let Some(pid) = slot.pid {
                let _ = kill_pid(pid);
            }
            slot.task_id = None;
            slot.pid = None;
            slot.phase = "IDLE".into();
            slot.last_line = format!("Stopped {id}");
        }
    }
    store.save_runtime(&mut rt)?;
    store.update_task(id, |t| t.status = "parked".into())?;
    store.append_feed(id, "warn", "Stopped & parked by operator")?;
    Ok(())
}

pub fn enqueue_task(store: &Store, title: &str, priority: &str, notes: Option<String>) -> Result<String> {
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
        commit: None,
        tags: Vec::new(),
        notes,
        decision_prompt: None,
        decision_answer: None,
    });
    store.save_queue(&q)?;
    store.append_feed(&id, "info", format!("Enqueued ({priority}): {title}"))?;
    Ok(id)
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
    use super::{approve_task, enqueue_task, percent_decode};
    use crate::orch::state::Store;
    use std::fs;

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
        assert_eq!(store.load_decisions()?.decision.len(), 1);
        let _ = fs::remove_dir_all(&base);
        Ok(())
    }
}
