//! The board: a small localhost HTTP + SSE server, fronted by a Cloudflare Tunnel
//! (`orch.piefayth.dev`) and a 4-word passphrase cookie. Every answer is `commands`' view, and
//! every action is one of `commands`' player actions, so the board can never disagree with the
//! engine or do something the CLI cannot.
use crate::{
    commands,
    model::CardId,
    store::Store,
};
use anyhow::{Context, Result};
use serde::Deserialize;
use std::{
    collections::hash_map::RandomState,
    hash::{BuildHasher, Hasher},
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    path::PathBuf,
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

/// The board page.
pub const BOARD_HTML: &str = "crates/wc-orch/board.html";
/// The only colors any page here uses, served without the passphrase so the sign-in page wears them too.
pub const PALETTE_CSS: &str = "crates/wc-orch/palette.css";
const COOKIE_NAME: &str = "wc_orch_auth";
/// Applied to every response on `/api/output/*` so agent-written HTML gets an opaque origin even
/// when opened directly in a top-level tab rather than inside an iframe.
const OUTPUT_CSP: &str = "sandbox allow-scripts";
/// Body cap for normal JSON/form API routes.
const MAX_BODY: usize = 1 << 20;
/// Body cap for the unauthenticated login form.
const MAX_LOGIN_BODY: usize = 4 << 10;
const MAX_HEADER_BYTES: usize = 16 << 10;
const LOGIN_HTML: &str = r#"<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>WC Orch — Sign In</title>
<link rel="stylesheet" href="/palette.css">
<style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:var(--bg);color:var(--text);font:15px/1.4 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
form{background:var(--surface);border:1px solid var(--line);border-radius:12px;padding:22px;width:min(340px,92vw);display:flex;flex-direction:column;gap:12px}
h1{margin:0;font-size:17px}
input{background:var(--bg);color:var(--text);border:1px solid var(--line);border-radius:8px;padding:10px 12px;font-size:16px}
button{background:var(--accent-fill);color:var(--text);border:1px solid var(--accent);border-radius:8px;padding:10px;font-size:15px;font-weight:600;cursor:pointer}
.err{color:var(--bad);font-size:13px;min-height:18px}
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
    /// The checkout holding `BOARD_HTML` and `PALETTE_CSS`.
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
                Ok(serde_json::to_vec(&commands::status(&store, hold)?.with_worktree_changes(&store))?)
            }
        }
    }

    fn on_card<T>(&self, raw: &str, command: impl FnOnce(&Store, &CardId) -> Result<T>) -> Result<T> {
        let id = CardId::try_from(percent_decode(raw))?;
        command(&self.store()?, &id)
    }

    fn card_json(&self, id: &CardId) -> Result<Option<Vec<u8>>> {
        if let Some(f) = &self.fixture {
            let v: serde_json::Value = serde_json::from_slice(&std::fs::read(f)?)?;
            let card = v["cards"].as_array().and_then(|cards| cards.iter().find(|c| c["task"]["id"] == id.as_str())).cloned();
            return Ok(card.map(|c| serde_json::to_vec(&c)).transpose()?);
        }
        match commands::card(&self.store()?, id) {
            Ok(c) => Ok(Some(serde_json::to_vec(&c)?)),
            Err(e) if e.is::<commands::MissingCard>() => Ok(None),
            Err(e) => Err(e),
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

const REFRESH: Duration = Duration::from_secs(1);

#[derive(Default)]
struct Snapshots(Mutex<Option<(Instant, Arc<[u8]>)>>);

impl Snapshots {
    /// The first viewer due for a refresh builds it. No viewers means no work.
    fn get(&self, board: &Board) -> Result<Arc<[u8]>> {
        let mut latest = self.0.lock().unwrap();
        if let Some((at, bytes)) = &*latest && at.elapsed() < REFRESH {
            return Ok(bytes.clone());
        }
        let bytes: Arc<[u8]> = board.status_json()?.into();
        *latest = Some((Instant::now(), bytes.clone()));
        Ok(bytes)
    }

    fn invalidate(&self) {
        *self.0.lock().unwrap() = None;
    }
}

fn accept(listener: TcpListener, board: Arc<Board>) {
    let snapshots = Arc::new(Snapshots::default());
    for stream in listener.incoming().flatten() {
        let board = Arc::clone(&board);
        let snapshots = snapshots.clone();
        thread::spawn(move || {
            let _ = handle(stream, &board, &snapshots);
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

struct RequestHead {
    method: String,
    path: String,
    query: Option<String>,
    content_length: usize,
    cookie: String,
    https: bool,
}

fn read_head(reader: &mut BufReader<TcpStream>) -> Result<Option<RequestHead>> {
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
        return Ok(None);
    }
    let mut parts = line.split_whitespace();
    let (Some(method), Some(target)) = (parts.next(), parts.next()) else {
        return Ok(None);
    };
    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p.to_string(), Some(q.to_string())),
        None => (target.to_string(), None),
    };
    let (mut content_length, mut cookie, mut https, mut header_bytes) = (0usize, String::new(), false, line.len());
    loop {
        let mut header = String::new();
        let n = reader.read_line(&mut header)?;
        if n == 0 || header.trim().is_empty() {
            break;
        }
        header_bytes += n;
        if header_bytes > MAX_HEADER_BYTES {
            return Ok(None);
        }
        if let Some((k, v)) = header.split_once(':') {
            let (k, v) = (k.trim(), v.trim());
            if k.eq_ignore_ascii_case("content-length") {
                content_length = v.parse().unwrap_or(usize::MAX);
            } else if k.eq_ignore_ascii_case("cookie") {
                cookie = v.to_string();
            } else if k.eq_ignore_ascii_case("x-forwarded-proto") {
                https = v.eq_ignore_ascii_case("https");
            }
        }
    }
    Ok(Some(RequestHead { method: method.to_string(), path, query, content_length, cookie, https }))
}

fn read_body(reader: &mut BufReader<TcpStream>, length: usize, max: usize) -> Result<Option<Vec<u8>>> {
    if length > max {
        return Ok(None);
    }
    let mut body = vec![0; length];
    reader.read_exact(&mut body)?;
    Ok(Some(body))
}

fn opt_str<'a>(v: &'a serde_json::Value, key: &str) -> Result<Option<&'a str>> {
    match v.get(key) {
        None | Some(serde_json::Value::Null) => Ok(None),
        Some(serde_json::Value::String(s)) => Ok(Some(s.as_str())),
        Some(_) => anyhow::bail!("{key} must be a string"),
    }
}

fn list<T: serde::de::DeserializeOwned>(v: &serde_json::Value, key: &str) -> Result<Vec<T>> {
    match v.get(key) {
        None => Ok(Vec::new()),
        Some(items) => Vec::deserialize(items).with_context(|| format!("invalid {key}")),
    }
}

fn handle(mut stream: TcpStream, board: &Board, snapshots: &Snapshots) -> Result<()> {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let mut reader = BufReader::new(stream.try_clone()?);
    let Some(head) = read_head(&mut reader)? else {
        return respond(&mut stream, "400 Bad Request", "text/plain", b"bad request");
    };
    let page = head.method == "GET" && (head.path == "/" || head.path == "/index.html");
    // A one-tap link (/?token=…) or the login form sets the cookie.
    let offered = match (page, head.method.as_str(), head.path.as_str()) {
        (true, _, _) => head.query.as_deref().and_then(|q| form_field(q, "token")),
        (_, "POST", "/api/login") => {
            let Some(body) = read_body(&mut reader, head.content_length, MAX_LOGIN_BODY)? else {
                return respond(&mut stream, "413 Payload Too Large", "application/json", br#"{"error":"request body too large"}"#);
            };
            form_field(&String::from_utf8_lossy(&body), "token")
        }
        _ => None,
    };
    if let Some(token) = offered {
        if board.token_matches(&token) {
            return login(&mut stream, &token, head.https);
        }
        thread::sleep(Duration::from_secs(1));
        return redirect(&mut stream, "/?bad=1");
    }
    if head.method == "GET" && head.path == "/palette.css" {
        return checkout_file(&mut stream, board, PALETTE_CSS, "text/css; charset=utf-8");
    }
    // Check authentication before reading or allocating any request body.
    if !cookie(&head.cookie, COOKIE_NAME).is_some_and(|t| board.token_matches(&t)) && board.token.is_some() {
        return match page {
            true => respond(&mut stream, "401 Unauthorized", "text/html; charset=utf-8", LOGIN_HTML.as_bytes()),
            false => respond(&mut stream, "401 Unauthorized", "application/json", br#"{"error":"unauthorized"}"#),
        };
    }
    if head.method == "POST" && board.fixture.is_some() {
        return respond(&mut stream, "409 Conflict", "application/json", br#"{"error":"fixture is read-only"}"#);
    }
    let is_upload = head.method == "POST" && (head.path == "/api/attach" || head.path.starts_with("/api/attach/"));
    let max_body = if is_upload {
        let _ = reader.get_ref().set_read_timeout(Some(Duration::from_secs(30)));
        crate::store::MAX_ATTACHMENT_BYTES
    } else {
        MAX_BODY
    };
    let Some(body) = read_body(&mut reader, head.content_length, max_body)? else {
        let msg = if is_upload {
            format!("attachment exceeds {} MiB limit", crate::store::MAX_ATTACHMENT_BYTES / (1024 * 1024))
        } else {
            "request body too large".into()
        };
        return respond(&mut stream, "413 Payload Too Large", "application/json", serde_json::json!({ "error": msg }).to_string().as_bytes());
    };
    let route = head.path.strip_prefix("/api/").and_then(|p| p.split_once('/'));
    // Raw binary image uploads do not carry JSON.
    let json: serde_json::Value = if head.method == "POST" && !is_upload {
        serde_json::from_slice(&body).unwrap_or_default()
    } else {
        serde_json::Value::Null
    };
    let roles = || Ok::<_, anyhow::Error>(serde_json::from_value::<crate::model::Roles>(json.clone())?);
    let text = |key: &str| json[key].as_str().map(str::trim).filter(|s| !s.is_empty()).map(String::from);
    let err_json = |stream: &mut TcpStream, e: anyhow::Error| {
        respond(stream, "400 Bad Request", "application/json", serde_json::json!({ "error": format!("{e:#}") }).to_string().as_bytes())
    };
    let changed = |stream: &mut TcpStream, body: &[u8]| {
        snapshots.invalidate();
        respond(stream, "200 OK", "application/json", body)
    };
    let done = |stream: &mut TcpStream, r: Result<()>| match r {
        Ok(()) => changed(stream, br#"{"ok":true}"#),
        Err(e) => err_json(stream, e),
    };
    match (head.method.as_str(), route) {
        ("GET", _) if page => checkout_file(&mut stream, board, BOARD_HTML, "text/html; charset=utf-8"),
        ("GET", _) if head.path == "/api/state" => respond(&mut stream, "200 OK", "application/json", &snapshots.get(board)?),
        ("GET", _) if head.path == "/api/events" => events(&mut stream, board, snapshots),
        ("GET", Some(("card", raw))) => {
            let id = match CardId::try_from(percent_decode(raw)) {
                Ok(id) => id,
                Err(e) => return err_json(&mut stream, e),
            };
            match board.card_json(&id) {
                Ok(Some(card)) => respond(&mut stream, "200 OK", "application/json", &card),
                Ok(None) => respond(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#),
                Err(e) => respond(&mut stream, "500 Internal Server Error", "application/json", serde_json::json!({ "error": format!("{e:#}") }).to_string().as_bytes()),
            }
        }
        ("GET", Some(("attachment", raw))) => {
            let res = card_path(raw).and_then(|(id, name)| board.store()?.read_attachment(&id, &percent_decode(name)));
            match res {
                Ok((bytes, mime)) => respond_with(&mut stream, "200 OK", mime, "private, max-age=3600", "", &bytes),
                Err(_) => respond(&mut stream, "404 Not Found", "application/json", br#"{"error":"not found"}"#),
            }
        }
        ("GET", Some(("output", raw))) => {
            let res = parse_output_path(raw)
                .ok_or_else(|| anyhow::anyhow!("invalid output path"))
                .and_then(|(card_id, job_id, rel)| board.store()?.read_output(&card_id, &job_id, &rel));
            let csp = format!("Content-Security-Policy: {OUTPUT_CSP}\r\n");
            match res {
                Ok((bytes, mime)) => respond_with(&mut stream, "200 OK", mime, "private, max-age=3600", &csp, &bytes),
                Err(_) => respond_with(&mut stream, "404 Not Found", "application/json", "no-store", &csp, br#"{"error":"not found"}"#),
            }
        }
        ("POST", _) if head.path == "/api/pause" => done(&mut stream, board.store().and_then(|s| s.locked(|w| w.set_paused(true)))),
        ("POST", _) if head.path == "/api/resume" => done(&mut stream, board.store().and_then(|s| s.locked(|w| w.set_paused(false)))),
        ("POST", _) if is_upload => {
            let name = head.query.as_deref().and_then(|q| form_field(q, "name")).unwrap_or_else(|| "image".into());
            let res = match route {
                Some((_, raw)) => board.on_card(raw, |s, id| commands::attach(s, id, &name, &body)),
                None => board.store().and_then(|s| s.locked(|w| w.stage_attachment(&name, &body))),
            };
            match res {
                Ok(att) => changed(&mut stream, serde_json::json!({ "ok": true, "attachment": att }).to_string().as_bytes()),
                Err(e) => err_json(&mut stream, e),
            }
        }
        ("POST", Some(("detach", raw))) => {
            let res = card_path(raw).and_then(|(id, name)| commands::detach(&board.store()?, &id, &percent_decode(name)));
            done(&mut stream, res)
        }
        ("POST", Some((action, raw))) => {
            let blocker = || CardId::try_from(text("blocker").context("missing blocker")?);
            let res = match action {
                "grant" => board.on_card(raw, |s, id| commands::grant(s, id, text("answer"))),
                "approve" => board.on_card(raw, |s, id| commands::approve(s, id, &text("revision").context("missing revision")?)),
                "stop" => board.on_card(raw, commands::stop),
                "archive" => board.on_card(raw, commands::archive),
                "delete" => board.on_card(raw, commands::delete),
                "block" => board.on_card(raw, |s, id| commands::add_blocker(s, id, &blocker()?)),
                "unblock" => board.on_card(raw, |s, id| commands::remove_blocker(s, id, &blocker()?)),
                "brief" => board.on_card(raw, |s, id| commands::edit_brief(s, id, opt_str(&json, "title")?, opt_str(&json, "brief")?)),
                "priority" => board.on_card(raw, |s, id| commands::set_priority(s, id, &text("priority").unwrap_or_default())),
                "assign" => board.on_card(raw, |s, id| commands::assign(s, id, &roles()?)),
                _ => return respond(&mut stream, "404 Not Found", "text/plain", b"not found"),
            };
            done(&mut stream, res)
        }
        ("POST", _) if head.path == "/api/defaults" => done(&mut stream, roles().and_then(|r| board.store().and_then(|s| commands::set_defaults(&s, &r)))),
        ("POST", _) if head.path == "/api/slots" => match json["slots"].as_u64() {
            None => respond(&mut stream, "400 Bad Request", "application/json", br#"{"error":"slots must be a number"}"#),
            Some(n) => done(&mut stream, board.store().and_then(|s| commands::set_slots(&s, n as usize))),
        },
        ("POST", _) if head.path == "/api/enqueue" => match text("title") {
            None => respond(&mut stream, "400 Bad Request", "application/json", br#"{"error":"missing title"}"#),
            Some(title) => {
                let parked = json.get("parked").and_then(|v| v.as_bool()).unwrap_or(false);
                let res = (|| {
                    let staged = list(&json, "staged")?;
                    let depends_on = list(&json, "depends_on")?;
                    let store = board.store()?;
                    let player = match json.get("player") {
                        None | Some(serde_json::Value::Null) => false,
                        Some(v) => v.as_bool().ok_or_else(|| anyhow::anyhow!("player must be a boolean"))?,
                    };
                    commands::enqueue(
                        &store,
                        &title,
                        &text("priority").unwrap_or_else(|| "P1".into()),
                        text("notes"),
                        &staged,
                        &depends_on,
                        parked,
                        player,
                    )
                })();
                match res {
                    Ok(id) => changed(&mut stream, serde_json::json!({ "ok": true, "id": id }).to_string().as_bytes()),
                    Err(e) => err_json(&mut stream, e),
                }
            }
        },
        _ => respond(&mut stream, "404 Not Found", "text/plain", b"not found"),
    }
}

/// Server-sent events: the status whenever it changes, and a keepalive every ten seconds.
fn events(stream: &mut TcpStream, board: &Board, snapshots: &Snapshots) -> Result<()> {
    stream.set_read_timeout(Some(REFRESH))?;
    let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
    stream.write_all(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\nX-Accel-Buffering: no\r\n\r\n")?;
    let (mut last, mut quiet) = (Arc::<[u8]>::default(), 0u32);
    loop {
        let now = snapshots.get(board)?;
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
        // SSE has no inbound messages. Wait for disconnect between snapshots so a quiet
        // board stops inspecting worktrees as soon as its viewer leaves.
        match stream.read(&mut [0]) {
            Err(e) if matches!(e.kind(), std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut) => {}
            _ => return Ok(()),
        }
    }
}

/// A page file read from the checkout on every request, so an edit shows on the next refresh.
fn checkout_file(stream: &mut TcpStream, board: &Board, path: &str, mime: &str) -> Result<()> {
    match std::fs::read(board.repo.join(path)) {
        Ok(body) => respond(stream, "200 OK", mime, &body),
        Err(e) => respond(stream, "500 Internal Server Error", "text/plain", format!("{path}: {e}").as_bytes()),
    }
}

fn login(stream: &mut TcpStream, token: &str, https: bool) -> Result<()> {
    let secure = if https { "; Secure" } else { "" };
    let extra = format!(
        "Location: /\r\nSet-Cookie: {COOKIE_NAME}={}; Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict{secure}\r\n",
        token.trim()
    );
    respond_with(stream, "303 See Other", "text/plain", "no-store", &extra, b"")
}

fn redirect(stream: &mut TcpStream, location: &str) -> Result<()> {
    respond_with(stream, "303 See Other", "text/plain", "no-store", &format!("Location: {location}\r\n"), b"")
}

fn card_path(raw: &str) -> Result<(CardId, &str)> {
    let (id, rest) = raw.split_once('/').context("missing path after card id")?;
    Ok((CardId::try_from(percent_decode(id))?, rest))
}

fn parse_output_path(raw: &str) -> Option<(CardId, String, String)> {
    let (card, rest) = card_path(raw).ok()?;
    let (job, file) = rest.split_once('/')?;
    let mut segs = Vec::new();
    for raw in file.split('/') {
        let seg = percent_decode(raw);
        if seg.contains('/') {
            return None;
        }
        segs.push(seg);
    }
    Some((card, percent_decode(job), segs.join("/")))
}

fn respond(stream: &mut TcpStream, status: &str, content_type: &str, body: &[u8]) -> Result<()> {
    respond_with(stream, status, content_type, "no-store", "", body)
}

fn respond_with(stream: &mut TcpStream, status: &str, content_type: &str, cache: &str, extra_headers: &str, body: &[u8]) -> Result<()> {
    stream.write_all(
        format!(
            "HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: {cache}\r\n{extra_headers}X-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n",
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
    use crate::{model::Roles, store::Store};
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
        commands::enqueue(&store, "c1", "P2", None, &[], &[], false, false).unwrap();
        let repo = root.join("repo");
        fs::create_dir_all(repo.join("crates/wc-orch")).unwrap();
        fs::write(repo.join(BOARD_HTML), "<html>board</html>").unwrap();
        fs::write(repo.join(PALETTE_CSS), ":root{--bg:black}").unwrap();
        let port = spawn(Board { root, repo, token: token.map(String::from), fixture: None }).unwrap();
        (store, port)
    }

    #[test]
    fn without_the_passphrase_only_the_login_page_and_its_palette_answer() {
        let (_, port) = board("auth", Some("amber-anvil-aspen-atlas"));
        assert!(get(port, "GET / HTTP/1.1\r\n\r\n").contains("Unlock Board"));
        assert!(get(port, "GET /palette.css HTTP/1.1\r\n\r\n").ends_with(":root{--bg:black}"), "the sign-in page's colors");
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
    fn card_ids_keep_sibling_files_intact_when_deleting_non_latin_titles() -> Result<()> {
        let (store, port) = board("card-ids", None);
        store.edit_queue(|q| {
            q.policy.repo = store.root.join("unused").display().to_string();
            Ok(())
        })?;
        let sibling = "c1".parse()?;
        let png = b"\x89PNG\r\n\x1a\nsibling";
        let image = commands::attach(&store, &sibling, "sibling.png", png)?;
        let dir = store.locked(|w| w.prepare_outputs_dir(&sibling, "j1", None))?;
        fs::write(dir.join("report.md"), "sibling")?;
        assert!(store.read_output(&sibling, "j1", "report.md").is_err());
        store.publish_fixture(&sibling, "j1")?;

        for title in ["修正", "!!!", "CON"] {
            let body = serde_json::json!({ "title": title }).to_string();
            let response = post(port, "/api/enqueue", &body, "");
            assert!(response.starts_with("HTTP/1.1 200"), "{response}");
            let result: serde_json::Value = serde_json::from_str(response.split_once("\r\n\r\n").unwrap().1)?;
            let id: CardId = serde_json::from_value(result["id"].clone())?;
            let queue = store.queue()?;
            let task = queue.tasks.last().unwrap();
            assert_eq!(task.id, id);
            assert_eq!(task.title, title);
            assert!(crate::git::git_ok(&store.root, &["check-ref-format", "--branch", &task.branch_name()]));
        }
        for bad in ["", "%2E%2E", "c1%2F.."] {
            assert!(post(port, &format!("/api/delete/{bad}"), "", "").starts_with("HTTP/1.1 400"));
        }
        let queue = store.queue()?;
        assert_eq!(queue.tasks.len(), 4);
        for task in &queue.tasks[1..] {
            let response = post(port, &format!("/api/delete/{}", task.id), "", "");
            assert!(response.starts_with("HTTP/1.1 200"), "{response}");
            assert!(store.queue()?.tasks.iter().all(|t| t.id != task.id));
        }
        assert_eq!(store.queue()?.tasks[0].id, sibling);
        assert_eq!(store.read_attachment(&sibling, &image.name)?.0, png);
        assert_eq!(fs::read(dir.join("report.md"))?, b"sibling");
        assert_eq!(store.read_output(&sibling, "j1", "report.md")?.0, b"sibling");
        fs::remove_dir_all(store.root)?;
        Ok(())
    }

    #[test]
    fn broken_journal_preserves_history_and_other_cards() -> Result<()> {
        use crate::machine::{Event, JobKind};

        let (store, port) = board("broken-journal", None);
        let id = "c1".parse()?;
        commands::enqueue(&store, "c2", "P2", None, &[], &[], false, false)?;
        store.record(&id, Event::Stopped { tokens: 42 })?;
        commands::grant(&store, &id, Some("keep history".into()))?;
        store.record(&id, Event::Launched { job: "w".into(), kind: JobKind::Work, slot: "slot-1".into() })?;
        fs::OpenOptions::new().append(true).open(store.journal_path(&id))?.write_all(b"{\"ts\":")?;

        let json = |path: &str| {
            let response = get(port, &format!("GET /api/{path} HTTP/1.1\r\n\r\n"));
            assert!(response.starts_with("HTTP/1.1 200"), "{response}");
            serde_json::from_str::<serde_json::Value>(response.split_once("\r\n\r\n").unwrap().1).unwrap()
        };
        let state = json("state");
        let broken = &state["cards"][0];
        assert_eq!(broken["column"], "you");
        assert_eq!(broken["state"]["stage"], "broken");
        assert!(broken["state"]["reason"].as_str().unwrap().contains("journal of c1, line 5: truncated"));
        assert_eq!(broken["spent"]["tokens"], 42);
        let detail = json("card/c1");
        assert_eq!(detail["state"], broken["state"]);
        assert_eq!(detail["journal"][2]["answer"], "keep history");
        assert_eq!(detail["runs"][0]["job"], "w");
        assert_eq!(detail["can_edit_brief"], false);
        assert_eq!(json("card/c2")["state"]["stage"], "work");
        assert!(post(port, "/api/stop/c1", "", "").contains("truncated"));

        fs::write(store.root.join("queue.toml"), "[")?;
        let failed = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        assert!(failed.starts_with("HTTP/1.1 500") && failed.contains("queue.toml"), "{failed}");
        Ok(())
    }

    #[test]
    fn state_card_and_actions_are_the_engine_s() {
        let (store, port) = board("actions", None);
        let state = get(port, "GET /api/state HTTP/1.1\r\n\r\n");
        let body: serde_json::Value = serde_json::from_str(state.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(body["priorities"], serde_json::json!(["P0-PRE", "P0", "P1", "P2", "P3", "P4"]));
        assert_eq!(body["cards"][0]["task"]["id"], "c1");
        assert_eq!(body["cards"][0]["state"]["stage"], "work");
        assert!(get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n").contains("\"journal\""));
        assert!(get(port, "GET /api/card/nope HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 404"));

        assert!(post(port, "/api/stop/c1", "", "").contains("\"ok\":true"));
        assert_eq!(crate::runner::View::read(&store).unwrap().states[0].stage, crate::machine::Stage::Parked);
        assert!(post(port, "/api/grant/c1", r#"{"answer":"go on"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/grant/c1", "", "").starts_with("HTTP/1.1 400"), "not waiting on you any more");
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P3"}"#, "").contains("\"ok\":true"));
        assert_eq!(store.queue().unwrap().tasks[0].priority, "P3");
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P4"}"#, "").contains("\"ok\":true"));
        assert_eq!(store.queue().unwrap().tasks[0].priority, "P4");
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P0"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P5"}"#, "").starts_with("HTTP/1.1 400"));
        assert!(post(port, "/api/priority/c1", r#"{"priority":"P9"}"#, "").starts_with("HTTP/1.1 400"));
        assert_eq!(store.queue().unwrap().tasks[0].priority, "P0");
        let assign = r#"{"worker":"agy","model":"gemini-4-neon","effort":"low","reviewer":"claude","review_model":"opus","review_effort":"high"}"#;
        assert!(post(port, "/api/assign/c1", assign, "").contains("\"ok\":true"));
        assert!(post(port, "/api/assign/c1", r#"{"model":""}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/assign/c1", r#"{"effort":"medium"}"#, "").starts_with("HTTP/1.1 400"), "agy takes no medium effort");
        assert!(post(port, "/api/assign/c1", r#"{"worker":"claude","effort":"medium"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/assign/c1", r#"{"worker":"agy","effort":"low"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/assign/c1", r#"{"worker":"gpt"}"#, "").starts_with("HTTP/1.1 400"));
        assert!(post(port, "/api/assign/c1", r#"{"reviewer":"opus"}"#, "").starts_with("HTTP/1.1 400"), "a reviewer is an agent");
        let agy_reviewed_by_opus = Roles {
            worker: Some("agy".into()),
            effort: Some("low".into()),
            reviewer: Some("claude".into()),
            review_model: Some("opus".into()),
            review_effort: Some("high".into()),
            ..Roles::default()
        };
        assert_eq!(store.queue().unwrap().tasks[0].roles, agy_reviewed_by_opus);
        let defaults = r#"{"worker":"agy","effort":"low","reviewer":"claude","review_model":"opus","review_effort":"high"}"#;
        assert!(post(port, "/api/defaults", defaults, "").contains("\"ok\":true"));
        assert!(post(port, "/api/enqueue", r#"{"title":"Agy does this"}"#, "").contains("\"ok\":true"));
        assert_eq!(store.queue().unwrap().tasks.last().unwrap().roles, agy_reviewed_by_opus, "a new card takes the defaults");
        assert!(post(port, "/api/slots", r#"{"slots":3}"#, "").contains("\"ok\":true"));
        assert_eq!(store.queue().unwrap().policy.max_wip, 3);
        assert!(post(port, "/api/enqueue", r#"{"title":"Fix the thing","priority":"P2"}"#, "").contains("fix-the-thing"));
        assert!(post(port, "/api/enqueue", r#"{"title":"Nice to have","priority":"P3"}"#, "").contains("nice-to-have"));
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id.as_str() == "nice-to-have").unwrap().priority, "P3");
        assert!(post(port, "/api/enqueue", r#"{"title":"Someday idea","priority":"P4","parked":true}"#, "").contains("someday-idea"));
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id.as_str() == "someday-idea").unwrap().priority, "P4");
        let st = commands::status(&store, None).unwrap();
        assert_eq!(st.cards.iter().find(|c| c.task.id.as_str() == "someday-idea").unwrap().state.stage, crate::machine::Stage::Parked);
        assert!(post(port, "/api/enqueue", r#"{"title":"After fix","depends_on":["fix-the-thing"]}"#, "").contains("after-fix"));
        assert_eq!(store.queue().unwrap().tasks.iter().find(|t| t.id.as_str() == "after-fix").unwrap().depends_on, vec!["fix-the-thing".parse().unwrap()]);
        assert!(post(port, "/api/block/fix-the-thing", r#"{"blocker":"c1"}"#, "").contains("\"ok\":true"));
        assert!(post(port, "/api/block/c1", r#"{"blocker":"after-fix"}"#, "").starts_with("HTTP/1.1 400"), "cycle rejected");
        assert!(post(port, "/api/block/c1", r#"{}"#, "").starts_with("HTTP/1.1 400"), "missing blocker rejected");
        let c1_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let c1: serde_json::Value = serde_json::from_str(c1_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(c1["can_block"], true);
        assert!(c1["valid_blockers"].as_array().unwrap().iter().all(|v| v != "after-fix" && v != "fix-the-thing" && v != "c1"), "cycles and self excluded: {c1}");
        assert!(c1["valid_dependents"].as_array().unwrap().iter().any(|v| v == "after-fix"), "c1 can block after-fix: {c1}");
        assert!(post(port, "/api/unblock/fix-the-thing", r#"{"blocker":"c1"}"#, "").contains("\"ok\":true"));
        assert!(store.queue().unwrap().tasks.iter().find(|t| t.id.as_str() == "fix-the-thing").unwrap().depends_on.is_empty());
        assert!(post(port, "/api/pause", "", "").contains("\"ok\":true"));
        assert!(store.paused());
    }

    #[test]
    fn board_viewers_share_one_snapshot_until_refresh() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("state.json");
        std::fs::write(&path, b"[]")?;
        let board = Board { root: dir.path().into(), repo: dir.path().into(), token: None, fixture: Some(path.clone()) };
        let snapshots = Snapshots::default();
        let first = snapshots.get(&board)?;
        std::fs::write(&path, b"[1]")?;
        assert!(Arc::ptr_eq(&first, &snapshots.get(&board)?));
        snapshots.invalidate();
        assert_eq!(&*snapshots.get(&board)?, b"[1]");
        Ok(())
    }

    /// The board's fixture offers the catalog's agents exactly as the live status does.
    #[test]
    fn the_board_fixture_offers_the_catalogs_agents() {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/running-work.json");
        let fixture: serde_json::Value = serde_json::from_str(&fs::read_to_string(path).unwrap()).unwrap();
        assert_eq!(fixture["agents"], serde_json::to_value(crate::commands::agents()).unwrap());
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
        use crate::{
            machine::{Event, JobKind, Judged, Outcome, Verdict},
            model::Gate,
        };
        let (store, port) = board("running-said", None);
        commands::enqueue(&store, "c2", "P2", None, &[], &[], false, false).unwrap();
        let must_fix = |rev: &str, sum: &str, item: &str| Outcome::Vote {
            gate: Gate::Review,
            revision: rev.into(),
            verdict: Verdict::Fail {
                judged: Some(Judged { base: "b".into(), head: "h".into() }),
                summary: sum.into(),
                items: vec![item.into()],
                report: String::new(),
                log: String::new(),
                backlog: vec![],
            },
            session: None,
            attachments: vec![],
            spec_hash: None,
        };
        let c1 = "c1".parse().unwrap();
        let c2 = "c2".parse().unwrap();
        store.locked(|w| {
            // c1: prior review verdict + running work job with `said` behind >8 commands and edits.
            w.record(&c1, Event::Launched { job: "rev-1".into(), kind: JobKind::Review, slot: "slot-1".into() })?;
            w.record(&c1, Event::Finished { job: "rev-1".into(), outcome: must_fix("w0", "fix it", "x"), tokens: 0 })?;
            w.feed(&c1, Some("rev-1"), "info", "Reviewer verdict: must_fix");
            w.record(&c1, Event::Launched { job: "work-2".into(), kind: JobKind::Work, slot: "slot-1".into() })?;
            w.feed(&c1, Some("work-2"), "said", "First thought");
            w.feed(&c1, Some("work-2"), "said", "Fixing the bug now");
            w.feed(&c1, Some("work-2"), "edited", "crates/wc-orch/src/agent.rs");
            for i in 0..10 {
                w.feed(&c1, Some("work-2"), "ran", format!("cmd {i}"));
            }
            // c2: prior review verdict + running work job that has not spoken yet.
            w.record(&c2, Event::Launched { job: "rev-old".into(), kind: JobKind::Review, slot: "slot-2".into() })?;
            w.record(&c2, Event::Finished { job: "rev-old".into(), outcome: must_fix("w0", "old", "y"), tokens: 0 })?;
            w.feed(&c2, Some("rev-old"), "info", "Old reviewer verdict");
            w.feed(&c2, Some("rev-old"), "said", "Old reviewer narration");
            w.record(&c2, Event::Launched { job: "work-fresh".into(), kind: JobKind::Work, slot: "slot-2".into() })?;
            w.feed(&c2, Some("work-fresh"), "ran", "git status");
            Ok(())
        }).unwrap();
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

        // Single upload path: stage raw bytes via POST /api/attach, then commit via POST /api/enqueue.
        let stage_raw = String::from_utf8_lossy(&post_bytes(port, "/api/attach?name=screen.png", png, "")).into_owned();
        assert!(stage_raw.starts_with("HTTP/1.1 200"), "{stage_raw}");
        let stage_json: serde_json::Value = serde_json::from_str(stage_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        let staged = stage_json["attachment"]["name"].as_str().unwrap().to_string();
        assert!(staged.starts_with("staged-"));

        let enq_body = serde_json::json!({
            "title": "Visual bug",
            "priority": "P0",
            "staged": [staged],
        })
        .to_string();
        let enq = post(port, "/api/enqueue", &enq_body, "");
        assert!(enq.starts_with("HTTP/1.1 200") && enq.contains("visual-bug"), "{enq}");

        // State reports attachment count and server MIME list; card detail lists it + can_attach.
        let state_raw = get(port, "GET /api/state HTTP/1.1\r\n\r\n");
        let state: serde_json::Value = serde_json::from_str(state_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(state["attachment_mimes"], serde_json::json!(["image/png", "image/jpeg", "image/webp", "image/gif"]));
        let vb = state["cards"].as_array().unwrap().iter().find(|c| c["task"]["id"] == "visual-bug").unwrap();
        assert_eq!(vb["attachments"], 1);

        let card_raw = get(port, "GET /api/card/visual-bug HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card["can_attach"], true);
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

        // Raw binary upload to an existing card works; non-image and missing staged are rejected.
        let up = String::from_utf8_lossy(&post_bytes(port, "/api/attach/c1?name=photo.jpg", jpg, "")).into_owned();
        assert!(up.starts_with("HTTP/1.1 200") && up.contains("\"mime\":\"image/jpeg\""), "{up}");
        let bad = String::from_utf8_lossy(&post_bytes(port, "/api/attach/c1?name=bad.bmp", b"BM\x00\x00", "")).into_owned();
        assert!(bad.starts_with("HTTP/1.1 400"), "{bad}");
        let bad_enq = post(port, "/api/enqueue", r#"{"title":"Should Not Exist","staged":["staged-0-0-missing.png"]}"#, "");
        assert!(bad_enq.starts_with("HTTP/1.1 400"), "{bad_enq}");
        assert!(store.queue().unwrap().tasks.iter().all(|t| t.id.as_str() != "should-not-exist"), "missing staged file must not enqueue card");

        // Detach removes the image; subsequent GET returns 404; traversal returns 404.
        assert!(post(port, &format!("/api/detach/visual-bug/{att_name}"), "", "").contains("\"ok\":true"));
        assert!(get(port, &format!("GET /api/attachment/visual-bug/{att_name} HTTP/1.1\r\n\r\n")).starts_with("HTTP/1.1 404"));
        assert!(get(port, "GET /api/attachment/%2E%2E/secret.png HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 404"));
        assert!(get(port, "GET /api/attachment/visual-bug/..%2Fsecret.png HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 404"));

        // A running card refuses attach/detach and reports can_attach=false.
        store.record(&"c1".parse().unwrap(), crate::machine::Event::Launched { job: "j1".into(), kind: crate::machine::JobKind::Work, slot: "slot-1".into() }).unwrap();
        let running_attach = String::from_utf8_lossy(&post_bytes(port, "/api/attach/c1?name=late.png", png, "")).into_owned();
        assert!(running_attach.starts_with("HTTP/1.1 400") && running_attach.contains("stop it first"), "{running_attach}");
        let c1_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let c1: serde_json::Value = serde_json::from_str(c1_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(c1["can_attach"], false);

        // Route-specific 413 caps: >10 MiB on upload, >1 MiB on non-upload JSON.
        let too_big_up = get(port, "POST /api/attach/c1 HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n");
        assert!(too_big_up.starts_with("HTTP/1.1 413"), "{too_big_up}");
        let too_big_json = get(port, "POST /api/enqueue HTTP/1.1\r\nContent-Length: 2000000\r\n\r\n");
        assert!(too_big_json.starts_with("HTTP/1.1 413"), "{too_big_json}");

        // Auth runs BEFORE body read/allocation: huge unauthenticated Content-Length gets 401 immediately.
        let (_, auth_port) = board("auth-body", Some("amber-anvil-aspen-atlas"));
        let unauth = get(auth_port, "POST /api/attach HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n");
        assert!(unauth.starts_with("HTTP/1.1 401"), "{unauth}");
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

    #[test]
    fn outputs_route_sets_csp_on_every_response_and_guards_paths() {
        let (store, port) = board("outputs", None);
        let dir = store.locked(|w| w.prepare_outputs_dir(&"c1".parse().unwrap(), "j1", None)).unwrap();
        fs::write(dir.join("report.md"), "# Findings\nAll good.\n").unwrap();
        fs::write(dir.join("ui.html"), "<html><script>fetch('/api/pause')</script></html>").unwrap();
        let png = b"\x89PNG\r\n\x1a\nimg";
        fs::create_dir_all(dir.join("sub")).unwrap();
        fs::write(dir.join("sub").join("chart.png"), png).unwrap();
        fs::write(dir.join(".secret"), "hidden").unwrap();
        store.publish_fixture(&"c1".parse().unwrap(), "j1").unwrap();
        fs::write(dir.join("report.md"), "replacement").unwrap();

        let split = |raw: Vec<u8>| -> (String, Vec<u8>) {
            let sep = raw.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
            (String::from_utf8_lossy(&raw[..sep]).into_owned(), raw[sep + 4..].to_vec())
        };

        for (path, want_mime, want_body) in [
            ("/api/output/c1/j1/report.md", "text/markdown; charset=utf-8", b"# Findings\nAll good.\n".as_slice()),
            ("/api/output/c1/j1/ui.html", "text/html; charset=utf-8", b"<html><script>fetch('/api/pause')</script></html>".as_slice()),
            ("/api/output/c1/j1/sub/chart.png", "image/png", png.as_slice()),
        ] {
            let (hdr, body) = split(get_bytes(port, &format!("GET {path} HTTP/1.1\r\n\r\n")));
            assert!(hdr.starts_with("HTTP/1.1 200"), "{path}: {hdr}");
            assert!(hdr.contains(&format!("Content-Type: {want_mime}")), "{path}: {hdr}");
            assert!(hdr.contains("Content-Security-Policy: sandbox allow-scripts"), "{path}: {hdr}");
            assert!(hdr.contains("X-Content-Type-Options: nosniff"), "{path}: {hdr}");
            assert_eq!(body, want_body, "{path}");
        }

        // Every error / traversal response on /api/output/* also carries the sandbox CSP header.
        for bad in [
            "/api/output/c1/j1/missing.md",
            "/api/output/c1/j1/.secret",
            "/api/output/c1/j1/..%2Freport.md",
            "/api/output/c1/j1/%2e%2e/report.md",
            "/api/output/c1/j1/sub/..%5Creport.md",
            "/api/output/../j1/report.md",
            "/api/output/c1/../report.md",
            "/api/output/c1/j1",
        ] {
            let (hdr, _) = split(get_bytes(port, &format!("GET {bad} HTTP/1.1\r\n\r\n")));
            assert!(hdr.starts_with("HTTP/1.1 404"), "{bad}: {hdr}");
            assert!(hdr.contains("Content-Security-Policy: sandbox allow-scripts"), "{bad}: {hdr}");
        }

        // Unauthenticated requests to /api/output/* are rejected before touching disk.
        let (_, auth_port) = board("outputs-auth", Some("amber-anvil-aspen-atlas"));
        assert!(get(auth_port, "GET /api/output/c1/j1/report.md HTTP/1.1\r\n\r\n").starts_with("HTTP/1.1 401"));

        // Enqueue with player validation, approve, and revise via /api/grant (no deliverables choice).
        assert!(post(port, "/api/enqueue", r#"{"title":"Bad player","player":"yes"}"#, "").starts_with("HTTP/1.1 400"));

        let enq = post(port, "/api/enqueue", r#"{"title":"Research UI","player":true}"#, "");
        assert!(enq.starts_with("HTTP/1.1 200") && enq.contains("research-ui"), "{enq}");
        let task = store.queue().unwrap().tasks.last().unwrap().clone();
        assert!(task.player);

        use crate::{
            machine::{Event, JobKind, Outcome, Stage},
            model::Gate,
        };
        store.record(&task.id, Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() }).unwrap();
        store
            .record(
                &task.id,
                Event::Finished {
                    job: "j1".into(),
                    outcome: Outcome::Revision(crate::machine::Revision {
                        branch: task.branch_name(), base: "b".into(), requirements: (&task).into(),
                        session: None,
                        head: "h".into(),
                        ahead: 0,
                        diff: Default::default(),
                        summary: "done".into(),
                        attachments: vec![],
                        outputs: [("report.md".into(), "digest".into())].into(),
                        plan: None,
                        spec_hash: None,
                    }),
                    tokens: 0,
                },
            )
            .unwrap();
        assert_eq!(
            commands::status(&store, None).unwrap().cards.last().unwrap().state.stage,
            Stage::Gate { gate: Gate::Player }
        );
        let state_raw = get(port, "GET /api/state HTTP/1.1\r\n\r\n");
        let state_json: serde_json::Value = serde_json::from_str(state_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        let ru = state_json["cards"].as_array().unwrap().last().unwrap();
        assert_eq!(ru["produced"], serde_json::json!({ "change": false, "outputs": true, "action": false }));
        assert_eq!(ru["gates"], serde_json::json!(["player"]));
        let card_raw = get(port, "GET /api/card/research-ui HTTP/1.1\r\n\r\n");
        let card_json: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card_json["produced"], serde_json::json!({ "change": false, "outputs": true, "action": false }));
        assert_eq!(card_json["gates"], serde_json::json!(["player"]));
        // Stale approval is rejected with 400; matching approval advances to Done.
        assert!(post(port, "/api/approve/research-ui", r#"{"revision":"j0"}"#, "").starts_with("HTTP/1.1 400"));
        assert!(post(port, "/api/approve/research-ui", r#"{"revision":"j1"}"#, "").contains("\"ok\":true"));
        assert_eq!(
            commands::status(&store, None).unwrap().cards.last().unwrap().state.stage,
            Stage::Done { landed: None, applied: None }
        );
        // Done requires feedback to reopen (400 mentioning feedback when blank).
        let no_fb = post(port, "/api/grant/research-ui", "{}", "");
        assert!(no_fb.starts_with("HTTP/1.1 400") && no_fb.contains("feedback"), "{no_fb}");
        assert!(post(port, "/api/grant/research-ui", r#"{"answer":"add mockup"}"#, "").contains("\"ok\":true"));
        assert_eq!(commands::status(&store, None).unwrap().cards.last().unwrap().state.stage, Stage::Work);
    }

    #[test]
    fn done_card_reopens_over_http_only_with_feedback_and_accepts_attachments() {
        use crate::{
            machine::{Event, JobKind, Judged, Outcome, Stage, Verdict},
            model::Gate,
        };
        let (store, port) = board("reopen-done", None);
        let id = "c1".parse().unwrap();
        for e in [
            Event::Launched { job: "j1".into(), kind: JobKind::Work, slot: "slot-1".into() },
            Event::Finished {
                job: "j1".into(),
                outcome: Outcome::Revision(crate::machine::Revision { branch: "orch/test".into(), base: "b".into(), requirements: Default::default(), session: None, head: "h".into(), ahead: 1, diff: Default::default(), summary: "v1".into(), attachments: vec![], outputs: Default::default(), plan: None, spec_hash: None }),
                tokens: 0,
            },
            Event::Launched { job: "j2".into(), kind: JobKind::Check, slot: "slot-1".into() },
            Event::Finished {
                job: "j2".into(),
                outcome: Outcome::Vote {
                    gate: Gate::Checks,
                    revision: "j1".into(),
                    verdict: Verdict::Pass { judged: Judged { base: "b".into(), head: "h".into() }, summary: String::new(), backlog: vec![] },
                    session: None,
                    attachments: vec![],
                    spec_hash: None,
                },
                tokens: 0,
            },
            Event::Launched { job: "j3".into(), kind: JobKind::Merge, slot: "merge".into() },
            Event::Finished { job: "j3".into(), outcome: Outcome::Merged { commit: "abc1234".into(), contribution: "abc1234".into(), after_merge: false, install_addons: false }, tokens: 0 },
        ] {
            store.record(&id, e).unwrap();
        }

        let card_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card["can_attach"], true);
        let up = String::from_utf8_lossy(&post_bytes(port, "/api/attach/c1?name=repro.png", b"\x89PNG\r\n\x1a\nrepro", "")).into_owned();
        assert!(up.starts_with("HTTP/1.1 200"), "{up}");

        let no_fb = post(port, "/api/grant/c1", "{}", "");
        assert!(no_fb.starts_with("HTTP/1.1 400") && no_fb.contains("feedback"), "{no_fb}");
        let blank_fb = post(port, "/api/grant/c1", r#"{"answer":"   "}"#, "");
        assert!(blank_fb.starts_with("HTTP/1.1 400"), "{blank_fb}");

        let ok = post(port, "/api/grant/c1", r#"{"answer":"fix the edge case"}"#, "");
        assert!(ok.starts_with("HTTP/1.1 200") && ok.contains("\"ok\":true"), "{ok}");
        let st = &commands::status(&store, None).unwrap().cards[0];
        assert_eq!(st.state.stage, Stage::Work);
        assert_eq!(st.column, commands::Column::Queued);
        assert_eq!(st.state.answers, vec!["fix the edge case".to_string()]);
    }

    #[test]
    fn brief_editing_over_http_updates_title_brief_and_rejects_invalid_requests() {
        let (store, port) = board("brief-edit", None);

        let card_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card["brief"], "");
        assert_eq!(card["can_edit_brief"], true);
        assert!(card.get("spec").is_none(), "replaced by brief");

        // Update both title and brief.
        let ok = post(port, "/api/brief/c1", r#"{"title":"Renamed","brief":"Step 1\nStep 2"}"#, "");
        assert!(ok.starts_with("HTTP/1.1 200") && ok.contains("\"ok\":true"), "{ok}");
        let card_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card["task"]["title"], "Renamed");
        assert_eq!(card["brief"], "Step 1\nStep 2");

        // Empty string clears brief while keeping title untouched.
        let clear = post(port, "/api/brief/c1", r#"{"brief":""}"#, "");
        assert!(clear.starts_with("HTTP/1.1 200") && clear.contains("\"ok\":true"), "{clear}");
        let card_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card["task"]["title"], "Renamed");
        assert_eq!(card["brief"], "");

        // Validation rejects empty body, blank title, and non-string fields.
        assert!(post(port, "/api/brief/c1", "{}", "").starts_with("HTTP/1.1 400"));
        assert!(post(port, "/api/brief/c1", r#"{"title":"   "}"#, "").starts_with("HTTP/1.1 400"));
        assert!(post(port, "/api/brief/c1", r#"{"brief":123}"#, "").starts_with("HTTP/1.1 400"));

        // Running card reports can_edit_brief=false and rejects edits.
        store
            .record(&"c1".parse().unwrap(), crate::machine::Event::Launched { job: "j1".into(), kind: crate::machine::JobKind::Work, slot: "slot-1".into() })
            .unwrap();
        let card_raw = get(port, "GET /api/card/c1 HTTP/1.1\r\n\r\n");
        let card: serde_json::Value = serde_json::from_str(card_raw.split("\r\n\r\n").nth(1).unwrap()).unwrap();
        assert_eq!(card["can_edit_brief"], false);
        let running = post(port, "/api/brief/c1", r#"{"title":"Late"}"#, "");
        assert!(running.starts_with("HTTP/1.1 400") && running.contains("stop it first"), "{running}");
    }
}
