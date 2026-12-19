//! The board: a small localhost HTTP + SSE server, fronted by a Cloudflare Tunnel
//! (`orch.piefayth.dev`) and a 4-word passphrase cookie. Every answer is `commands`' view, and
//! every action is one of `commands`' player actions, so the board can never disagree with the
//! engine or do something the CLI cannot.
use crate::{
    commands,
    store::Store,
};
use anyhow::{Context, Result};
use std::{
    collections::hash_map::RandomState,
    hash::{BuildHasher, Hasher},
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    path::PathBuf,
    sync::Arc,
    thread,
    time::Duration,
};

/// The board page, read from the checkout on every request so an edit shows on the next refresh.
pub const BOARD_HTML: &str = "crates/wc-orch/board.html";
const COOKIE_NAME: &str = "wc_orch_auth";
/// Maximum HTTP request body accepted by the board (fits multiple screenshots on `/api/enqueue`).
const MAX_REQUEST_BODY: usize = 32 << 20;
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

pub struct Board {
    pub root: PathBuf,
    /// The checkout holding `BOARD_HTML`.
    pub repo: PathBuf,
    /// None serves without a passphrase (fixtures and the screenshot tool, on loopback only).
    pub token: Option<String>,
    /// Serve this status JSON instead of the live directory (for UI work and screenshots).
    pub fixture: Option<PathBuf>,
}

impl Board {
    fn store(&self) -> Result<Store> {
        Store::open(self.root.clone())
    }

    fn token_matches(&self, candidate: &str) -> bool {
        self.token.as_deref().is_none_or(|t| t == candidate.trim())
    }

    /// The board's status: the fixture verbatim, or the live view.
    fn status_json(&self) -> Result<Vec<u8>> {
        match &self.fixture {
            Some(f) => std::fs::read(f).with_context(|| format!("reading fixture {}", f.display())),
            None => {
                let store = self.store()?;
                let hold = crate::os::resource_hold(std::path::Path::new(&store.queue()?.policy.pool));
                Ok(serde_json::to_vec(&commands::status(&store, hold)?)?)
            }
        }
    }

    fn card_json(&self, id: &str) -> Result<Option<Vec<u8>>> {
        if let Some(f) = &self.fixture {
            let v: serde_json::Value = serde_json::from_slice(&std::fs::read(f)?)?;
            let card = v["cards"].as_array().and_then(|cards| cards.iter().find(|c| c["task"]["id"] == id)).cloned();
            return Ok(card.map(|c| serde_json::to_vec(&c)).transpose()?);
        }
        match commands::card(&self.store()?, id) {
            Ok(c) => Ok(Some(serde_json::to_vec(&c)?)),
            Err(_) => Ok(None),
        }
    }
}

/// Serve on `127.0.0.1:port` until the process ends.
pub fn run(board: Board, port: u16) -> Result<()> {
    let addr = format!("127.0.0.1:{port}");
    let listener = TcpListener::bind(&addr).with_context(|| format!("binding {addr}"))?;
    println!("wc-orch board on http://{addr}/");
    accept(listener, Arc::new(board));
    Ok(())
}

/// Serve on a free loopback port in the background; the port.
pub fn spawn(board: Board) -> Result<u16> {
    let listener = TcpListener::bind("127.0.0.1:0").context("binding a loopback port")?;
    let port = listener.local_addr()?.port();
    let board = Arc::new(board);
    thread::spawn(move || accept(listener, board));
    Ok(port)
}

fn accept(listener: TcpListener, board: Arc<Board>) {
    for stream in listener.incoming().flatten() {
        let board = Arc::clone(&board);
        thread::spawn(move || {
            let _ = handle(stream, &board);
        });
    }
}

/// The board's passphrase (`auth.token` in the directory), made on first use.
pub fn passphrase(root: &std::path::Path) -> Result<String> {
    let path = root.join("auth.token");
    if let Ok(existing) = std::fs::read_to_string(&path)
        && !existing.trim().is_empty()
    {
        return Ok(existing.trim().to_string());
    }
    let token = generate_passphrase();
    std::fs::write(&path, format!("{token}\n")).with_context(|| format!("writing {}", path.display()))?;
    Ok(token)
}

fn generate_passphrase() -> String {
    const WORDS: &[&str] = &[
        "amber", "anvil", "aspen", "atlas", "badge", "basalt", "beacon", "birch", "blade", "blaze", "brook", "cairn", "cedar",
        "cinder", "cliff", "clover", "cobalt", "comet", "copper", "coral", "crest", "crown", "delta", "drift", "dune", "echo",
        "elder", "ember", "falcon", "fern", "fjord", "flint", "forge", "frost", "gale", "garnet", "glade", "glint", "granite",
        "grove", "harbor", "haven", "hazel", "hearth", "helm", "heron", "hollow", "horizon", "indigo", "iron", "ivory", "jade",
        "jasper", "kelp", "kestrel", "kindle", "lantern", "larch", "laurel", "ledge", "lichen", "linden", "lotus", "lunar",
        "maple", "marble", "marsh", "meadow", "mesa", "mist", "moss", "nebula", "north", "oak", "obsidian", "ochre", "olive",
        "onyx", "opal", "orbit", "osprey", "otter", "peak", "pebble", "pelican", "perch", "pine", "plume", "prism", "pulse",
        "quartz", "quill", "raven", "reef", "ridge", "ripple", "river", "robin", "rowan", "ruby", "rune", "sable", "sage",
        "salmon", "sand", "sapphire", "scout", "sequoia", "shade", "shale", "shore", "silver", "slate", "solar", "sparrow",
        "spire", "spruce", "star", "steel", "stone", "storm", "summit", "swift", "talon", "thistle", "thorn", "tide", "timber",
        "topaz", "torch", "trail", "tundra", "umber", "vale", "vapor", "velvet", "verge", "vortex", "walnut", "warden", "watch",
        "wave", "willow", "zephyr",
    ];
    // A fresh random key per call (std's RandomState is seeded from the OS).
    (0..4)
        .map(|_| WORDS[(RandomState::new().build_hasher().finish() % WORDS.len() as u64) as usize])
        .collect::<Vec<_>>()
        .join("-")
}

struct Request {
    method: String,
    path: String,
    query: Option<String>,
    body: Vec<u8>,
    cookie: String,
    https: bool,
}

enum ReadRequest {
    Eof,
    TooLarge,
    Ok(Request),
}

fn read_request(stream: &TcpStream) -> Result<ReadRequest> {
    let mut reader = BufReader::new(stream.try_clone()?);
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
        return Ok(ReadRequest::Eof);
    }
    let mut parts = line.split_whitespace();
    let (Some(method), Some(target)) = (parts.next(), parts.next()) else {
        return Ok(ReadRequest::Eof);
    };
    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p.to_string(), Some(q.to_string())),
        None => (target.to_string(), None),
    };
    let (mut length, mut cookie, mut https) = (0usize, String::new(), false);
    loop {
        let mut header = String::new();
        if reader.read_line(&mut header)? == 0 || header.trim().is_empty() {
            break;
        }
        if let Some((k, v)) = header.split_once(':') {
            let (k, v) = (k.trim(), v.trim());
            if k.eq_ignore_ascii_case("content-length") {
                length = v.parse().unwrap_or(0);
            } else if k.eq_ignore_ascii_case("cookie") {
                cookie = v.to_string();
            } else if k.eq_ignore_ascii_case("x-forwarded-proto") {
                https = v.eq_ignore_ascii_case("https");
            }
        }
    }
    if length > MAX_REQUEST_BODY {
        return Ok(ReadRequest::TooLarge);
    }
    let mut body = vec![0; length];
    reader.read_exact(&mut body)?;
    Ok(ReadRequest::Ok(Request { method: method.to_string(), path, query, body, cookie, https }))
}

fn decode_enqueue_attachments(v: &serde_json::Value) -> Result<Vec<(String, Vec<u8>)>> {
    let Some(arr) = v.get("attachments") else {
        return Ok(Vec::new());
    };
    let Some(items) = arr.as_array() else {
        anyhow::bail!("attachments must be a list");
    };
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let name = item["name"].as_str().unwrap_or("image").to_string();
        let raw = item["data"].as_str().context("attachment missing base64 data")?;
        let b64 = raw.split_once(";base64,").map_or(raw, |(_, rest)| rest);
        let bytes = crate::store::b64_decode(b64).context("invalid base64 attachment")?;
        out.push((name, bytes));
    }
    Ok(out)
}

fn handle(mut stream: TcpStream, board: &Board) -> Result<()> {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(30)));
    let req = match read_request(&stream)? {
        ReadRequest::Eof => return respond(&mut stream, "400 Bad Request", "text/plain", b"bad request"),
        ReadRequest::TooLarge => {
            return respond(&mut stream, "413 Payload Too Large", "application/json", br#"{"error":"request body too large"}"#);
        }
        ReadRequest::Ok(req) => req,
    };
    let page = req.method == "GET" && (req.path == "/" || req.path == "/index.html");
    // A one-tap link (/?token=…) or the login form sets the cookie.
    let offered = match (page, req.method.as_str(), req.path.as_str()) {
        (true, _, _) => req.query.as_deref().and_then(|q| form_field(q, "token")),
        (_, "POST", "/api/login") => form_field(&String::from_utf8_lossy(&req.body), "token"),
        _ => None,
    };
    if let Some(token) = offered {
        if board.token_matches(&token) {
            return login(&mut stream, &token, req.https);
        }
        thread::sleep(Duration::from_secs(1));
        return redirect(&mut stream, "/?bad=1");
    }
    if !cookie(&req.cookie, COOKIE_NAME).is_some_and(|t| board.token_matches(&t)) && board.token.is_some() {
        return match page {
            true => respond(&mut stream, "401 Unauthorized", "text/html; charset=utf-8", LOGIN_HTML.as_bytes()),
            false => respond(&mut stream, "401 Unauthorized", "application/json", br#"{"error":"unauthorized"}"#),
        };
    }
    let id = |prefix: &str| req.path.strip_prefix(prefix).map(percent_decode);
    let pair = |prefix: &str| {
        req.path
            .strip_prefix(prefix)
            .and_then(|rest| rest.split_once('/'))
            .map(|(a, b)| (percent_decode(a), percent_decode(b)))
    };
    // Raw binary image uploads do not carry JSON.
    let json: serde_json::Value = if req.method == "POST" && !req.path.starts_with("/api/attach/") {
        serde_json::from_slice(&req.body).unwrap_or_default()
    } else {
        serde_json::Value::Null
    };
    let roles = || Ok::<_, anyhow::Error>(serde_json::from_value::<crate::model::Roles>(json.clone())?);
    let text = |key: &str| json[key].as_str().map(str::trim).filter(|s| !s.is_empty()).map(String::from);
    let err_json = |stream: &mut TcpStream, e: anyhow::Error| {
        respond(stream, "400 Bad Request", "application/json", serde_json::json!({ "error": format!("{e:#}") }).to_string().as_bytes())
    };
    let done = |stream: &mut TcpStream, r: Result<()>| match r {
        Ok(()) => respond(stream, "200 OK", "application/json", br#"{"ok":true}"#),
        Err(e) => err_json(stream, e),
    };
    match req.method.as_str() {
        "GET" if page => match std::fs::read(board.repo.join(BOARD_HTML)) {
            Ok(html) => respond(&mut stream, "200 OK", "text/html; charset=utf-8", &html),
            Err(e) => respond(&mut stream, "500 Internal Server Error", "text/plain", format!("{BOARD_HTML}: {e}").as_bytes()),
        },
        "GET" if req.path == "/api/state" => respond(&mut stream, "200 OK", "application/json", &board.status_json()?),
        "GET" if req.path == "/api/events" => events(&mut stream, board),
        "GET" if id("/api/card/").is_some() => match board.card_json(&id("/api/card/").unwrap_or_default())? {
            Some(card) => respond(&mut stream, "200 OK", "application/json", &card),
            None => respond(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#),
        },
        "GET" if pair("/api/attachment/").is_some() => {
            let (card_id, name) = pair("/api/attachment/").unwrap_or_default();
            match board.store().and_then(|s| s.read_attachment(&card_id, &name)) {
                Ok((bytes, mime)) => respond_with(&mut stream, "200 OK", mime, "private, max-age=3600", &bytes),
                Err(_) => respond(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#),
            }
        }
        "POST" if board.fixture.is_some() => respond(&mut stream, "409 Conflict", "application/json", br#"{"error":"fixture is read-only"}"#),
        "POST" if req.path == "/api/pause" => done(&mut stream, board.store().and_then(|s| s.set_paused(true))),
        "POST" if req.path == "/api/resume" => done(&mut stream, board.store().and_then(|s| s.set_paused(false))),
        "POST" if id("/api/grant/").is_some() => {
            done(&mut stream, board.store().and_then(|s| commands::grant(&s, &id("/api/grant/").unwrap_or_default(), text("answer"))))
        }
        "POST" if id("/api/stop/").is_some() => done(&mut stream, board.store().and_then(|s| commands::stop(&s, &id("/api/stop/").unwrap_or_default()))),
        "POST" if id("/api/archive/").is_some() => done(&mut stream, board.store().and_then(|s| commands::archive(&s, &id("/api/archive/").unwrap_or_default()))),
        "POST" if id("/api/delete/").is_some() => done(&mut stream, board.store().and_then(|s| commands::delete(&s, &id("/api/delete/").unwrap_or_default()))),
        "POST" if id("/api/attach/").is_some() => {
            let card_id = id("/api/attach/").unwrap_or_default();
            let name = req.query.as_deref().and_then(|q| form_field(q, "name")).unwrap_or_else(|| "image".into());
            match board.store().and_then(|s| commands::attach(&s, &card_id, &name, &req.body)) {
                Ok(att) => respond(&mut stream, "200 OK", "application/json", serde_json::json!({ "ok": true, "attachment": att }).to_string().as_bytes()),
                Err(e) => err_json(&mut stream, e),
            }
        }
        "POST" if pair("/api/detach/").is_some() => {
            let (card_id, name) = pair("/api/detach/").unwrap_or_default();
            done(&mut stream, board.store().and_then(|s| commands::detach(&s, &card_id, &name)))
        }
        "POST" if id("/api/priority/").is_some() => done(
            &mut stream,
            board.store().and_then(|s| commands::set_priority(&s, &id("/api/priority/").unwrap_or_default(), &text("priority").unwrap_or_default())),
        ),
        // An empty field unsets it (`Roles::apply`).
        "POST" if id("/api/assign/").is_some() => {
            done(&mut stream, roles().and_then(|r| board.store().and_then(|s| commands::assign(&s, &id("/api/assign/").unwrap_or_default(), &r))))
        }
        "POST" if req.path == "/api/defaults" => done(&mut stream, roles().and_then(|r| board.store().and_then(|s| commands::set_defaults(&s, &r)))),
        "POST" if req.path == "/api/slots" => match json["slots"].as_u64() {
            None => respond(&mut stream, "400 Bad Request", "application/json", br#"{"error":"slots must be a number"}"#),
            Some(n) => done(&mut stream, board.store().and_then(|s| commands::set_slots(&s, n as usize))),
        },
        "POST" if req.path == "/api/enqueue" => match text("title") {
            None => respond(&mut stream, "400 Bad Request", "application/json", br#"{"error":"missing title"}"#),
            Some(title) => {
                let res = decode_enqueue_attachments(&json).and_then(|atts| {
                    board
                        .store()
                        .and_then(|s| commands::enqueue(&s, &title, &text("priority").unwrap_or_else(|| "P1".into()), text("notes"), &atts))
                });
                match res {
                    Ok(id) => respond(&mut stream, "200 OK", "application/json", serde_json::json!({ "ok": true, "id": id }).to_string().as_bytes()),
                    Err(e) => err_json(&mut stream, e),
                }
            }
        },
        _ => respond(&mut stream, "404 Not Found", "text/plain", b"not found"),
    }
}

/// Server-sent events: the status whenever it changes, and a keepalive every ten seconds.
fn events(stream: &mut TcpStream, board: &Board) -> Result<()> {
    let _ = stream.set_read_timeout(None);
    let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
    stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\nX-Accel-Buffering: no\r\n\r\n")?;
    let (mut last, mut quiet) = (Vec::new(), 0u32);
    loop {
        let now = board.status_json()?;
        let sent = if now != last {
            let line = String::from_utf8_lossy(&now).replace(['\r', '\n'], " ");
            last = now;
            quiet = 0;
            stream.write_all(format!("data: {line}\n\n").as_bytes())
        } else if quiet >= 10 {
            quiet = 0;
            stream.write_all(b": keepalive\n\n")
        } else {
            quiet += 1;
            Ok(())
        };
        if sent.and_then(|()| stream.flush()).is_err() {
            return Ok(());
        }
        thread::sleep(Duration::from_secs(1));
    }
}

fn login(stream: &mut TcpStream, token: &str, https: bool) -> Result<()> {
    let secure = if https { "; Secure" } else { "" };
    stream.write_all(
        format!(
            "HTTP/1.1 303 See Other\r\nLocation: /\r\nSet-Cookie: {COOKIE_NAME}={}; Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict{secure}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            token.trim()
        )
        .as_bytes(),
    )?;
    Ok(stream.flush()?)
}

fn redirect(stream: &mut TcpStream, location: &str) -> Result<()> {
    stream.write_all(format!("HTTP/1.1 303 See Other\r\nLocation: {location}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").as_bytes())?;
    Ok(stream.flush()?)
}

fn respond(stream: &mut TcpStream, status: &str, content_type: &str, body: &[u8]) -> Result<()> {
    respond_with(stream, status, content_type, "no-store", body)
}

fn respond_with(stream: &mut TcpStream, status: &str, content_type: &str, cache: &str, body: &[u8]) -> Result<()> {
    stream.write_all(
        format!(
            "HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: {cache}\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n",
            body.len()
        )
        .as_bytes(),
    )?;
    stream.write_all(body)?;
    stream.flush()?;
    let _ = stream.shutdown(std::net::Shutdown::Write);
    Ok(())
}

fn cookie(header: &str, name: &str) -> Option<String> {
    header.split(';').find_map(|part| part.trim().split_once('=').filter(|(k, _)| k.trim() == name).map(|(_, v)| v.trim().to_string()))
}

fn form_field(query: &str, key: &str) -> Option<String> {
    query.split('&').find_map(|pair| pair.split_once('=').filter(|(k, _)| *k == key).map(|(_, v)| percent_decode(v)))
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 3 <= bytes.len() => {
                match std::str::from_utf8(&bytes[i + 1..i + 3]).ok().and_then(|h| u8::from_str_radix(h, 16).ok()) {
                    Some(b) => {
                        out.push(b);
                        i += 3;
                    }
                    None => {
                        out.push(b'%');
                        i += 1;
                    }
                }
            }
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            b => {
                out.push(b);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        model::{Roles, Task},
        store::Store,
    };
    use std::fs;

    fn get(port: u16, request: &str) -> String {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        s.write_all(request.as_bytes()).unwrap();
        let mut out = String::new();
        s.read_to_string(&mut out).unwrap();
        out
    }

    fn post(port: u16, path: &str, body: &str, cookie: &str) -> String {
        get(port, &format!("POST {path} HTTP/1.1\r\nCookie: {cookie}\r\nContent-Length: {}\r\n\r\n{body}", body.len()))
    }

    fn board(name: &str, token: Option<&str>) -> (Store, u16) {
        let root = std::env::temp_dir().join(format!("wc-orch-serve-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let store = Store::open(root.clone()).unwrap();
        store
            .edit_queue(|q| {
                q.tasks.push(Task { id: "c1".into(), title: "One".into(), priority: "P1".into(), ..Default::default() });
                Ok(())
            })
            .unwrap();
        let repo = root.join("repo");
        fs::create_dir_all(repo.join("crates/wc-orch")).unwrap();
        fs::write(repo.join(BOARD_HTML), "<html>board</html>").unwrap();
        let port = spawn(Board { root, repo, token: token.map(String::from), fixture: None }).unwrap();
        (store, port)
    }

    #[test]
    fn without_the_passphrase_only_the_login_page_answers() {
        let (_, port) = board("auth", Some("amber-anvil-aspen-atlas"));
        assert!(get(port, "GET / HTTP/1.1\r\n\r\n").contains("Unlock Board"));
        assert!(get(port, "GET /api/state HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 401"));
        assert!(post(port, "/api/pause", "", "").starts_with("HTTP/1.1 401"));
        let bad = get(port, "GET /?token=wrong HTTP/1.1\r\n\r\n");
        assert!(bad.contains("Location: /?bad=1"));
        let good = get(port, "GET /?token=amber-anvil-aspen-atlas HTTP/1.1\r\n\r\n");
        assert!(good.contains("Set-Cookie: wc_orch_auth=amber-anvil-aspen-atlas"));
        let page = get(port, "GET / HTTP/1.1\r\nCookie: wc_orch_auth=amber-anvil-aspen-atlas\r\n\r\n");
        assert!(page.ends_with("<html>board</html>"));
    }

    #[test]
    fn state_card_and_actions_are_the_engine_s() {
        let (store, port) = board("actions", None);
        let state = get(port, "GET /api/state HTTP/1.1\r\n\r\n");
        let body: serde_json::Value = serde_json::from_str(state.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(body["cards"][0]["task"]["id"], "c1");
        assert_eq!(body["cards"][0]["state"]["stage"], "work");
        assert!(get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n").contains("\"journal\""));
        assert!(get(port, "GET /api/card/nope HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 404"));

        assert!(post(port, "/api/stop/c1", "", "").contains("\"ok\":true"));
        assert_eq!(crate::runner::View::read(&store).unwrap().states[0].stage, crate::machine::Stage::Parked);
        assert!(post(port, "/api/grant/c1", r#"{"answer":"go on"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/grant/c1", "", "").starts_with("HTTP/1.1 400"), "not waiting on you any more");
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P0"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P9"}"#, "").starts_with("HTTP/1.1 400"));
        assert_eq!(store.queue().unwrap().tasks[0].priority, "P0");
        let assign = r#"{"worker":"agy","model":"gemini-4-neon-high","reviewer":"claude","review_model":"opus"}"#;
        assert!(post(port, "/api/assign/c1", assign, "").contains("\"ok\":true"));
        assert!(post(port, "/api/assign/c1", r#"{"model":""}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/assign/c1", r#"{"worker":"gpt"}"#, "").starts_with("HTTP/1.1 400"));
        assert!(post(port, "/api/assign/c1", r#"{"reviewer":"opus"}"#, "").starts_with("HTTP/1.1 400"), "a reviewer is an agent");
        let agy_reviewed_by_opus = Roles { worker: Some("agy".into()), model: None, reviewer: Some("claude".into()), review_model: Some("opus".into()) };
        assert_eq!(store.queue().unwrap().tasks[0].roles, agy_reviewed_by_opus);
        assert!(post(port, "/api/defaults", r#"{"worker":"agy","reviewer":"claude","review_model":"opus"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/enqueue", r#"{"title":"Agy does this"}"#, "").contains("\"ok\":true"));
        assert_eq!(store.queue().unwrap().tasks.last().unwrap().roles, agy_reviewed_by_opus, "a new card takes the defaults");
        assert!(post(port, "/api/slots", r#"{"slots":3}"#, "").contains("\"ok\":true"));
        assert_eq!(store.queue().unwrap().policy.max_wip, 3);
        assert!(post(port, "/api/enqueue", r#"{"title":"Fix the thing","priority":"P2"}"#, "").contains("fix-the-thing"));
        assert!(post(port, "/api/pause", "", "").contains("\"ok\":true"));
        assert!(store.paused());
    }

    #[test]
    fn a_fixture_is_served_read_only() {
        let root = std::env::temp_dir().join(format!("wc-orch-serve-fixture-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let fixture = root.join("state.json");
        fs::write(&fixture, r#"{"cards":[{"task":{"id":"f1"},"state":{"stage":"ready"}}]}"#).unwrap();
        let port = spawn(Board { root: root.join("orch"), repo: root.clone(), token: None, fixture: Some(fixture) }).unwrap();
        assert!(get(port, "GET /api/state HTTP/1.1\r\n\r\n").contains("\"f1\""));
        assert!(get(port, "GET /api/card/f1 HTTP/1.1\r\n\r\n").contains("\"ready\""));
        assert!(post(port, "/api/pause", "", "").starts_with("HTTP/1.1 409"));
    }

    #[test]
    fn state_computes_running_jobs_own_said_and_card_returns_typed_feed() {
        use crate::machine::{Event, JobKind, Outcome};
        let (store, port) = board("running-said", None);
        store
            .edit_queue(|q| {
                q.tasks.push(Task { id: "c2".into(), title: "Fresh".into(), priority: "P2".into(), ..Default::default() });
                Ok(())
            })
            .unwrap();
        // c1: prior review verdict + running work job with `said` behind >8 commands and edits.
        store.record("c1", Event::Launched { job: "rev-1".into(), kind: JobKind::Review, slot: "slot-1".into() }).unwrap();
        store.record("c1", Event::Finished { job: "rev-1".into(), outcome: Outcome::MustFix { summary: "fix it".into(), items: vec!["x".into()], backlog: vec![] } }).unwrap();
        store.feed("c1", Some("rev-1"), "info", "Reviewer verdict: must_fix");
        store.record("c1", Event::Launched { job: "work-2".into(), kind: JobKind::Work, slot: "slot-1".into() }).unwrap();
        store.feed("c1", Some("work-2"), "said", "First thought");
        store.feed("c1", Some("work-2"), "said", "Fixing the bug now");
        store.feed("c1", Some("work-2"), "edited", "crates/wc-orch/src/agent.rs");
        for i in 0..10 {
            store.feed("c1", Some("work-2"), "ran", format!("cmd {i}"));
        }
        // c2: prior review verdict + running work job that has not spoken yet.
        store.record("c2", Event::Launched { job: "rev-old".into(), kind: JobKind::Review, slot: "slot-2".into() }).unwrap();
        store.record("c2", Event::Finished { job: "rev-old".into(), outcome: Outcome::MustFix { summary: "old".into(), items: vec!["y".into()], backlog: vec![] } }).unwrap();
        store.feed("c2", Some("rev-old"), "info", "Old reviewer verdict");
        store.feed("c2", Some("rev-old"), "said", "Old reviewer narration");
        store.record("c2", Event::Launched { job: "work-fresh".into(), kind: JobKind::Work, slot: "slot-2".into() }).unwrap();
        store.feed("c2", Some("work-fresh"), "ran", "git status");

        let state = get(port, "GET /api/state HTTP/1.1\r\n\r\n");
        let state: serde_json::Value = serde_json::from_str(state.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(state["cards"][0]["said"], "Fixing the bug now");
        assert!(state["cards"][1]["said"].is_null(), "previous reviewer's lines never leak onto a running work job");

        let card = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        let kinds: Vec<&str> = card["feed"].as_array().unwrap().iter().filter_map(|l| l["kind"].as_str()).collect();
        assert!(kinds.contains(&"said") && kinds.contains(&"ran") && kinds.contains(&"edited"), "{kinds:?}");
    }

    fn post_bytes(port: u16, path: &str, body: &[u8], cookie: &str) -> Vec<u8> {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        let head = format!("POST {path} HTTP/1.1\r\nCookie: {cookie}\r\nContent-Length: {}\r\n\r\n", body.len());
        s.write_all(head.as_bytes()).unwrap();
        s.write_all(body).unwrap();
        let mut out = Vec::new();
        s.read_to_end(&mut out).unwrap();
        out
    }

    fn get_bytes(port: u16, request: &str) -> Vec<u8> {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        s.write_all(request.as_bytes()).unwrap();
        let mut out = Vec::new();
        s.read_to_end(&mut out).unwrap();
        out
    }

    #[test]
    fn attachments_upload_enqueue_serve_and_detach_over_http() {
        let (store, port) = board("attachments", None);
        let png = b"\x89PNG\r\n\x1a\nfake-png-bytes";
        let jpg = b"\xFF\xD8\xFF\xE0fake-jpg-bytes";

        // Enqueue with a base64 image saves card + image atomically.
        let b64 = crate::store::b64_encode(png);
        let enq_body = serde_json::json!({
            "title": "Visual bug",
            "priority": "P0",
            "attachments": [{ "name": "screen.png", "data": format!("data:image/png;base64,{b64}") }]
        })
        .to_string();
        let enq = post(port, "/api/enqueue", &enq_body, "");
        assert!(enq.starts_with("HTTP/1.1 200") && enq.contains("visual-bug"), "{enq}");

        // State reports attachment count; card detail lists it.
        let state_raw = get(port, "GET /api/state HTTP/1.1\r\n\r\n");
        let state: serde_json::Value = serde_json::from_str(state_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        let vb = state["cards"].as_array().unwrap().iter().find(|c| c["task"]["id"] == "visual-bug").unwrap();
        assert_eq!(vb["attachments"], 1);

        let card_raw = get(port, "GET /api/card/visual-bug HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        let att_name = card["attachments"][0]["name"].as_str().unwrap().to_string();
        assert!(att_name.starts_with("01-screen-") && att_name.ends_with(".png"));

        // GET /api/attachment returns raw bytes with image/png and nosniff.
        let img_resp = get_bytes(port, &format!("GET /api/attachment/visual-bug/{att_name} HTTP/1.1\r\n\r\n"));
        let sep = img_resp.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
        let hdr = String::from_utf8_lossy(&img_resp[..sep]);
        assert!(hdr.starts_with("HTTP/1.1 200"), "{hdr}");
        assert!(hdr.contains("Content-Type: image/png"), "{hdr}");
        assert!(hdr.contains("X-Content-Type-Options: nosniff"), "{hdr}");
        assert_eq!(&img_resp[sep + 4..], png);

        // Raw binary upload to an existing card works; non-image is rejected.
        let up = String::from_utf8_lossy(&post_bytes(port, "/api/attach/c1?name=photo.jpg", jpg, "")).into_owned();
        assert!(up.starts_with("HTTP/1.1 200") && up.contains("\"mime\":\"image/jpeg\""), "{up}");
        let bad = String::from_utf8_lossy(&post_bytes(port, "/api/attach/c1?name=bad.html", b"<html>", "")).into_owned();
        assert!(bad.starts_with("HTTP/1.1 400"), "{bad}");
        let bad_enq = post(
            port,
            "/api/enqueue",
            r#"{"title":"Should Not Exist","attachments":[{"name":"x.txt","data":"aGVsbG8="}]}"#,
            "",
        );
        assert!(bad_enq.starts_with("HTTP/1.1 400"), "{bad_enq}");
        assert!(store.queue().unwrap().tasks.iter().all(|t| t.id != "should-not-exist"), "invalid attachment must not enqueue card");

        // Detach removes the image; subsequent GET returns 404; traversal returns 404.
        assert!(post(port, &format!("/api/detach/visual-bug/{att_name}"), "", "").contains("\"ok\":true"));
        assert!(get(port, &format!("GET /api/attachment/visual-bug/{att_name} HTTP/1.1\r\n\r\n")).starts_with("HTTP/1.1 404"));
        assert!(get(port, "GET /api/attachment/visual-bug/..%2Fsecret.png HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 404"));

        // Oversized Content-Length gets explicit 413 instead of silent truncation.
        let too_big = get(port, "POST /api/attach/c1 HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n");
        assert!(too_big.starts_with("HTTP/1.1 413"), "{too_big}");
    }

    #[test]
    fn passphrases_and_decoding() {
        let p = generate_passphrase();
        assert_eq!(p.split('-').count(), 4);
        assert_eq!(cookie("a=1; wc_orch_auth=x-y ; b=2", COOKIE_NAME).as_deref(), Some("x-y"));
        assert_eq!(percent_decode("msg%2Dstep%206+x%4"), "msg-step 6 x%4");
        assert_eq!(percent_decode("end%41"), "endA");
        assert_eq!(form_field("a=1&token=w%2Dx", "token").as_deref(), Some("w-x"));
    }
}
