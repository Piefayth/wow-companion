//! Zero-dependency Rust CDP screenshot driver for `wc-dev orch shot`.
//! Drives headless Edge via DevTools Protocol (`Emulation.setDeviceMetricsOverride` +
//! `Page.captureScreenshot`) so phone-width shots (e.g. 390x844), open SSE streams,
//! `#tab=...&open=...` hashes, and synchronous PNG writes all work reliably without scripts.
use crate::orch::{
    serve,
    state::{Store, kill_process_tree},
};
use anyhow::{Context, Result, anyhow, bail};
use sha1::{Digest, Sha1};
use std::{
    fs,
    io::{BufRead, BufReader, Read, Write},
    net::TcpStream,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};

pub struct ShotOptions {
    pub out: PathBuf,
    pub width: u32,
    pub height: u32,
    pub hash: Option<String>,
    pub fixture: Option<PathBuf>,
    pub url: Option<String>,
    pub full_page: bool,
    pub wait_ms: u64,
    pub timeout_secs: u64,
}

fn find_browser() -> Result<PathBuf> {
    let candidates = [
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    ];
    for p in candidates {
        let pb = PathBuf::from(p);
        if pb.exists() {
            return Ok(pb);
        }
    }
    for name in ["msedge", "chrome", "chromium"] {
        if let Ok(p) = which::which(name) {
            return Ok(p);
        }
    }
    bail!("could not find Microsoft Edge or Chrome for `wc-dev orch shot`");
}

struct ChildGuard {
    child: Child,
    profile_dir: PathBuf,
}

impl Drop for ChildGuard {
    fn drop(&mut self) {
        // Kill the entire browser process tree (parent + renderer/GPU/network/utility children)
        // so headless Edge never leaks orphan processes after normal exit, error, or timeout.
        let _ = kill_process_tree(self.child.id());
        let _ = self.child.kill();
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.profile_dir);
    }
}

fn remaining(deadline: Instant, step: &str) -> Result<Duration> {
    let now = Instant::now();
    if now >= deadline {
        bail!("wc-dev orch shot timed out during {step}");
    }
    Ok(deadline - now)
}

pub fn run(store: &Store, repo_root: &Path, opts: ShotOptions) -> Result<()> {
    let deadline = Instant::now() + Duration::from_secs(opts.timeout_secs.max(3));
    let target_url = if let Some(u) = opts.url {
        append_hash(u, opts.hash.as_deref())
    } else {
        let port = serve::spawn_ephemeral(store, repo_root.to_path_buf(), opts.fixture)?;
        append_hash(format!("http://127.0.0.1:{port}/"), opts.hash.as_deref())
    };

    let browser = find_browser()?;
    let profile_dir = std::env::temp_dir().join(format!(
        "wc-orch-shot-{}-{}",
        std::process::id(),
        crate::orch::state::now_unix()
    ));
    let _ = fs::remove_dir_all(&profile_dir);
    fs::create_dir_all(&profile_dir)?;

    let mut child = Command::new(&browser)
        .args([
            "--headless=new",
            "--disable-gpu",
            "--disable-crash-reporter",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-extensions",
            "--disable-background-networking",
            "--mute-audio",
            "--remote-debugging-port=0",
            &format!("--user-data-dir={}", profile_dir.display()),
            "about:blank",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("launching {}", browser.display()))?;

    let stderr = child.stderr.take().ok_or_else(|| anyhow!("missing browser stderr"))?;
    let (tx, rx) = mpsc::channel::<u16>();
    thread::spawn(move || {
        for line in BufReader::new(stderr).lines().map_while(Result::ok) {
            if let Some(rest) = line.split("ws://127.0.0.1:").nth(1)
                && let Some(port_str) = rest.split('/').next()
                && let Ok(port) = port_str.parse::<u16>()
            {
                let _ = tx.send(port);
                break;
            }
        }
    });

    let _guard = ChildGuard { child, profile_dir };
    let debug_port = rx
        .recv_timeout(remaining(deadline, "browser startup")?)
        .context("timed out waiting for headless browser DevTools port")?;

    let ws_path = open_cdp_target(debug_port, deadline)?;
    let mut ws = CdpWs::connect(debug_port, &ws_path, deadline)?;

    let mobile = opts.width <= 520;
    ws.call(
        "Emulation.setDeviceMetricsOverride",
        serde_json::json!({
            "width": opts.width,
            "height": opts.height,
            "deviceScaleFactor": if mobile { 2 } else { 1 },
            "mobile": mobile,
        }),
        deadline,
    )?;
    ws.call("Page.navigate", serde_json::json!({ "url": target_url }), deadline)?;

    // Wait for DOM load + initial /api/state fetch + hash sheet paint without waiting on open SSE.
    let wait = Duration::from_millis(opts.wait_ms.max(150)).min(remaining(deadline, "paint wait")?);
    thread::sleep(wait);

    let resp = ws.call(
        "Page.captureScreenshot",
        serde_json::json!({
            "format": "png",
            "captureBeyondViewport": opts.full_page,
        }),
        deadline,
    )?;
    let b64 = resp
        .pointer("/result/data")
        .and_then(|v| v.as_str())
        .ok_or_else(|| anyhow!("CDP Page.captureScreenshot returned no image data: {resp}"))?;
    let png = b64_decode(b64).context("decoding screenshot base64")?;

    if let Some(parent) = opts.out.parent()
        && !parent.as_os_str().is_empty()
    {
        fs::create_dir_all(parent)?;
    }
    fs::write(&opts.out, &png).with_context(|| format!("writing {}", opts.out.display()))?;
    println!(
        "Wrote {} ({} bytes, {}x{}, url={target_url})",
        opts.out.display(),
        png.len(),
        opts.width,
        opts.height
    );
    Ok(())
}

fn append_hash(base: String, hash: Option<&str>) -> String {
    let Some(h) = hash.map(str::trim).filter(|s| !s.is_empty()) else {
        return base;
    };
    let clean = h.strip_prefix('#').unwrap_or(h);
    let prefix = base.split('#').next().unwrap_or(&base);
    format!("{prefix}#{clean}")
}

fn http_json(port: u16, method: &str, path: &str, deadline: Instant) -> Result<serde_json::Value> {
    let timeout = remaining(deadline, path)?;
    let mut s = TcpStream::connect(("127.0.0.1", port))?;
    s.set_read_timeout(Some(timeout))?;
    s.set_write_timeout(Some(timeout))?;
    write!(
        s,
        "{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
    )?;
    s.flush()?;
    // Chromium's DevTools HTTP server keeps HTTP/1.1 connections alive despite Connection: close,
    // so read headers then exact Content-Length bytes instead of waiting for EOF.
    let mut hdr = Vec::new();
    let mut b = [0u8; 1];
    while !hdr.ends_with(b"\r\n\r\n") {
        s.read_exact(&mut b)?;
        hdr.push(b[0]);
        if hdr.len() > 16_384 {
            bail!("DevTools HTTP header too large for {path}");
        }
    }
    let hdr_str = String::from_utf8_lossy(&hdr);
    let content_len: Option<usize> = hdr_str.lines().find_map(|line| {
        let (k, v) = line.split_once(':')?;
        k.eq_ignore_ascii_case("content-length")
            .then(|| v.trim().parse::<usize>().ok())
            .flatten()
    });
    let body = if let Some(n) = content_len {
        let mut buf = vec![0u8; n];
        s.read_exact(&mut buf)?;
        buf
    } else {
        let mut buf = Vec::new();
        let _ = s.read_to_end(&mut buf);
        buf
    };
    serde_json::from_slice(&body).with_context(|| format!("parsing DevTools JSON from {path}"))
}

fn open_cdp_target(port: u16, deadline: Instant) -> Result<String> {
    let val = http_json(port, "GET", "/json/list", deadline)?;
    if let Some(arr) = val.as_array()
        && let Some(ws) = arr
            .iter()
            .find(|t| t.get("type").and_then(|v| v.as_str()) == Some("page"))
            .and_then(|t| t.get("webSocketDebuggerUrl"))
            .and_then(|v| v.as_str())
        && let Some(path) = ws.split(&format!("127.0.0.1:{port}")).nth(1)
    {
        return Ok(path.to_string());
    }
    let created = http_json(port, "PUT", "/json/new?about:blank", deadline)?;
    let ws = created
        .get("webSocketDebuggerUrl")
        .and_then(|v| v.as_str())
        .ok_or_else(|| anyhow!("no webSocketDebuggerUrl in {created}"))?;
    ws.split(&format!("127.0.0.1:{port}"))
        .nth(1)
        .map(String::from)
        .ok_or_else(|| anyhow!("unexpected ws url: {ws}"))
}

struct CdpWs {
    stream: TcpStream,
    next_id: u64,
}

impl CdpWs {
    fn connect(port: u16, path: &str, deadline: Instant) -> Result<Self> {
        let timeout = remaining(deadline, "CDP websocket connect")?;
        let mut stream = TcpStream::connect(("127.0.0.1", port))?;
        stream.set_read_timeout(Some(timeout))?;
        stream.set_write_timeout(Some(timeout))?;
        let key = "dGhlIHNhbXBsZSBub25jZQ==";
        write!(
            stream,
            "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        )?;
        stream.flush()?;

        let mut hdr = Vec::new();
        let mut b = [0u8; 1];
        while !hdr.ends_with(b"\r\n\r\n") {
            stream.read_exact(&mut b)?;
            hdr.push(b[0]);
            if hdr.len() > 16_384 {
                bail!("WebSocket handshake header too large");
            }
        }
        let hdr_str = String::from_utf8_lossy(&hdr);
        if !hdr_str.starts_with("HTTP/1.1 101") {
            bail!("WebSocket upgrade failed: {hdr_str}");
        }
        let mut sha = Sha1::new();
        sha.update(format!("{key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11").as_bytes());
        let expected = b64_encode(&sha.finalize());
        if !hdr_str.contains(&expected) {
            bail!("WebSocket accept key mismatch");
        }
        Ok(Self { stream, next_id: 1 })
    }

    fn send_text(&mut self, text: &str) -> Result<()> {
        let payload = text.as_bytes();
        let mask = [0x37u8, 0xfa, 0x21, 0x3d];
        let mut frame = Vec::with_capacity(payload.len() + 14);
        frame.push(0x81); // FIN + text
        let len = payload.len();
        if len < 126 {
            frame.push(0x80 | (len as u8));
        } else if len <= u16::MAX as usize {
            frame.push(0x80 | 126);
            frame.extend_from_slice(&(len as u16).to_be_bytes());
        } else {
            frame.push(0x80 | 127);
            frame.extend_from_slice(&(len as u64).to_be_bytes());
        }
        frame.extend_from_slice(&mask);
        for (i, byte) in payload.iter().enumerate() {
            frame.push(byte ^ mask[i & 3]);
        }
        self.stream.write_all(&frame)?;
        self.stream.flush()?;
        Ok(())
    }

    fn recv_text(&mut self) -> Result<String> {
        let mut msg = Vec::new();
        loop {
            let mut head = [0u8; 2];
            self.stream.read_exact(&mut head)?;
            let fin = (head[0] & 0x80) != 0;
            let opcode = head[0] & 0x0f;
            let masked = (head[1] & 0x80) != 0;
            let mut len = (head[1] & 0x7f) as u64;
            if len == 126 {
                let mut ext = [0u8; 2];
                self.stream.read_exact(&mut ext)?;
                len = u16::from_be_bytes(ext) as u64;
            } else if len == 127 {
                let mut ext = [0u8; 8];
                self.stream.read_exact(&mut ext)?;
                len = u64::from_be_bytes(ext);
            }
            let mask = if masked {
                let mut m = [0u8; 4];
                self.stream.read_exact(&mut m)?;
                Some(m)
            } else {
                None
            };
            let mut payload = vec![0u8; len as usize];
            self.stream.read_exact(&mut payload)?;
            if let Some(m) = mask {
                for (i, byte) in payload.iter_mut().enumerate() {
                    *byte ^= m[i & 3];
                }
            }
            match opcode {
                0x8 => bail!("CDP WebSocket closed"),
                0x9 => {
                    // Pong
                    self.stream.write_all(&[0x8a, 0x80, 0, 0, 0, 0])?;
                    continue;
                }
                0xA => continue,
                _ => {
                    msg.extend_from_slice(&payload);
                    if fin {
                        return Ok(String::from_utf8(msg)?);
                    }
                }
            }
        }
    }

    fn call(
        &mut self,
        method: &str,
        params: serde_json::Value,
        deadline: Instant,
    ) -> Result<serde_json::Value> {
        let id = self.next_id;
        self.next_id += 1;
        let req = serde_json::json!({ "id": id, "method": method, "params": params });
        self.stream.set_write_timeout(Some(remaining(deadline, method)?))?;
        self.send_text(&req.to_string())?;
        loop {
            self.stream.set_read_timeout(Some(remaining(deadline, method)?))?;
            let txt = self.recv_text()?;
            let val: serde_json::Value = serde_json::from_str(&txt)?;
            if val.get("id").and_then(|v| v.as_u64()) == Some(id) {
                if let Some(err) = val.get("error") {
                    bail!("CDP {method} error: {err}");
                }
                return Ok(val);
            }
        }
    }
}

fn b64_encode(input: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(T[((n >> 18) & 63) as usize] as char);
        out.push(T[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 { T[((n >> 6) & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { T[(n & 63) as usize] as char } else { '=' });
    }
    out
}

fn b64_decode(input: &str) -> Result<Vec<u8>> {
    let mut out = Vec::with_capacity(input.len() * 3 / 4);
    let mut buf: u32 = 0;
    let mut bits: u8 = 0;
    for b in input.bytes() {
        let v = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' | b'\r' | b'\n' | b' ' | b'\t' => continue,
            _ => bail!("invalid base64 byte {b}"),
        };
        buf = (buf << 6) | (v as u32);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buf >> bits) as u8);
            buf &= (1u32 << bits) - 1;
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::{append_hash, b64_decode, b64_encode};

    #[test]
    fn append_hash_normalizes_leading_pound_and_replaces_existing() {
        assert_eq!(
            append_hash("http://127.0.0.1:7420/".into(), Some("tab=queued&open=x")),
            "http://127.0.0.1:7420/#tab=queued&open=x"
        );
        assert_eq!(
            append_hash("http://127.0.0.1:7420/#old".into(), Some("#tab=flight")),
            "http://127.0.0.1:7420/#tab=flight"
        );
        assert_eq!(
            append_hash("http://127.0.0.1:7420/".into(), None),
            "http://127.0.0.1:7420/"
        );
    }

    #[test]
    fn base64_roundtrip_matches_rfc_vectors() {
        assert_eq!(b64_encode(b"hello world"), "aGVsbG8gd29ybGQ=");
        assert_eq!(b64_decode("aGVsbG8gd29ybGQ=").unwrap(), b"hello world");
        assert_eq!(b64_encode(b"a"), "YQ==");
        assert_eq!(b64_decode("YQ==").unwrap(), b"a");
    }
}
