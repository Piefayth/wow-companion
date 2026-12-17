//! Blizzard's auction data for the player's Forever houses (docs/proposals/auction-api.md):
//! fetched by the watcher (`start`, src/watcher.rs) or CLI (`wow-companion auctions ...`),
//! game open or not, and queried natively by `wow-companion market`, `wow-companion crafts`,
//! and the MCP server (`src/mcp/`). The client is `%LOCALAPPDATA%\wow-companion\blizzard.toml`
//! (`load_config`; its ruleset's houses are `blizzard::RULESETS`'), never the repository.
//!
//! Kept under `%LOCALAPPDATA%\wow-companion\api\`, nothing past 30 days (Blizzard's terms §2.18):
//!   houses.json             the ruleset's houses by faction, written at each fetch (`market::houses`)
//!   fetches-<house>.log     every fetch: time asked, content hash, auction count
//!   snap/<house>/<t>.tsv.gz snapshot (t: first fetch returning it), previous fetch on line 1
//!   left/<house>/<day>.tsv  per pair of snapshots, each auction that left or partially filled
//!   hist/<house>/<t>.tsv    Market.lua history records derived from each snapshot pair

use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    fs,
    io::{self, BufRead, Read, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use flate2::{
    Compression,
    read::GzDecoder,
    write::ZlibEncoder,
};
use serde_json::Value;
use wow_companion_settings::{Settings, blizzard::{self, FACTIONS}};

use crate::market::{
    self, MED_H, SnapRow, api_dir, band_num, encode_base64, keep_snap, least_band, load_snap, py_float_str,
    py_round, py_round_1, snaps,
};
use crate::savedvars::Lua;

const TICK: Duration = Duration::from_secs(300);
pub(crate) const KEEP_DAYS: i64 = 30;
pub(crate) const FETCH_EVERY: i64 = 900;
pub(crate) const HIST_DAYS: i64 = 2;
pub(crate) const SIDES: [&str; 4] = ["filled", "cheap", "dear", "alone"];
pub(crate) const DEMAND_COLUMNS: [&str; 6] = [
    "filled_day",
    "cheap_day",
    "dear_day",
    "alone_day",
    "bc_mean_copper",
    "bc_median_copper",
];

#[derive(Clone, Debug)]
pub(crate) struct BlizzardConfig {
    pub(crate) client_id: String,
    pub(crate) client_secret: String,
    pub(crate) region: String,
    pub(crate) ruleset: String,
}

impl BlizzardConfig {
    /// The ruleset's houses (`blizzard::RULESETS`), each fetch recording them in api/houses.json
    /// for every reader of the kept data (`market::houses`).
    pub(crate) fn houses(&self) -> io::Result<[(u32, &'static str); 3]> {
        blizzard::houses(&self.ruleset)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, format!("unknown ruleset {}", self.ruleset)))
    }
}

/// blizzard.toml's client, none until every key is set.
pub(crate) fn load_config(base: &Path) -> Option<BlizzardConfig> {
    let text = fs::read_to_string(base.join("blizzard.toml")).ok()?;
    let cfg = Settings::parse(&text).ok()?;
    let [client_id, client_secret, region, ruleset] = blizzard::KEYS.map(|key| cfg.get(key).unwrap_or_default().to_owned());
    if [&client_id, &client_secret, &region, &ruleset].iter().any(|v| v.is_empty()) {
        return None;
    }
    Some(BlizzardConfig { client_id, client_secret, region, ruleset })
}

// --- OS localtime matching Python's time.localtime / time.mktime on Windows & Unix --------------

#[repr(C)]
#[derive(Default)]
struct Ctm {
    tm_sec: i32,
    tm_min: i32,
    tm_hour: i32,
    tm_mday: i32,
    tm_mon: i32,
    tm_year: i32,
    tm_wday: i32,
    tm_yday: i32,
    tm_isdst: i32,
}

#[cfg(windows)]
unsafe extern "C" {
    fn _gmtime64_s(tm: *mut Ctm, time: *const i64) -> i32;
    fn _localtime64_s(tm: *mut Ctm, time: *const i64) -> i32;
    fn _mktime64(tm: *mut Ctm) -> i64;
}

#[cfg(unix)]
unsafe extern "C" {
    fn gmtime_r(time: *const i64, tm: *mut Ctm) -> *mut Ctm;
    fn localtime_r(time: *const i64, tm: *mut Ctm) -> *mut Ctm;
    fn mktime(tm: *mut Ctm) -> i64;
}

fn local_tm(secs: i64) -> Ctm {
    let mut tm = Ctm::default();
    #[cfg(windows)]
    unsafe {
        let _ = _localtime64_s(&mut tm, &secs);
    }
    #[cfg(unix)]
    unsafe {
        let _ = localtime_r(&secs, &mut tm);
    }
    tm
}

pub(crate) fn utc_day(secs:i64)->String{
    let mut tm=Ctm::default();
    #[cfg(windows)]
    unsafe { _gmtime64_s(&mut tm,&secs); }
    #[cfg(unix)]
    unsafe { gmtime_r(&secs,&mut tm); }
    format!("{:04}-{:02}-{:02}", tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday)
}

pub(crate) fn local_ymd(secs: i64) -> String {
    let tm = local_tm(secs);
    format!("{:04}-{:02}-{:02}", tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday)
}

pub(crate) fn local_hm(secs: i64) -> String {
    let tm = local_tm(secs);
    format!("{:02}:{:02}", tm.tm_hour, tm.tm_min)
}

pub(crate) fn local_md_hm(secs: i64) -> String {
    let tm = local_tm(secs);
    format!("{:02}-{:02} {:02}:{:02}", tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min)
}

pub(crate) fn local_d_hm(secs: i64) -> String {
    let tm = local_tm(secs);
    format!("{:02} {:02}:{:02}", tm.tm_mday, tm.tm_hour, tm.tm_min)
}

pub(crate) fn local_min(secs: i64) -> String {
    let tm = local_tm(secs);
    format!("{:02}", tm.tm_min)
}

pub(crate) fn local_timestamp(input: &str) -> Option<i64> {
    let (ymd, clock) = input.split_once(' ').unwrap_or((input, "00:00:00"));
    let mut time = clock.split(':');
    let mut parts = ymd.split('-');
    let year: i32 = parts.next()?.parse().ok()?;
    let mon: i32 = parts.next()?.parse().ok()?;
    let mday: i32 = parts.next()?.parse().ok()?;
    let mut tm = Ctm {
        tm_year: year - 1900,
        tm_mon: mon - 1,
        tm_mday: mday,
        tm_hour: time.next()?.parse().ok()?,
        tm_min: time.next()?.parse().ok()?,
        tm_sec: time.next()?.parse().ok()?,
        tm_isdst: -1,
        ..Default::default()
    };
    #[cfg(windows)]
    let t = unsafe { _mktime64(&mut tm) };
    #[cfg(unix)]
    let t = unsafe { mktime(&mut tm) };
    (t >= 0).then_some(t)
}

fn now_secs_f64() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn now_secs() -> i64 {
    now_secs_f64() as i64
}

// --- FIPS 180-4 SHA-256 (zero external crate dependencies) --------------------------------------

fn sha256_hex(data: &[u8]) -> String {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut buf = Vec::with_capacity((data.len() + 9 + 63) & !63);
    buf.extend_from_slice(data);
    buf.push(0x80);
    while (buf.len() % 64) != 56 {
        buf.push(0);
    }
    buf.extend_from_slice(&bit_len.to_be_bytes());
    for chunk in buf.chunks_exact(64) {
        let mut w = [0u32; 64];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([chunk[4 * i], chunk[4 * i + 1], chunk[4 * i + 2], chunk[4 * i + 3]]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16].wrapping_add(s0).wrapping_add(w[i - 7]).wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let t1 = hh.wrapping_add(s1).wrapping_add(ch).wrapping_add(K[i]).wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let t2 = s0.wrapping_add(maj);
            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(t1);
            d = c;
            c = b;
            b = a;
            a = t1.wrapping_add(t2);
        }
        for (slot, delta) in h.iter_mut().zip([a, b, c, d, e, f, g, hh]) {
            *slot = slot.wrapping_add(delta);
        }
    }
    let mut out = String::with_capacity(64);
    for word in h {
        use std::fmt::Write as _;
        let _ = write!(out, "{word:08x}");
    }
    out
}

fn write_atomic(path: &Path, text: &str) -> io::Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut part = path.as_os_str().to_owned();
    part.push(".part");
    let part = PathBuf::from(part);
    fs::write(&part, text.as_bytes())?;
    fs::rename(&part, path)
}

fn encode_zlib_b64(raw: &str) -> io::Result<String> {
    let mut z = ZlibEncoder::new(Vec::new(), Compression::new(4));
    z.write_all(raw.as_bytes())?;
    let compressed = z.finish()?;
    Ok(encode_base64(&compressed))
}

/// One whole item per line, with a separately compressed directory per page.
pub(crate) fn encode_pages(rows: impl IntoIterator<Item = (u32, String)>) -> io::Result<String> {
    let mut data: Vec<String> = Vec::new();
    let mut directory: Vec<String> = Vec::new();
    let mut ids: Vec<String> = Vec::new();
    let mut lines = String::new();
    let flush = |data: &mut Vec<String>, directory: &mut Vec<String>, ids: &mut Vec<String>, lines: &mut String| -> io::Result<()> {
        if !lines.is_empty() {
            data.push(encode_zlib_b64(lines)?);
            directory.push(encode_zlib_b64(&ids.join(","))?);
            lines.clear();
            ids.clear();
        }
        Ok(())
    };
    for (item, text) in rows {
        let line = format!("{item}\t{text}\n");
        if lines.len() + line.len() > 48000 {
            flush(&mut data, &mut directory, &mut ids, &mut lines)?;
        }
        ids.push(item.to_string());
        lines.push_str(&line);
    }
    flush(&mut data, &mut directory, &mut ids, &mut lines)?;
    let d_str: Vec<String> = data.into_iter().map(|p| format!("\"{p}\"")).collect();
    let dir_str: Vec<String> = directory.into_iter().map(|p| format!("\"{p}\"")).collect();
    Ok(format!("pages={{{}}},directory={{{}}}", d_str.join(","), dir_str.join(",")))
}

// --- Blizzard HTTP client via system `curl` with config over stdin (secrets never in argv) ------

#[derive(Debug)]
enum HttpError {
    Status { url: String, code: u16 },
    Transport(String),
}

impl std::fmt::Display for HttpError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            HttpError::Status { url, code, .. } => write!(f, "HTTP Error {code}: {url}"),
            HttpError::Transport(msg) => write!(f, "{msg}"),
        }
    }
}

fn curl_escape(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

fn curl_request(url: &str, headers: &[String], post_body: Option<&str>, timeout_secs: u64) -> Result<Vec<u8>, HttpError> {
    let mut cfg = String::new();
    cfg.push_str(&format!("url = \"{}\"\n", curl_escape(url)));
    cfg.push_str(&format!("max-time = {timeout_secs}\n"));
    for h in headers {
        cfg.push_str(&format!("header = \"{}\"\n", curl_escape(h)));
    }
    if let Some(body) = post_body {
        cfg.push_str("request = \"POST\"\n");
        cfg.push_str(&format!("data-raw = \"{}\"\n", curl_escape(body)));
    }
    let mut child = Command::new("curl")
        .args(["-sS", "-K", "-", "-w", "\n%{http_code}"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| HttpError::Transport(e.to_string()))?;
    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(cfg.as_bytes())
            .map_err(|e| HttpError::Transport(e.to_string()))?;
    }
    let out = child.wait_with_output().map_err(|e| HttpError::Transport(e.to_string()))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_owned();
        return Err(HttpError::Transport(if err.is_empty() {
            format!("curl exited {}", out.status)
        } else {
            err
        }));
    }
    let raw = out.stdout;
    let split = raw
        .iter()
        .rposition(|&b| b == b'\n')
        .ok_or_else(|| HttpError::Transport("missing HTTP status line".into()))?;
    let code_str = std::str::from_utf8(&raw[split + 1..]).unwrap_or("").trim();
    let code: u16 = code_str
        .parse()
        .map_err(|_| HttpError::Transport(format!("invalid HTTP status {code_str:?}")))?;
    let body = raw[..split].to_vec();
    if !(200..300).contains(&code) {
        return Err(HttpError::Status { url: url.to_owned(), code });
    }
    Ok(body)
}

fn fetch_token(base: &Path, cfg: &BlizzardConfig) -> Result<String, HttpError> {
    let dir = api_dir(base);
    let path = dir.join("token.json");
    let client_hash = sha256_hex(format!("{}:{}", cfg.client_id, cfg.client_secret).as_bytes());
    if let Ok(text) = fs::read_to_string(&path)
        && let Ok(val) = serde_json::from_str::<Value>(&text)
        && val["client"].as_str() == Some(client_hash.as_str())
        && val["expires"].as_f64().is_some_and(|exp| exp > now_secs_f64() + 300.0)
        && let Some(tok) = val["token"].as_str()
    {
        return Ok(tok.to_owned());
    }
    let basic = encode_base64(format!("{}:{}", cfg.client_id, cfg.client_secret).as_bytes());
    let headers = vec![
        format!("Authorization: Basic {basic}"),
        "Content-Type: application/x-www-form-urlencoded".into(),
    ];
    let body = curl_request(
        "https://oauth.battle.net/token",
        &headers,
        Some("grant_type=client_credentials"),
        30,
    )?;
    let got: Value = serde_json::from_slice(&body).map_err(|e| HttpError::Transport(e.to_string()))?;
    let access_token = got["access_token"]
        .as_str()
        .ok_or_else(|| HttpError::Transport("oauth response missing access_token".into()))?
        .to_owned();
    let expires_in = got["expires_in"].as_f64().unwrap_or(3600.0);
    let doc = serde_json::json!({
        "client": client_hash,
        "token": access_token,
        "expires": now_secs_f64() + expires_in,
    });
    let _ = fs::create_dir_all(&dir);
    let _ = write_atomic(&path, &doc.to_string());
    Ok(access_token)
}

fn api_get(base: &Path, cfg: &BlizzardConfig, path: &str, namespace: &str) -> Result<Value, HttpError> {
    let tok = fetch_token(base, cfg)?;
    let url = format!(
        "https://{}.api.blizzard.com{path}?namespace={namespace}-forever-{}&locale=en_US",
        cfg.region, cfg.region
    );
    let headers = vec![format!("Authorization: Bearer {tok}"), "Accept-Encoding: gzip".into()];
    let raw = curl_request(&url, &headers, None, 180)?;
    let bytes = if raw.len() >= 2 && raw[0] == 0x1f && raw[1] == 0x8b {
        let mut dec = GzDecoder::new(&raw[..]);
        let mut out = Vec::new();
        dec.read_to_end(&mut out)
            .map_err(|e| HttpError::Transport(e.to_string()))?;
        out
    } else {
        raw
    };
    serde_json::from_slice(&bytes).map_err(|e| HttpError::Transport(e.to_string()))
}

// --- Departures ---------------------------------------------------------------------------------

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Departure {
    pub(crate) kind: String,
    pub(crate) relisted: bool,
    pub(crate) cheapest: Option<u64>,
    pub(crate) cheapest_known: bool,
    pub(crate) commodity: Option<bool>,
    pub(crate) row: SnapRow,
}

pub(crate) fn rows_of_json(data: &Value) -> Vec<SnapRow> {
    let mut out = Vec::new();
    let Some(auctions) = data.get("auctions").and_then(Value::as_array) else {
        return out;
    };
    for a in auctions {
        let Some(id) = a.get("id").and_then(Value::as_u64) else { continue };
        let item_obj = a.get("item");
        let item = item_obj.and_then(|o| o.get("id")).and_then(Value::as_u64).unwrap_or(0) as u32;
        let units = a.get("quantity").and_then(Value::as_u64).filter(|&u| u > 0).unwrap_or(1);
        let each = match a.get("unit_price").and_then(Value::as_u64).filter(|&p| p > 0) {
            Some(up) => up,
            None => {
                let bo = a.get("buyout").and_then(Value::as_u64).unwrap_or(0);
                py_round(bo as f64 / units as f64).max(0) as u64
            }
        };
        let bonuses = item_obj
            .and_then(|o| o.get("bonus_lists"))
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| v.as_u64().map(|n| n.to_string()).or_else(|| v.as_str().map(str::to_owned)))
                    .collect::<Vec<_>>()
                    .join(":")
            })
            .unwrap_or_default();
        let band = a.get("time_left").and_then(Value::as_str).unwrap_or("").to_owned();
        out.push(SnapRow { id, item, bonuses, units, each, band });
    }
    out
}

fn fetch_snapshot(base: &Path, cfg: &BlizzardConfig, house: u32) -> Result<(Vec<SnapRow>, BTreeSet<u32>), HttpError> {
    let path = format!("/data/wow/ruleset/{}/auctions/{house}", cfg.ruleset);
    let data = api_get(base, cfg, &path, "dynamic")?;
    let mut rows = rows_of_json(&data);
    let goods = if let Some(arr) = data.get("commodities").and_then(Value::as_array) {
        rows_of_json(&serde_json::json!({ "auctions": arr }))
    } else {
        let comm_data = api_get(base, cfg, &format!("{path}/commodities"), "dynamic")?;
        rows_of_json(&comm_data)
    };
    let commodities: BTreeSet<u32> = goods.iter().map(|r| r.item).collect();
    rows.extend(goods);
    // an answer can list one auction twice: it is kept once
    let mut seen = HashSet::new();
    rows.retain(|r| seen.insert(r.id));
    Ok((rows, commodities))
}

pub(crate) fn digest(rows: &[SnapRow], commodities: &BTreeSet<u32>) -> String {
    let mut sorted = rows.to_vec();
    sorted.sort();
    let mut payload = String::from("[[");
    for (i, r) in sorted.iter().enumerate() {
        if i > 0 {
            payload.push(',');
        }
        let bon = serde_json::to_string(&r.bonuses).unwrap();
        let band = serde_json::to_string(&r.band).unwrap();
        use std::fmt::Write as _;
        let _ = write!(payload, "[{},{},{bon},{},{},{band}]", r.id, r.item, r.units, r.each);
    }
    payload.push_str("],[");
    for (i, c) in commodities.iter().enumerate() {
        if i > 0 {
            payload.push(',');
        }
        use std::fmt::Write as _;
        let _ = write!(payload, "{c}");
    }
    payload.push_str("]]");
    sha256_hex(payload.as_bytes())
}


pub(crate) fn derive(a_rows: &[SnapRow], b_rows: &[SnapRow], span: Option<i64>, commodities: &BTreeSet<u32>) -> Vec<Departure> {
    let b_units: HashMap<u64, u64> = b_rows.iter().map(|r| (r.id, r.units)).collect();
    let a_ids: HashSet<u64> = a_rows.iter().map(|r| r.id).collect();
    let mut fresh: HashMap<(u32, &str, u64, u64), usize> = HashMap::new();
    for r in b_rows {
        if !a_ids.contains(&r.id) {
            *fresh.entry((r.item, r.bonuses.as_str(), r.units, r.each)).or_insert(0) += 1;
        }
    }
    let mut cheapest: HashMap<u32, u64> = HashMap::new();
    for r in a_rows {
        if b_units.contains_key(&r.id) && r.each > 0 {
            let entry = cheapest.entry(r.item).or_insert(r.each);
            if r.each < *entry {
                *entry = r.each;
            }
        }
    }
    let mut out = Vec::new();
    for r in a_rows {
        let low = cheapest.get(&r.item).copied();
        let commodity = Some(commodities.contains(&r.item));
        if let Some(&bu) = b_units.get(&r.id) {
            if bu < r.units {
                let mut lost = r.clone();
                lost.units = r.units - bu;
                out.push(Departure {
                    kind: "filled".into(),
                    relisted: false,
                    cheapest: low,
                    cheapest_known: true,
                    commodity,
                    row: lost,
                });
            }
            continue;
        }
        let kind = if span.is_some_and(|sp| least_band(&r.band) > sp) {
            "early"
        } else {
            "late"
        };
        let key = (r.item, r.bonuses.as_str(), r.units, r.each);
        let relisted = if let Some(cnt) = fresh.get_mut(&key)
            && *cnt > 0
        {
            *cnt -= 1;
            true
        } else {
            false
        };
        out.push(Departure {
            kind: kind.into(),
            relisted,
            cheapest: low,
            cheapest_known: true,
            commodity,
            row: r.clone(),
        });
    }
    out
}

#[cfg(test)]
pub(crate) fn side(dep: &Departure) -> Option<&'static str> {
    side_raw(&dep.kind, dep.row.each, dep.cheapest, dep.cheapest_known)
}

fn record_left(base: &Path, house: u32, a_first: i64, b_first: i64, span: Option<i64>, left: &[Departure]) -> io::Result<()> {
    let day = local_ymd(b_first);
    let dir = api_dir(base).join("left").join(house.to_string());
    fs::create_dir_all(&dir)?;
    let mut f = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(dir.join(format!("{day}.tsv")))?;
    let span_s = span.map(|s| s.to_string()).unwrap_or_else(|| "None".into());
    for d in left {
        let low_s = d.cheapest.map(|c| c.to_string()).unwrap_or_default();
        let comm = if d.commodity == Some(true) { 1 } else { 0 };
        writeln!(
            f,
            "{a_first}\t{b_first}\t{span_s}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{low_s}\t{comm}",
            d.kind,
            if d.relisted { 1 } else { 0 },
            d.row.id,
            d.row.item,
            d.row.bonuses,
            d.row.units,
            d.row.each,
            d.row.band,
        )?;
    }
    Ok(())
}

pub(crate) fn fetched(base: &Path, house: u32) -> Vec<(i64, String, usize)> {
    let path = api_dir(base).join(format!("fetches-{house}.log"));
    let Ok(text) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for line in text.lines() {
        if line.is_empty() {
            continue;
        }
        let mut cols = line.split('\t');
        if let (Some(t), Some(h), Some(n)) = (cols.next(), cols.next(), cols.next())
            && let (Ok(t), Ok(n)) = (t.parse::<i64>(), n.parse::<usize>())
        {
            out.push((t, h.to_owned(), n));
        }
    }
    out
}

fn side_raw(kind: &str, each: u64, cheapest: Option<u64>, cheapest_known: bool) -> Option<&'static str> {
    if kind == "filled" {
        return Some("filled");
    }
    if kind != "early" || each == 0 || !cheapest_known {
        return None;
    }
    match cheapest {
        None => Some("alone"),
        Some(low) => Some(if each <= low { "cheap" } else { "dear" }),
    }
}

struct RawDeparture<'a> {
    a: i64,
    b: i64,
    span: Option<i64>,
    kind: &'a str,
    item: u32,
    units: u64,
    each: u64,
    cheapest: Option<u64>,
    cheapest_known: bool,
    commodity: Option<bool>,
}

fn for_each_departure(
    base: &Path,
    house: u32,
    since: i64,
    until: Option<i64>,
    mut f_cb: impl FnMut(&RawDeparture<'_>),
) {
    let dir = api_dir(base).join("left").join(house.to_string());
    let Ok(entries) = fs::read_dir(&dir) else {
        return;
    };
    let first = format!("{}.tsv", local_ymd(since));
    let last = until.map(|u| format!("{}.tsv", local_ymd(u)));
    let mut names: Vec<String> = entries
        .flatten()
        .filter_map(|e| e.file_name().into_string().ok())
        .collect();
    names.sort();
    let mut line = String::new();
    for name in names {
        if name < first || last.as_ref().is_some_and(|l| &name > l) {
            continue;
        }
        let Ok(file) = fs::File::open(dir.join(&name)) else { continue };
        let mut reader = io::BufReader::with_capacity(64 * 1024, file);
        loop {
            line.clear();
            let Ok(n) = reader.read_line(&mut line) else { break };
            if n == 0 {
                break;
            }
            let s = line.trim_end_matches(['\r', '\n']);
            let mut cols = s.split('\t');
            let (Some(c0), Some(c1), Some(c2), Some(c3), Some(_c4), Some(_c5), Some(c6), Some(_c7), Some(c8), Some(c9), Some(_c10)) = (
                cols.next(), cols.next(), cols.next(), cols.next(), cols.next(), cols.next(),
                cols.next(), cols.next(), cols.next(), cols.next(), cols.next(),
            ) else {
                continue;
            };
            let Ok(b) = c1.parse::<i64>() else { continue };
            if b < since || until.is_some_and(|u| b > u) {
                continue;
            }
            let Ok(a) = c0.parse::<i64>() else { continue };
            let (Ok(item), Ok(units), Ok(each)) = (c6.parse::<u32>(), c8.parse::<u64>(), c9.parse::<u64>()) else {
                continue;
            };
            let span = if c2 == "None" { None } else { c2.parse::<i64>().ok() };
            let (cheapest, cheapest_known, commodity) = match cols.next() {
                Some(c11) => {
                    let low = if c11.is_empty() { None } else { c11.parse::<u64>().ok() };
                    (low, true, cols.next().map(|c| c == "1"))
                }
                None => (None, false, None),
            };
            f_cb(&RawDeparture { a, b, span, kind: c3, item, units, each, cheapest, cheapest_known, commodity });
        }
    }
}

#[derive(Clone, Debug, Default)]
pub(crate) struct DemandCell {
    pub(crate) filled: u64,
    pub(crate) cheap: u64,
    pub(crate) dear: u64,
    pub(crate) alone: u64,
    pub(crate) clearing_copper: Option<f64>,
    pub(crate) bc_mean_copper: Option<i64>,
    pub(crate) bc_median_copper: Option<u64>,
}

impl DemandCell {
    pub(crate) fn side_units(&self, side: &str) -> u64 {
        match side {
            "filled" => self.filled,
            "cheap" => self.cheap,
            "dear" => self.dear,
            "alone" => self.alone,
            _ => 0,
        }
    }
}

#[derive(Clone, Debug, Default)]
pub(crate) struct DemandRow {
    pub(crate) filled_day: Option<f64>,
    pub(crate) cheap_day: Option<f64>,
    pub(crate) dear_day: Option<f64>,
    pub(crate) alone_day: Option<f64>,
    pub(crate) bc_mean_copper: Option<i64>,
    pub(crate) bc_median_copper: Option<u64>,
}

pub(crate) fn demand(base: &Path, house: u32, hours: f64, now: Option<i64>) -> (BTreeMap<u32, DemandCell>, f64) {
    let now = now.unwrap_or_else(now_secs);
    let since = (now as f64 - hours * 3600.0).floor() as i64;
    let mut pairs: HashSet<(i64, i64)> = HashSet::new();
    let mut bought: HashMap<u32, u64> = HashMap::new();
    let mut copper: HashMap<u32, u128> = HashMap::new();
    let mut prices: HashMap<u32, BTreeMap<u64, u64>> = HashMap::new();
    let mut units: HashMap<u32, [u64; 4]> = HashMap::new();
    let long_least = least_band("LONG");

    for_each_departure(base, house, since, Some(now), |rec| {
        if rec.kind == "filled" && rec.units > 0 && rec.each > 0 {
            *bought.entry(rec.item).or_insert(0) += rec.units;
            *copper.entry(rec.item).or_insert(0) += (rec.units as u128) * (rec.each as u128);
        }
        if rec.span.is_none_or(|sp| sp >= long_least) {
            return;
        }
        pairs.insert((rec.a, rec.b));
        if let Some(s) = side_raw(rec.kind, rec.each, rec.cheapest, rec.cheapest_known) {
            let arr = units.entry(rec.item).or_insert([0; 4]);
            let idx = match s {
                "filled" => 0,
                "cheap" => 1,
                "dear" => 2,
                _ => 3,
            };
            arr[idx] += rec.units;
            if (s == "filled" || s == "cheap") && rec.units > 0 {
                *prices.entry(rec.item).or_default().entry(rec.each).or_insert(0) += rec.units;
            }
        }
    });
    let covered_secs: i64 = pairs.iter().map(|&(a, b)| b - a.max(since)).sum();
    let covered = covered_secs as f64 / 3600.0;
    let all_items: BTreeSet<u32> = units.keys().chain(bought.keys()).copied().collect();
    let mut out = BTreeMap::new();
    for item in all_items {
        let arr = units.get(&item).copied().unwrap_or([0; 4]);
        let bq = bought.get(&item).copied().unwrap_or(0);
        let clearing_copper = if bq > 0 {
            Some(*copper.get(&item).unwrap_or(&0) as f64 / bq as f64)
        } else {
            None
        };
        let (bc_mean_copper, bc_median_copper) = match prices.get(&item) {
            Some(hist) if !hist.is_empty() => {
                let mut total_n = 0u64;
                let mut sum = 0u128;
                for (&p, &n) in hist {
                    total_n += n;
                    sum += (p as u128) * (n as u128);
                }
                let mean = py_round(sum as f64 / total_n as f64);
                let target = total_n / 2;
                let mut run = 0u64;
                let mut med = 0u64;
                for (&p, &n) in hist {
                    run += n;
                    if run > target {
                        med = p;
                        break;
                    }
                }
                (Some(mean), Some(med))
            }
            _ => (None, None),
        };
        out.insert(
            item,
            DemandCell {
                filled: arr[0],
                cheap: arr[1],
                dear: arr[2],
                alone: arr[3],
                clearing_copper,
                bc_mean_copper,
                bc_median_copper,
            },
        );
    }
    (out, covered)
}

pub(crate) fn demand_row(cell: Option<&DemandCell>, covered: f64) -> DemandRow {
    let rate = |v: u64| -> Option<f64> {
        if covered != 0.0 {
            Some(py_round_1(v as f64 / covered * 24.0))
        } else {
            None
        }
    };
    let empty = DemandCell::default();
    let c = cell.unwrap_or(&empty);
    DemandRow {
        filled_day: rate(c.filled),
        cheap_day: rate(c.cheap),
        dear_day: rate(c.dear),
        alone_day: rate(c.alone),
        bc_mean_copper: c.bc_mean_copper,
        bc_median_copper: c.bc_median_copper,
    }
}

pub(crate) fn demand_lua(base: &Path, cfg: &BlizzardConfig, now: i64) -> io::Result<(String, usize)> {
    let mut out = vec![
        "-- written by wow-companion auctions from Blizzard's auction data; never edited by hand".to_owned(),
        format!("WowCompanionMarketDemand = {{ at = {now},"),
    ];
    let mut items = HashSet::new();
    for (house, faction) in cfg.houses()? {
        let (got, _) = demand(base, house, 24.0, Some(now));
        out.push(format!("{faction} = {{"));
        for (item, cell) in got {
            let n = cell.filled + cell.cheap;
            if n > 0 || cell.clearing_copper.is_some() {
                items.insert(item);
                let med = cell
                    .bc_median_copper
                    .filter(|&m| m != 0)
                    .map(|m| m.to_string())
                    .unwrap_or_else(|| "nil".into());
                let clearing = cell
                    .clearing_copper
                    .filter(|&c| c != 0.0)
                    .map(py_float_str)
                    .unwrap_or_else(|| "nil".into());
                out.push(format!("[{item}] = {{ units={n}, median={med}, clearing={clearing} }},"));
            }
        }
        out.push("},".into());
    }
    out.push("}".into());
    Ok((out.join("\n") + "\n", items.len()))
}

// --- History records & Market.lua Sales.lua catalogue -------------------------------------------

fn hist_path(base: &Path, house: u32, first: i64) -> PathBuf {
    api_dir(base).join("hist").join(house.to_string()).join(format!("{first}.tsv"))
}

pub(crate) fn hist_since(base: &Path, house: u32, since: i64) -> Vec<(i64, PathBuf)> {
    let dir = api_dir(base).join("hist").join(house.to_string());
    let Ok(entries) = fs::read_dir(&dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else { continue };
        let Some(stem) = name.strip_suffix(".tsv") else { continue };
        if !stem.is_empty() && stem.bytes().all(|b| b.is_ascii_digit())
            && let Ok(ts) = stem.parse::<i64>()
            && ts >= since
        {
            out.push((ts, path));
        }
    }
    out.sort_by_key(|(ts, _)| *ts);
    out
}

pub(crate) fn hist_record(
    base: &Path,
    house: u32,
    first: i64,
    a_rows: &[SnapRow],
    b_rows: &[SnapRow],
    span: Option<i64>,
    left: &[Departure],
) -> io::Result<()> {
    let mut low: HashMap<u32, u64> = HashMap::new();
    let mut stock: HashMap<u32, u64> = HashMap::new();
    let mut eligible: HashMap<u32, u64> = HashMap::new();
    let mut gone: HashMap<u32, BTreeMap<u64, u64>> = HashMap::new();
    for r in b_rows {
        if r.each > 0 {
            let e = low.entry(r.item).or_insert(r.each);
            if r.each < *e {
                *e = r.each;
            }
        }
    }
    for r in a_rows {
        *stock.entry(r.item).or_insert(0) += r.units;
        if span.is_some_and(|sp| least_band(&r.band) > sp) {
            *eligible.entry(r.item).or_insert(0) += r.units;
        }
    }
    for d in left {
        if d.kind == "early" && !d.relisted && d.row.each > 0 {
            *gone.entry(d.row.item).or_default().entry(d.row.each).or_insert(0) += d.row.units;
        }
    }
    let all_items: BTreeSet<u32> = low.keys().chain(eligible.keys()).copied().collect();
    let mut text = String::new();
    for item in all_items {
        let el = eligible.get(&item).copied().unwrap_or(0);
        let st = stock.get(&item).copied().unwrap_or(0);
        let l = low.get(&item).copied().unwrap_or(0);
        let pairs = gone
            .get(&item)
            .map(|m| m.iter().map(|(e, n)| format!("{e}:{n}")).collect::<Vec<_>>().join(" "))
            .unwrap_or_default();
        let gap = if el > 0 { span.unwrap_or(0) } else { 0 };
        use std::fmt::Write as _;
        let _ = writeln!(text, "{item}\t{l}\t{pairs}\t{el}\t{st}\t{gap}");
    }
    write_atomic(&hist_path(base, house, first), &text)
}

fn hist_backfill(base: &Path, house: u32) -> io::Result<usize> {
    let kept = snaps(base, house);
    let pending: Vec<_> = kept
        .windows(2)
        .filter(|w| !hist_path(base, house, w[1].0).exists())
        .collect();
    if pending.is_empty() {
        return Ok(0);
    }
    let want_b: HashSet<i64> = pending.iter().map(|w| w[1].0).collect();
    let mut by_pair: HashMap<i64, Vec<Departure>> = HashMap::new();
    for_each_departure(base, house, pending[0][1].0, None, |rec| {
        if want_b.contains(&rec.b) {
            by_pair.entry(rec.b).or_default().push(Departure {
                kind: rec.kind.to_owned(),
                relisted: false,
                cheapest: rec.cheapest,
                cheapest_known: rec.cheapest_known,
                commodity: rec.commodity,
                row: SnapRow {
                    id: 0,
                    item: rec.item,
                    bonuses: String::new(),
                    units: rec.units,
                    each: rec.each,
                    band: String::new(),
                },
            });
        }
    });
    for w in &pending {
        let (a_before, a_rows) = load_snap(&w[0].1)?;
        let (_, b_rows) = load_snap(&w[1].1)?;
        let span = if a_before > 0 { Some(w[1].0 - a_before) } else { None };
        let deps = by_pair.get(&w[1].0).map(Vec::as_slice).unwrap_or(&[]);
        hist_record(base, house, w[1].0, &a_rows, &b_rows, span, deps)?;
    }
    Ok(pending.len())
}

// A low witnesses the current snapshot. Stock belongs to its predecessor, if still known.
fn history_listings(path: &Path, first: i64, previous: Option<i64>, mut record: impl FnMut(u32, i64)) -> io::Result<usize> {
    let mut total = 0;
    for line in fs::read_to_string(path)?.lines() {
        let cols: Vec<_> = line.split('\t').collect();
        let [id, low, _, _, stock, _] = cols.as_slice() else {
            return Err(io::Error::other("invalid auction history"));
        };
        let item = id.parse().map_err(io::Error::other)?;
        if low.parse::<u64>().map_err(io::Error::other)? > 0 {
            total += 1;
            record(item, first);
        } else if stock.parse::<u64>().map_err(io::Error::other)? > 0
            && let Some(at) = previous
        {
            record(item, at);
        }
    }
    Ok(total)
}

pub(crate) fn witnesses(base: &Path, mut add: impl FnMut(u32, i64, &str)) -> io::Result<(usize, usize)> {
    let games = market::game_listings(base, &mut BTreeSet::new(), |_, id, at| add(id, at, "Auction listing"))?;
    let mut histories = 0;
    let dir = api_dir(base).join("hist");
    if dir.try_exists()? {
        for entry in fs::read_dir(dir)? {
            let Ok(house) = entry?.file_name().to_string_lossy().parse::<u32>() else {
                continue;
            };
            let why = format!("Auction listing (house {house})");
            let previous = predecessors(base, house);
            for (first, path) in hist_since(base, house, 0) {
                history_listings(&path, first, previous.get(&first).copied(), |id, at| add(id, at, &why))?;
                histories += 1;
            }
        }
    }
    Ok((games, histories))
}

fn predecessors(base: &Path, house: u32) -> HashMap<i64, i64> {
    snaps(base, house).windows(2).map(|w| (w[1].0, w[0].0)).collect()
}

fn market_reads(
    base: &Path,
    cfg: &BlizzardConfig,
    cache: &Path,
) -> io::Result<(BTreeMap<String, BTreeMap<String, usize>>, BTreeMap<String, BTreeMap<String, i64>>)> {
    let state: Value = if cache.is_file() {
        serde_json::from_slice(&fs::read(cache)?).unwrap_or(Value::Object(Default::default()))
    } else {
        Value::Object(Default::default())
    };
    let mut batches: BTreeSet<String> = state["batches"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .collect();
    let mut seen: BTreeMap<String, BTreeMap<String, i64>> = BTreeMap::new();
    if let Some(obj) = state["seen"].as_object() {
        for (h, items) in obj {
            let mut m = BTreeMap::new();
            if let Some(io) = items.as_object() {
                for (k, v) in io {
                    if let Some(at) = v.as_i64() {
                        m.insert(k.clone(), at);
                    }
                }
            }
            seen.insert(h.clone(), m);
        }
    }
    let mut record = |house: &str, item: u32, at: i64| {
        if !FACTIONS.contains(&house) {
            return;
        }
        let m = seen.entry(house.to_owned()).or_default();
        let key = item.to_string();
        let entry = m.entry(key).or_insert(0);
        if at > *entry {
            *entry = at;
        }
    };
    market::game_listings(base, &mut batches, &mut record)?;
    let mut counts: BTreeMap<String, BTreeMap<String, usize>> = BTreeMap::new();
    for (house, faction) in cfg.houses()? {
        let known = state["counts"][faction].as_object();
        let mut kept: BTreeMap<String, usize> = BTreeMap::new();
        let previous = predecessors(base, house);
        for (first, path) in hist_since(base, house, 0) {
            let key = first.to_string();
            if let Some(n) = known.and_then(|o| o.get(&key)).and_then(Value::as_u64) {
                kept.insert(key, n as usize);
                continue;
            }
            let total = history_listings(&path, first, previous.get(&first).copied(), |item,at| record(faction,item,at))?;
            kept.insert(key, total);
        }
        counts.insert(faction.to_owned(), kept);
    }
    let doc = serde_json::json!({
        "batches": batches.into_iter().collect::<Vec<_>>(),
        "seen": seen,
        "counts": counts,
    });
    write_atomic(cache, &doc.to_string())?;
    Ok((counts, seen))
}

fn sighting_lua(seen: &BTreeMap<String, BTreeMap<String, i64>>) -> String {
    let mut parts = Vec::new();
    for house in FACTIONS {
        if let Some(items) = seen.get(house) {
            let inner: Vec<String> = items
                .iter()
                .filter_map(|(k, &at)| Some(format!("[{}]={at}", k.parse::<u32>().ok()?)))
                .collect();
            parts.push(format!("{house} = {{{}}}", inner.join(", ")));
        }
    }
    format!("{{ {} }}", parts.join(", "))
}

/// Decoded house history from `WowCompanionMarketDB.history` (save file) for `api_lua` and `catalogue`.
#[derive(Default)]
struct SavedHouseHistory {
    times: Vec<i64>,
    items: HashMap<u32, String>,
}

fn load_saved_market_history() -> HashMap<String, SavedHouseHistory> {
    let Ok(Some(path)) = crate::harvest::newest_save("WowCompanion_Market") else {
        return HashMap::new();
    };
    let Ok(text) = crate::savedvars::read(&path) else {
        return HashMap::new();
    };
    let Some(db) = crate::savedvars::global(&text, "WowCompanionMarketDB") else {
        return HashMap::new();
    };
    let Some(hist) = db.get("history") else {
        return HashMap::new();
    };
    let mut out = HashMap::new();
    for (k, v) in hist.entries() {
        let Some(Lua::Text(house)) = k else { continue };
        let mut h = SavedHouseHistory::default();
        if let Some(times_tbl) = v.get("times") {
            for (_, tv) in times_tbl.entries() {
                if let Some(t) = tv.number() {
                    h.times.push(t as i64);
                }
            }
        }
        if let Some(items_tbl) = v.get("items") {
            if let (Some(pages), Some(directory)) = (items_tbl.get("pages"), items_tbl.get("directory")) {
                for ((_, pv), (_, dv)) in pages.entries().iter().zip(directory.entries().iter()) {
                    if let (Ok(pt), Ok(dt)) = (market::decode_market_page(&pv.text()), market::decode_market_page(&dv.text())) {
                        for (row, key) in pt.lines().zip(dt.split(',')) {
                            if let Some((name, raw)) = row.split_once('\t')
                                && name == key
                                && let Ok(id) = name.parse::<u32>()
                            {
                                h.items.insert(id, raw.to_owned());
                            }
                        }
                    }
                }
            } else {
                for (ik, iv) in items_tbl.entries() {
                    let id = match ik {
                        Some(Lua::Number(n)) => Some(*n as u32),
                        Some(Lua::Text(s)) => s.parse::<u32>().ok(),
                        _ => None,
                    };
                    if let Some(id) = id {
                        h.items.insert(id, iv.text());
                    }
                }
            }
        }
        out.insert(house.clone(), h);
    }
    out
}

/// Per-house API snapshot + history payload prepared for `api_lua` and `catalogue`.
struct ApiHousePayload {
    faction: String,
    scan_items: BTreeMap<u32, String>,
    hist_times: Vec<i64>,
    hist_items: BTreeMap<u32, String>,
}

fn api_lua_with_payload(
    base: &Path,
    cfg: &BlizzardConfig,
    now: i64,
    saved_history: &HashMap<String, SavedHouseHistory>,
) -> io::Result<(String, Vec<ApiHousePayload>)> {
    let newest: HashMap<&str, i64> = saved_history
        .iter()
        .filter_map(|(h, row)| row.times.iter().copied().max().map(|t| (h.as_str(), t)))
        .collect();
    for (house, _) in cfg.houses()? {
        hist_backfill(base, house)?;
    }
    let cache = api_dir(base).join(format!("reads-{}.json", cfg.ruleset));
    let (counts, seen) = market_reads(base, cfg, &cache)?;
    let mut out = vec![format!(
        "WowCompanionMarketAPI = {{ at = {now}, seen = {}, houses = {{",
        sighting_lua(&seen)
    )];
    let mut played: HashSet<String> = HashSet::from(["Neutral".to_owned()]);
    if let Some(f) = market::faction(base) {
        played.insert(f);
    }
    for (&f, &t) in &newest {
        if now - t < 7 * 86400 {
            played.insert(f.to_owned());
        }
    }
    let mut payloads = Vec::new();
    for (house, faction) in cfg.houses()? {
        let kept = snaps(base, house);
        if kept.is_empty() || !played.contains(faction) {
            continue;
        }
        let (first, ref path) = kept[kept.len() - 1];
        let (before, rows) = load_snap(path)?;
        let lag = if before > 0 { Some(first - before) } else { None };
        let bands = ["SHORT", "MEDIUM", "LONG", "VERY_LONG"]
            .iter()
            .map(|&b| {
                let v = match lag {
                    Some(l) => (least_band(b) - l).max(0),
                    None => 0,
                };
                format!("[{}] = {v}", band_num(b) - 1)
            })
            .collect::<Vec<_>>()
            .join(", ");
        let gear: HashSet<u32> = rows.iter().filter(|r| !r.bonuses.is_empty()).map(|r| r.item).collect();
        let mut items: BTreeMap<u32, Vec<String>> = BTreeMap::new();
        for r in &rows {
            let mut row = format!("{},{},{}", r.units, r.units * r.each, band_num(&r.band));
            if gear.contains(&r.item) && !r.bonuses.is_empty() {
                row.push(',');
                row.push_str(&r.bonuses);
            }
            items.entry(r.item).or_default().push(row);
        }
        let scan_items: BTreeMap<u32, String> = items.into_iter().map(|(id, v)| (id, v.join(";"))).collect();
        out.push(format!(
            "{faction} = {{ scan = {{ id = \"api:{house}@{first}\", house = \"{faction}\", taken = {first}, n = {}, versions = 1, api = true, bands = {{ {bands} }}, items = {{",
            rows.len()
        ));
        out.push(encode_pages(scan_items.iter().map(|(&id, s)| (id, s.clone())))?);
        out.push("} },".into());
        let since = (now - HIST_DAYS * 86400).max(newest.get(faction).copied().unwrap_or(0) + 1);
        let recs = hist_since(base, house, since);
        let mut per: BTreeMap<u32, Vec<String>> = BTreeMap::new();
        for (taken, p) in &recs {
            if let Ok(text) = fs::read_to_string(p) {
                for line in text.lines() {
                    let cols: Vec<&str> = line.split('\t').collect();
                    if cols.len() >= 6
                        && let Ok(item) = cols[0].parse::<u32>()
                    {
                        per.entry(item).or_default().push(format!(
                            "{taken},{},{},{},{},{}",
                            cols[1], cols[2], cols[3], cols[4], cols[5]
                        ));
                    }
                }
            }
        }
        let hist_items: BTreeMap<u32, String> = per.into_iter().map(|(id, v)| (id, v.join(";"))).collect();
        let reads_str = counts
            .get(faction)
            .map(|m| m.iter().map(|(t, n)| format!("[{t}] = {n}")).collect::<Vec<_>>().join(", "))
            .unwrap_or_default();
        out.push(format!("reads = {{ {reads_str} }},"));
        let hist_times: Vec<i64> = recs.iter().map(|(t, _)| *t).collect();
        let times_str: Vec<String> = hist_times.iter().map(ToString::to_string).collect();
        out.push(format!("history = {{ times = {{ {} }}, items = {{", times_str.join(", ")));
        out.push(encode_pages(hist_items.iter().map(|(&id, s)| (id, s.clone())))?);
        out.push("} } },".into());
        payloads.push(ApiHousePayload {
            faction: faction.to_owned(),
            scan_items,
            hist_times,
            hist_items,
        });
    }
    out.push("} }".into());
    Ok((out.join("\n") + "\n", payloads))
}

// --- Pure-Rust Market.lua + AuctionBuy.lua catalogue generator ----------------------------------

const CATALOGUE_ROW_FMT: &str = "^(%d+)\t(%d+)\t(%d*)$";

fn stock_of_listings(raw: &str) -> (u64, Option<u64>) {
    let mut up = 0u64;
    let mut low: Option<u64> = None;
    for part in raw.split(';') {
        let mut fields = part.split(',');
        let (Some(c_s), Some(b_s)) = (fields.next(), fields.next()) else { continue };
        let (Ok(count), Ok(buyout)) = (c_s.parse::<u64>(), b_s.parse::<u64>()) else { continue };
        if count > 0 {
            up += count;
            if buyout > 0 {
                let each = buyout / count;
                low = Some(low.map_or(each, |cur| cur.min(each)));
            }
        }
    }
    (up, low)
}

fn stats_middle(at: &BTreeMap<u64, u64>, total: u64) -> Option<u64> {
    if total == 0 {
        return None;
    }
    let mut run = 0u64;
    for (&v, &w) in at {
        run += w;
        if run * 2 >= total {
            return Some(v);
        }
    }
    None
}

struct HistRec {
    taken: i64,
    low: u64,
    left: Vec<(u64, u64)>,
    eligible: u64,
    stock: u64,
    gap: i64,
    held: i64,
}

fn parse_hist_records(raw: &str, from: i64) -> Vec<HistRec> {
    let mut out = Vec::new();
    for entry in raw.split(';') {
        if entry.is_empty() {
            continue;
        }
        let cols: Vec<&str> = entry.split(',').collect();
        if cols.len() < 3 {
            continue;
        }
        let (Ok(taken), Ok(low)) = (cols[0].parse::<i64>(), cols[1].parse::<u64>()) else {
            continue;
        };
        if taken < from {
            continue;
        }
        let mut left = Vec::new();
        for pair in cols[2].split_whitespace() {
            if let Some((e_s, u_s)) = pair.split_once(':')
                && let (Ok(e), Ok(u)) = (e_s.parse::<u64>(), u_s.parse::<u64>())
            {
                left.push((e, u));
            }
        }
        let eligible = cols.get(3).and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
        let stock = cols.get(4).and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
        let gap = cols.get(5).and_then(|s| s.parse::<i64>().ok()).unwrap_or(0);
        out.push(HistRec { taken, low, left, eligible, stock, gap, held: 0 });
    }
    out
}

fn market_evidence(times: &[i64], raw: &str) -> Option<(Option<u64>, Option<f64>)> {
    if times.is_empty() || raw.is_empty() {
        return None;
    }
    const WINDOW: i64 = 7 * 86400;
    let newest = *times.last()?;
    let mut at_idx = times.len() - 1;
    while at_idx > 0 && times[at_idx - 1] >= newest - WINDOW {
        at_idx -= 1;
    }
    let from = times[at_idx];
    let mut list = parse_hist_records(raw, from);
    if list.is_empty() {
        return None;
    }
    let mut total_held = 0i64;
    let mut cursor = at_idx;
    for i in 0..list.len() {
        while cursor < times.len() && times[cursor] < list[i].taken {
            cursor += 1;
        }
        let held = if list[i].low > 0
            && i + 1 < list.len()
            && cursor + 1 < times.len()
            && list[i + 1].taken == times[cursor + 1]
            && list[i + 1].low > 0
        {
            list[i + 1].taken - list[i].taken
        } else {
            0
        };
        list[i].held = held;
        total_held += held;
    }
    let mut held_at: BTreeMap<u64, u64> = BTreeMap::new();
    let mut listed = false;
    let mut units_scaled = 0.0f64;
    let mut seconds = 0i64;
    for r in &list {
        if r.low > 0 {
            listed = true;
            *held_at.entry(r.low).or_insert(0) += r.held.max(0) as u64;
        }
        if r.taken > from && r.eligible > 0 {
            let got: u64 = r.left.iter().map(|(_, u)| *u).sum();
            units_scaled += (got as f64) * (r.stock as f64) / (r.eligible as f64);
            seconds += r.gap;
        }
    }
    if !listed {
        return None;
    }
    let normal = if total_held > 0 {
        stats_middle(&held_at, total_held as u64)
    } else {
        None
    };
    let per_day = if seconds > 0 {
        Some((units_scaled / seconds as f64) * 86400.0)
    } else {
        None
    };
    Some((normal, per_day))
}

fn build_catalogue_lua(
    payloads: &[ApiHousePayload],
    saved_history: &HashMap<String, SavedHouseHistory>,
    addon_dir: &Path,
) -> io::Result<String> {
    let required = [
        "WowCompanion_Market/Stats.lua",
        "WowCompanion_Market/Market.lua",
        "WowCompanion_Counter/AuctionBuy.lua",
    ];
    if !required.iter().all(|r| addon_dir.join(r).is_file()) {
        return Ok(String::new());
    }
    let census = if addon_dir.join("WowCompanion_Items/Data.lua").is_file() {
        crate::items::load().ok()
    } else {
        None
    };

    struct CatItem {
        id: u32,
        up: u64,
        low: Option<u64>,
        normal: Option<u64>,
        per_day: Option<f64>,
        name: Option<String>,
        level: Option<i64>,
    }

    let mut out = Vec::new();
    for p in payloads {
        let own = saved_history.get(&p.faction);
        let mut times: Vec<i64> = own.map(|o| o.times.clone()).unwrap_or_default();
        let last_own = times.last().copied().unwrap_or(0);
        for &t in &p.hist_times {
            if t > last_own {
                times.push(t);
            }
        }
        let whole = p.hist_times.first().is_some_and(|&t| t > last_own);

        let escaped_fmt = CATALOGUE_ROW_FMT.replace('\t', "\\t");
        out.push(format!(
            "do local a=WowCompanionMarketAPI.houses.{} a.catalogue={{format=\"{escaped_fmt}\",blocks={{",
            p.faction
        ));

        let mut lines: Vec<String> = Vec::new();
        let mut byte_len = 0usize;
        let mut stocked: Vec<CatItem> = Vec::new();
        for (&id, raw_scan) in &p.scan_items {
            let (up, low) = stock_of_listings(raw_scan);
            let combined_hist = {
                let mine = own.and_then(|o| o.items.get(&id)).map(String::as_str);
                let extra = p.hist_items.get(&id).map(String::as_str).and_then(|s| {
                    if whole {
                        Some(s.to_owned())
                    } else {
                        let kept: Vec<&str> = s
                            .split(';')
                            .filter(|rec| {
                                rec.split(',').next().and_then(|t| t.parse::<i64>().ok()).unwrap_or(0) > last_own
                            })
                            .collect();
                        (!kept.is_empty()).then(|| kept.join(";"))
                    }
                });
                match (mine, extra) {
                    (Some(m), Some(e)) => Some(format!("{m};{e}")),
                    (Some(m), None) => Some(m.to_owned()),
                    (None, Some(e)) => Some(e),
                    (None, None) => None,
                }
            };
            let ev = combined_hist.as_deref().and_then(|r| market_evidence(&times, r));
            let (normal, per_day) = ev.unwrap_or((None, None));
            let (name, level) = census
                .as_ref()
                .and_then(|c| c.get(id))
                .filter(|it| it.name.is_some())
                .map(|it| (it.name.clone(), it.required_level))
                .unwrap_or((None, None));
            let line = format!("{id}\t{up}\t{}", low.map(|l| l.to_string()).unwrap_or_default());
            if byte_len + line.len() + 1 > 48000 && !lines.is_empty() {
                out.push(format!("\"{}\",", encode_zlib_b64(&lines.join("\n"))?));
                lines.clear();
                byte_len = 0;
            }
            byte_len += line.len() + 1;
            lines.push(line);
            if up > 0 {
                stocked.push(CatItem { id, up, low, normal, per_day, name, level });
            }
        }
        if !lines.is_empty() {
            out.push(format!("\"{}\",", encode_zlib_b64(&lines.join("\n"))?));
        }
        out.push("},orders={".into());
        let cmp_name = |a: &CatItem, b: &CatItem| {
            let an = a.name.as_deref().unwrap_or("~");
            let bn = b.name.as_deref().unwrap_or("~");
            an.cmp(bn).then_with(|| a.id.cmp(&b.id))
        };
        let emit_order = |out: &mut Vec<String>, label: &str, items: &[&CatItem]| {
            let ids: Vec<String> = items.iter().map(|i| i.id.to_string()).collect();
            out.push(format!("{label}={{{}}},", ids.join(",")));
        };
        let mut refs: Vec<&CatItem> = stocked.iter().collect();
        refs.sort_by(|a, b| cmp_name(a, b));
        emit_order(&mut out, "name", &refs);

        refs.sort_by(|a, b| {
            let ap = a.per_day.unwrap_or(0.0);
            let bp = b.per_day.unwrap_or(0.0);
            bp.total_cmp(&ap).then_with(|| cmp_name(a, b))
        });
        emit_order(&mut out, "sold", &refs);

        refs.sort_by(|a, b| {
            let al = a.low.unwrap_or(u64::MAX);
            let bl = b.low.unwrap_or(u64::MAX);
            al.cmp(&bl).then_with(|| cmp_name(a, b))
        });
        emit_order(&mut out, "cheap", &refs);

        refs.sort_by(|a, b| {
            let al = a.level.unwrap_or(i64::MAX);
            let bl = b.level.unwrap_or(i64::MAX);
            al.cmp(&bl).then_with(|| cmp_name(a, b))
        });
        emit_order(&mut out, "needs", &refs);

        refs.sort_by(|a, b| b.up.cmp(&a.up).then_with(|| cmp_name(a, b)));
        emit_order(&mut out, "up", &refs);

        let mut under: Vec<&CatItem> = stocked
            .iter()
            .filter(|i| matches!((i.low, i.normal), (Some(l), Some(n)) if l < n))
            .collect();
        under.sort_by(|a, b| {
            let ar = a.low.unwrap() as f64 / a.normal.unwrap() as f64;
            let br = b.low.unwrap() as f64 / b.normal.unwrap() as f64;
            ar.total_cmp(&br).then_with(|| cmp_name(a, b))
        });
        emit_order(&mut out, "under", &under);

        out.push("}} end".into());
    }
    Ok(if out.is_empty() { String::new() } else { out.join("\n") + "\n" })
}

pub(crate) const SALES: &str = "Sales.lua";

// The TOC needs a file even before the first fetch. Never replace a concurrent publication.
pub(crate) fn install(addons: &Path) -> io::Result<()> {
    let path = addons.join("WowCompanion_Market").join(SALES);
    match fs::File::create_new(&path) {
        Ok(_) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists && path.is_file() => Ok(()),
        Err(e) => Err(e),
    }
}

fn sales_lua(base: &Path, cfg: &BlizzardConfig, now: Option<i64>) -> io::Result<Option<(PathBuf, usize)>> {
    let now = now.unwrap_or_else(now_secs);
    let Some(addons) = crate::items::gamedata::addons_dir() else {
        return Ok(None);
    };
    let market_dir = addons.join("WowCompanion_Market");
    if !market_dir.is_dir() {
        return Ok(None);
    }
    let path = market_dir.join(SALES);
    let (summary, count) = demand_lua(base, cfg, now)?;
    let saved_history = load_saved_market_history();
    let (api, payloads) = api_lua_with_payload(base, cfg, now, &saved_history)?;
    let cat = build_catalogue_lua(&payloads, &saved_history, &addons)?;
    wow_companion_settings::replace_file(&path, (summary + &api + &cat).as_bytes())?;
    Ok(Some((path, count)))
}

// --- Fetch, prune, tick -------------------------------------------------------------------------

fn fetch_house(base: &Path, cfg: &BlizzardConfig, house: u32) -> Result<String, String> {
    let asked = now_secs();
    let (rows, commodities) = fetch_snapshot(base, cfg, house).map_err(|e| e.to_string())?;
    let h = digest(&rows, &commodities);
    let history = fetched(base, house);
    let kept = snaps(base, house);
    let before = history.last().map(|x| x.0).unwrap_or(0);
    let log_path = api_dir(base).join(format!("fetches-{house}.log"));
    let log = || -> io::Result<()> {
        fs::create_dir_all(api_dir(base))?;
        let mut f = fs::OpenOptions::new().create(true).append(true).open(&log_path)?;
        writeln!(f, "{asked}\t{h}\t{}", rows.len())
    };
    if let (Some(last_h), Some(last_k)) = (history.last(), kept.last())
        && last_h.1 == h
        && last_k.0 <= before
    {
        log().map_err(|e| e.to_string())?;
        return Ok(format!("{house}: unchanged since {}", local_hm(before)));
    }
    if kept.is_empty() {
        keep_snap(base, house, asked, before, &rows).map_err(|e| e.to_string())?;
        log().map_err(|e| e.to_string())?;
        return Ok(format!("{house}: first snapshot, {} auctions", rows.len()));
    }
    let (a_first, ref a_path) = kept[kept.len() - 1];
    let (a_before, a_rows) = load_snap(a_path).map_err(|e| e.to_string())?;
    let span = if a_before > 0 { Some(asked - a_before) } else { None };
    let left = derive(&a_rows, &rows, span, &commodities);
    hist_record(base, house, asked, &a_rows, &rows, span, &left).map_err(|e| e.to_string())?;
    record_left(base, house, a_first, asked, span, &left).map_err(|e| e.to_string())?;
    keep_snap(base, house, asked, before, &rows).map_err(|e| e.to_string())?;
    log().map_err(|e| e.to_string())?;
    let early = left.iter().filter(|d| d.kind == "early").count();
    let late = left.iter().filter(|d| d.kind == "late").count();
    let filled = left.iter().filter(|d| d.kind == "filled").count();
    if let Some(sp) = span {
        Ok(format!(
            "{house}: {} auctions; since {} (at most {:.1} h): {} left, {early} early, {filled} filled",
            rows.len(),
            local_hm(a_first),
            sp as f64 / 3600.0,
            early + late
        ))
    } else {
        Ok(format!(
            "{house}: {} auctions; {} left since the last, the span unknown",
            rows.len(),
            early + late
        ))
    }
}

fn discard(path: &Path) -> bool {
    match fs::remove_file(path) {
        Ok(()) => true,
        Err(e) if e.kind() == io::ErrorKind::PermissionDenied => false,
        Err(_) => true,
    }
}

pub(crate) fn prune(base: &Path, now: Option<f64>) -> usize {
    let now = now.unwrap_or_else(now_secs_f64);
    let mut held = 0usize;
    let dir = api_dir(base);
    if let Ok(entries) = fs::read_dir(dir.join("snap")) {
        for entry in entries.flatten() {
            if let Ok(house) = entry.file_name().to_string_lossy().parse::<u32>() {
                let kept = snaps(base, house);
                if let Some(&(newest, _)) = kept.last() {
                    for (first, path) in kept {
                        if newest - first > MED_H * 3600 || now - first as f64 > (KEEP_DAYS * 86400) as f64 {
                            if !discard(&path) {
                                held += 1;
                            }
                        }
                    }
                }
            }
        }
    }
    if let Ok(entries) = fs::read_dir(dir.join("hist")) {
        for entry in entries.flatten() {
            if let Ok(house) = entry.file_name().to_string_lossy().parse::<u32>() {
                for (first, path) in hist_since(base, house, 0) {
                    if now - first as f64 > (KEEP_DAYS * 86400) as f64 && !discard(&path) {
                        held += 1;
                    }
                }
            }
        }
    }
    if let Ok(entries) = fs::read_dir(dir.join("left")) {
        for entry in entries.flatten() {
            let hdir = entry.path();
            if let Ok(files) = fs::read_dir(&hdir) {
                for file in files.flatten() {
                    let name = file.file_name().to_string_lossy().into_owned();
                    if name.len() >= 10
                        && let Some(day) = local_timestamp(&name[..10])
                        && now - day as f64 > ((KEEP_DAYS - 1) * 86400) as f64
                        && !discard(&file.path())
                    {
                        held += 1;
                    }
                }
            }
        }
    }
    if let Ok(entries) = fs::read_dir(&dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            let name = entry.file_name().to_string_lossy().into_owned();
            if !name.starts_with("fetches-") || !name.ends_with(".log") {
                continue;
            }
            if let Ok(text) = fs::read_to_string(&path) {
                let rows: Vec<&str> = text.split_inclusive('\n').collect();
                let live: Vec<&str> = rows
                    .iter()
                    .copied()
                    .filter(|r| {
                        r.split('\t')
                            .next()
                            .and_then(|t| t.parse::<i64>().ok())
                            .is_some_and(|t| now - t as f64 <= (KEEP_DAYS * 86400) as f64)
                    })
                    .collect();
                if live.len() != rows.len() && write_atomic(&path, &live.concat()).is_err() {
                    held += 1;
                }
            }
        }
    }
    held
}

pub(crate) fn fetch_all(base: &Path) -> io::Result<(bool, String)> {
    let Some(cfg) = load_config(base) else {
        return Ok((
            false,
            format!(
                "no client in {}: client_id and client_secret\n",
                base.join("blizzard.toml").display()
            ),
        ));
    };
    let dir = api_dir(base);
    fs::create_dir_all(&dir)?;
    let houses_map: BTreeMap<&str, u32> = cfg.houses()?.into_iter().map(|(h, f)| (f, h)).collect();
    write_atomic(&dir.join("houses.json"), &serde_json::to_string(&houses_map).unwrap())?;
    let mut out = String::new();
    let mut failed = 0usize;
    for (house, faction) in cfg.houses()? {
        match fetch_house(base, &cfg, house) {
            Ok(msg) => {
                out.push_str(&format!("{faction} {msg}\n"));
            }
            Err(e) => {
                out.push_str(&format!("{faction} {house}: {e}\n"));
                failed += 1;
            }
        }
    }
    prune(base, None);
    Ok((failed == 0, out))
}

pub(crate) fn tick_at(base: &Path) -> io::Result<(bool, String)> {
    let Some(cfg) = load_config(base) else {
        return Ok((true, String::new()));
    };
    let dir = api_dir(base);
    fs::create_dir_all(&dir)?;
    let lock = dir.join("tick.lock");
    let created = fs::OpenOptions::new().write(true).create_new(true).open(&lock);
    let _guard = match created {
        Ok(f) => f,
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
            let age = fs::metadata(&lock)
                .and_then(|m| m.modified())
                .ok()
                .and_then(|m| SystemTime::now().duration_since(m).ok())
                .map(|d| d.as_secs_f64())
                .unwrap_or(0.0);
            if age < 1800.0 {
                return Ok((true, String::new()));
            }
            let _ = fs::remove_file(&lock);
            fs::OpenOptions::new().write(true).create_new(true).open(&lock)?
        }
        Err(e) => return Err(e),
    };
    struct Unlock(PathBuf);
    impl Drop for Unlock {
        fn drop(&mut self) {
            let _ = fs::remove_file(&self.0);
        }
    }
    let _unlock = Unlock(lock);

    let now = now_secs_f64();
    let mut due = HashSet::new();
    for (house, _) in cfg.houses()? {
        let hist = fetched(base, house);
        if hist.last().is_none_or(|last| now - last.0 as f64 >= (FETCH_EVERY - 30) as f64) {
            due.insert(house);
        }
    }
    if due.is_empty() {
        return Ok((true, String::new()));
    }
    let houses_map: BTreeMap<&str, u32> = cfg.houses()?.into_iter().map(|(h, f)| (f, h)).collect();
    let _ = write_atomic(&dir.join("houses.json"), &serde_json::to_string(&houses_map).unwrap());
    let mut out = String::new();
    let mut failed = 0usize;
    for (house, faction) in cfg.houses()? {
        if due.contains(&house) {
            match fetch_house(base, &cfg, house) {
                Ok(said) => out.push_str(&format!("{faction} {said}\n")),
                Err(e) => {
                    out.push_str(&format!("{faction} {house}: {e}\n"));
                    failed += 1;
                }
            }
        }
    }
    let held = prune(base, None);
    if held > 0 {
        out.push_str(&format!(
            "prune: {held} expired files still open elsewhere, left for the next tick\n"
        ));
    }
    if let Some((path, count)) = sales_lua(base, &cfg, None)? {
        out.push_str(&format!("tooltips: {count} items in {}\n", path.display()));
    }
    Ok((failed == 0, out))
}

// --- Read-only reports: gone, status, last, test ------------------------------------------------

const LABELS: &[(Option<&str>, &str)] = &[
    (Some("filled"), "filled: bought out of an auction that stayed"),
    (Some("cheap"), "cheap: gone early at or under the cheapest that stayed (buy-consistent; a cancel at the floor looks the same)"),
    (Some("dear"), "dear: gone early above a cheaper one that stayed (a commodity's: cancelled)"),
    (Some("alone"), "alone: gone early with none of it staying to compare"),
    (None, "late, no buyout, or recorded before the split"),
];

pub(crate) fn gone_text(
    base: &Path,
    wanted: &[String],
    house: Option<&str>,
    hours: f64,
    now_override: Option<i64>,
) -> io::Result<String> {
    let house = match house {
        Some(h) => h.to_owned(),
        None => market::default_house(base)?,
    };
    let Some(hid) = market::house_id(base, &house)? else {
        return Err(io::Error::other(format!("no Blizzard house configured for {house}")));
    };
    let now = now_override.unwrap_or_else(now_secs);
    let since = (now as f64 - hours * 3600.0).floor() as i64;
    let census = crate::items::load()?;
    let resolved: Vec<(&String, Option<u32>)> = wanted
        .iter()
        .map(|w| {
            let item = if !w.is_empty() && w.bytes().all(|b| b.is_ascii_digit()) {
                w.parse::<u32>().ok()
            } else {
                census.named(w).into_iter().next()
            };
            (w, item)
        })
        .collect();
    let want_ids: HashSet<u32> = resolved.iter().filter_map(|&(_, id)| id).collect();
    struct GoneHit {
        side: Option<&'static str>,
        units: u64,
        each: u64,
        commodity: Option<bool>,
    }
    let mut by_item: HashMap<u32, Vec<GoneHit>> = HashMap::new();
    for_each_departure(base, hid, since, now_override, |rec| {
        if want_ids.contains(&rec.item) {
            by_item.entry(rec.item).or_default().push(GoneHit {
                side: side_raw(rec.kind, rec.each, rec.cheapest, rec.cheapest_known),
                units: rec.units,
                each: rec.each,
                commodity: rec.commodity,
            });
        }
    });
    let (rates, covered) = demand(base, hid, hours, Some(now));
    let mut out = String::new();
    use std::fmt::Write as _;
    let _ = writeln!(
        out,
        "{house} ({hid}): the last {hours} h; a day = over the {covered:.1} h of snapshot pairs spanning under {} h (`demand`); the units below are of every pair",
        least_band("LONG") / 3600
    );
    for (w, item) in resolved {
        let Some(item) = item else {
            let _ = writeln!(out, "== {w}: no item by that name");
            continue;
        };
        let mine = by_item.get(&item).map(Vec::as_slice).unwrap_or(&[]);
        let commodity = mine.iter().find_map(|r| r.commodity);
        let comm_suffix = match commodity {
            Some(true) => ", a commodity",
            Some(false) => ", not a commodity (bought by pick)",
            None => "",
        };
        let name = census
            .name(item)
            .map(str::to_owned)
            .unwrap_or_else(|| item.to_string());
        let _ = writeln!(out, "== {name} ({item}){comm_suffix}");
        if mine.is_empty() {
            let _ = writeln!(out, "   nothing left");
            continue;
        }
        if let Some(r) = rates.get(&item)
            && covered > 0.0
        {
            let side_parts: Vec<String> = SIDES
                .iter()
                .map(|&s| format!("{s} {:.0}", r.side_units(s) as f64 / covered * 24.0))
                .collect();
            let mean_s = r
                .bc_mean_copper
                .map(|v| market::money(v as f64))
                .unwrap_or_else(|| "-".into());
            let med_s = r
                .bc_median_copper
                .map(|v| market::money(v as f64))
                .unwrap_or_else(|| "-".into());
            let _ = writeln!(
                out,
                "   a day: {}; filled and cheap, each: mean {mean_s}, median {med_s}",
                side_parts.join(", ")
            );
        }
        for &(key, label) in LABELS {
            let mut by_price: BTreeMap<u64, u64> = BTreeMap::new();
            let mut total_units = 0u64;
            let mut count_aucs = 0usize;
            for x in mine {
                if x.side == key {
                    count_aucs += 1;
                    total_units += x.units;
                    *by_price.entry(x.each).or_insert(0) += x.units;
                }
            }
            if count_aucs == 0 {
                continue;
            }
            let prices: Vec<String> = by_price
                .iter()
                .take(12)
                .map(|(&p, &n)| format!("{} x{n}", market::money(p as f64)))
                .collect();
            let _ = writeln!(
                out,
                "   {label}: {total_units} units in {count_aucs} auctions; each x units: {}",
                prices.join(", ")
            );
        }
    }
    Ok(out)
}

pub(crate) fn status_text(base: &Path) -> io::Result<String> {
    let Some(cfg) = load_config(base) else {
        return Ok("client: none (the setup window's Auction data)\n".into());
    };
    let mut out = format!("client: set; region {}, ruleset {}\n", cfg.region, cfg.ruleset);
    for (house, faction) in cfg.houses()? {
        let f = fetched(base, house);
        let mut changes = Vec::new();
        for (i, (t, h, _)) in f.iter().enumerate() {
            if i == 0 || f[i - 1].1 != *h {
                changes.push(*t);
            }
        }
        let kept = snaps(base, house);
        let last_s = f.last().map(|(t, _, _)| local_md_hm(*t)).unwrap_or_else(|| "never".into());
        use std::fmt::Write as _;
        let _ = writeln!(
            out,
            "{faction} {house}: {} fetches, {} with new content, last {last_s}; {} snapshots kept",
            f.len(),
            changes.len(),
            kept.len()
        );
        if changes.len() > 1 {
            let gaps: Vec<String> = changes
                .windows(2)
                .map(|w| format!("{:.0}", (w[1] - w[0]) as f64 / 60.0))
                .collect();
            let tail_gaps = &gaps[gaps.len().saturating_sub(12)..];
            let _ = writeln!(out, "   minutes between new content: {}", tail_gaps.join(" "));
            let mins: Vec<String> = changes[changes.len().saturating_sub(12)..]
                .iter()
                .map(|&t| local_min(t))
                .collect();
            let _ = writeln!(out, "   new content first seen at minute: {}", mins.join(" "));
        }
    }
    Ok(out)
}

pub(crate) fn last_text(base: &Path, now: Option<f64>) -> String {
    let Some(cfg) = load_config(base) else {
        return "no client set (the setup window's Auction data)".into();
    };
    let Ok(houses) = cfg.houses() else {
        return "no client set (the setup window's Auction data)".into();
    };
    let now = now.unwrap_or_else(now_secs_f64);
    let mut ages = Vec::new();
    for (house, faction) in houses {
        let f = fetched(base, house);
        if let Some(last) = f.last() {
            ages.push(format!("{faction} {:.0} min ago", (now - last.0 as f64) / 60.0));
        } else {
            ages.push(format!("{faction} never"));
        }
    }
    ages.join(", ")
}

fn comma_int(n: u64) -> String {
    let s = n.to_string();
    let mut out = String::with_capacity(s.len() + s.len() / 3);
    for (i, ch) in s.chars().enumerate() {
        if i > 0 && (s.len() - i) % 3 == 0 {
            out.push(',');
        }
        out.push(ch);
    }
    out
}

pub(crate) fn test_connection(base: &Path) -> io::Result<(bool, String)> {
    let Some(cfg) = load_config(base) else {
        return Ok((
            false,
            format!(
                "Not set: {} needs the client ID and secret, the region and the ruleset.\n",
                base.join("blizzard.toml").display()
            ),
        ));
    };
    let played = market::faction(base);
    let target = played.as_deref().unwrap_or("Neutral");
    let (house, faction) = cfg
        .houses()?
        .into_iter()
        .find(|&(_, f)| f == target)
        .ok_or_else(|| io::Error::other(format!("unknown faction {target}")))?;
    match fetch_snapshot(base, &cfg, house) {
        Ok((rows, _)) => {
            let unique_items: HashSet<u32> = rows.iter().map(|r| r.item).collect();
            let total_units: u64 = rows.iter().map(|r| r.units).sum();
            let note = if played.is_some() {
                ""
            } else {
                " (The game has not said your faction yet, so this was the neutral house.)"
            };
            Ok((
                true,
                format!(
                    "Works: the {faction} house ({house}) of ruleset {} in {} has {} auctions of {} items, {} units.{note}\n",
                    cfg.ruleset,
                    cfg.region.to_uppercase(),
                    comma_int(rows.len() as u64),
                    comma_int(unique_items.len() as u64),
                    comma_int(total_units),
                ),
            ))
        }
        Err(HttpError::Status { url, code, .. }) => {
            let msg = if url.starts_with("https://oauth.") {
                format!("Blizzard refused the client ID and secret ({code}): check them at develop.battle.net.\n")
            } else if code == 404 {
                format!("Blizzard has no house {house} for region {} and ruleset {} (404).\n", cfg.region, cfg.ruleset)
            } else {
                format!("Blizzard answered {code}.\n")
            };
            Ok((false, msg))
        }
        Err(HttpError::Transport(reason)) => Ok((false, format!("Could not reach Blizzard: {reason}.\n"))),
    }
}

// --- Watcher & Doctor integration (replaces Python subprocesses) --------------------------------

pub fn start() {
    thread::spawn(|| loop {
        if wow_companion_settings::blizzard::is_set() {
            match crate::items::gamedata::home_dir().and_then(|base| tick_at(&base)) {
                Ok((true, _)) => {}
                Ok((false, text)) => {
                    for line in text.lines() {
                        crate::logfile::failed(&format!("auctions: {line}"));
                    }
                }
                Err(err) => crate::logfile::failed(&format!("auctions: {err}")),
            }
        }
        thread::sleep(TICK);
    });
}

/// When each house was last fetched (`wow-companion auctions last`), for doctor.
pub fn last() -> String {
    match crate::items::gamedata::home_dir() {
        Ok(base) => last_text(&base, None),
        Err(err) => format!("auctions: {err}"),
    }
}

// --- CLI dispatch (`wow-companion auctions ...`) ------------------------------------------------

pub(crate) fn run_gone_args(base: &Path, args: &[String]) -> io::Result<String> {
    let mut wanted = Vec::new();
    let mut house: Option<String> = None;
    let mut hours: f64 = 24.0;
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--house" => {
                i += 1;
                house = args.get(i).cloned();
            }
            "--hours" => {
                i += 1;
                hours = args
                    .get(i)
                    .and_then(|s| s.parse::<f64>().ok())
                    .ok_or_else(|| io::Error::other("--hours expects a number"))?;
            }
            other => wanted.push(other.to_owned()),
        }
        i += 1;
    }
    gone_text(base, &wanted, house.as_deref(), hours, market::as_of_env())
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let base = crate::items::gamedata::home_dir()?;
    let now_override = market::as_of_env();
    match args.first().map(String::as_str) {
        Some("fetch") => {
            let (ok, text) = fetch_all(&base)?;
            print!("{text}");
            if !ok {
                return Err(io::Error::other("auction fetch failed"));
            }
            Ok(())
        }
        Some("test") => {
            let (ok, text) = test_connection(&base)?;
            print!("{text}");
            if !ok {
                return Err(io::Error::other("auction test failed"));
            }
            Ok(())
        }
        Some("tick") => {
            let (ok, text) = tick_at(&base)?;
            print!("{text}");
            if !ok {
                return Err(io::Error::other("auction tick failed"));
            }
            Ok(())
        }
        Some("status") => {
            print!("{}", status_text(&base)?);
            Ok(())
        }
        Some("last") => {
            println!("{}", last_text(&base, now_override.map(|t| t as f64)));
            Ok(())
        }
        Some("gone") if args.len() > 1 => {
            print!("{}", run_gone_args(&base, args)?);
            Ok(())
        }
        _ => Err(io::Error::other(
            "usage: wow-companion auctions <fetch | tick | gone <id|name>... [--house H] [--hours N] | status | last | test>",
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(id: u64, item: u32, bonuses: &str, units: u64, each: u64, band: &str) -> SnapRow {
        SnapRow { id, item, bonuses: bonuses.into(), units, each, band: band.into() }
    }

    #[test]
    fn derive_splits_early_late_relisted_and_filled() {
        let a = vec![
            row(1, 100, "", 10, 500, "LONG"),      // partially filled -> 4 lost
            row(2, 100, "", 5, 500, "LONG"),       // gone early, cheap (<= 500)
            row(3, 100, "", 5, 700, "LONG"),       // gone early, dear (> 500)
            row(4, 100, "", 5, 600, "MEDIUM"),     // gone late (1800 <= 3600)
            row(5, 100, "", 2, 550, "LONG"),       // relisted (new id 9 has same item/bonuses/units/each)
            row(6, 200, "", 1, 900, "VERY_LONG"),  // gone early, alone (no 200 stayed)
        ];
        let b = vec![
            row(1, 100, "", 6, 500, "LONG"),
            row(9, 100, "", 2, 550, "LONG"),
        ];
        let comm = BTreeSet::from([100u32]);
        let deps = derive(&a, &b, Some(3600), &comm);
        assert_eq!(deps.len(), 6);
        assert_eq!(deps[0].kind, "filled");
        assert_eq!(deps[0].row.units, 4);
        assert_eq!(side(&deps[0]), Some("filled"));
        assert_eq!(deps[1].kind, "early");
        assert_eq!(side(&deps[1]), Some("cheap"));
        assert_eq!(side(&deps[2]), Some("dear"));
        assert_eq!(deps[3].kind, "late");
        assert_eq!(side(&deps[3]), None);
        assert!(deps[4].relisted);
        assert_eq!(side(&deps[5]), Some("alone"));
        assert_eq!(deps[5].commodity, Some(false));
    }

    #[test]
    fn digest_is_order_independent_and_matches_sha256() {
        let r1 = vec![row(2, 10, "", 1, 100, "LONG"), row(1, 10, "", 1, 100, "LONG")];
        let r2 = vec![row(1, 10, "", 1, 100, "LONG"), row(2, 10, "", 1, 100, "LONG")];
        let c = BTreeSet::from([10u32]);
        assert_eq!(digest(&r1, &c), digest(&r2, &c));
        assert_eq!(sha256_hex(b""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    }

    #[test]
    fn demand_and_clearing_separate_fills_from_early_departures() {
        let tmp = std::env::temp_dir().join(format!("wc-auctions-dem-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).unwrap();

        let a = vec![
            row(1, 7, "", 5, 100, "VERY_LONG"),
            row(2, 7, "", 4, 90, "VERY_LONG"),
            row(3, 7, "", 6, 150, "VERY_LONG"),
            row(4, 8, "", 1, 500, "VERY_LONG"),
            row(5, 8, "", 1, 400, "VERY_LONG"),
            row(6, 9, "", 2, 10, "VERY_LONG"),
        ];
        let b = vec![row(1, 7, "", 3, 100, "VERY_LONG"), row(5, 8, "", 1, 400, "VERY_LONG")];
        let now = 1_800_000_000i64;
        let comm = BTreeSet::from([7u32, 9u32]);
        record_left(&tmp, 114, now - 3600, now - 60, Some(3600), &derive(&a, &b, Some(3600), &comm)).unwrap();
        // Long span (>= 7200s): excluded from demand pair coverage, fills still count for clearing.
        record_left(&tmp, 114, now - 20000, now - 10000, Some(9000), &derive(&a, &b, Some(9000), &comm)).unwrap();
        // Pre-split 11-column line (no cheapest column): ignored by side()
        let day_path = api_dir(&tmp).join("left").join("114").join(format!("{}.tsv", local_ymd(now - 60)));
        let mut f = fs::OpenOptions::new().append(true).open(&day_path).unwrap();
        writeln!(f, "{}\t{}\t3600\tearly\t0\t11\t7\t\t3\t80\tVERY_LONG", now - 3600, now - 60).unwrap();

        let (got, covered) = demand(&tmp, 114, 24.0, Some(now));
        let c7 = &got[&7];
        assert_eq!((c7.filled, c7.cheap, c7.dear, c7.alone), (2, 4, 6, 0));
        assert_eq!(c7.clearing_copper, Some(100.0));
        assert_eq!((c7.bc_mean_copper, c7.bc_median_copper), (Some(93), Some(90)));
        assert_eq!((got[&8].dear, got[&8].bc_mean_copper, got[&9].alone), (1, None, 2));
        assert!(got[&8].clearing_copper.is_none() && got[&9].clearing_copper.is_none());
        let row7 = demand_row(Some(c7), covered);
        assert_eq!(row7.filled_day, Some(py_round_1(2.0 / covered * 24.0)));
        assert_eq!(row7.bc_median_copper, Some(90));
        assert!((covered - (3600.0 - 60.0) / 3600.0).abs() < 0.01);

        let cfg = BlizzardConfig {
            client_id: "id".into(),
            client_secret: "sec".into(),
            region: "us".into(),
            ruleset: "2".into(),
        };
        let (lua, count) = demand_lua(&tmp, &cfg, now).unwrap();
        assert_eq!(count, 1);
        assert!(lua.contains("clearing=100.0"), "{lua}");
        assert!(lua.contains("units=6"), "{lua}");

        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn shifted_bands_rule_matches_derive_across_lags_and_gaps() {
        let bands = ["SHORT", "MEDIUM", "LONG", "VERY_LONG"];
        let lags = [None, Some(0), Some(60), Some(900), Some(1800), Some(7000), Some(50000)];
        let gaps = [60, 1799, 1800, 3600, 6300, 7200, 9000, 42300, 43200, 90000];
        let comm = BTreeSet::from([1u32]);
        for &lag in &lags {
            for &gap in &gaps {
                for &band in &bands {
                    let shifted = match lag {
                        Some(l) => (least_band(band) - l).max(0),
                        None => 0,
                    };
                    let scans_rule = shifted > gap;
                    let span = lag.map(|l| gap + l);
                    let derive_rule = derive(&[row(1, 1, "", 1, 1, band)], &[], span, &comm)[0].kind == "early";
                    assert_eq!(scans_rule, derive_rule, "lag={lag:?} gap={gap} band={band}");
                }
            }
        }
    }

    #[test]
    fn prune_keeps_med_h_and_drops_expired_snapshots() {
        let tmp = std::env::temp_dir().join(format!("wc-auctions-prune-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).unwrap();
        let now = now_secs();
        let newest = now - 3 * 86400;
        let med_h = crate::market::MED_H;
        let keep_a = newest;
        let keep_b = newest - med_h * 3600;
        let drop_c = newest - med_h * 3600 - 1;
        for t in [keep_a, keep_b, drop_c] {
            keep_snap(&tmp, 117, t, t - 900, &[row(1, 100, "", 1, 1, "LONG")]).unwrap();
        }
        keep_snap(&tmp, 111, now - 31 * 86400, 0, &[row(1, 100, "", 1, 1, "LONG")]).unwrap();
        assert_eq!(prune(&tmp, Some(now as f64)), 0);
        let kept_117: Vec<i64> = snaps(&tmp, 117).into_iter().map(|(t, _)| t).collect();
        assert_eq!(kept_117, vec![keep_b, keep_a]);
        assert!(snaps(&tmp, 111).is_empty());
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn catalogue_round_trips_through_the_market_reader() -> mlua::Result<()> {
        let addon = std::env::temp_dir().join(format!("wc-catalogue-{}", std::process::id()));
        for file in ["WowCompanion_Market/Stats.lua", "WowCompanion_Market/Market.lua", "WowCompanion_Counter/AuctionBuy.lua"] {
            fs::create_dir_all(addon.join(file).parent().unwrap()).unwrap();
            fs::copy(Path::new(env!("CARGO_MANIFEST_DIR")).join("addon").join(file), addon.join(file)).unwrap();
        }
        let mut payload = ApiHousePayload {
            faction: "Horde".into(),
            scan_items: BTreeMap::from([(2318, "5,600,0".into()), (4234, "12,4200,0".into())]),
            hist_times: vec![],
            hist_items: BTreeMap::new(),
        };
        let build = |p: &ApiHousePayload, dir: &Path| build_catalogue_lua(std::slice::from_ref(p), &HashMap::new(), dir).unwrap();
        assert!(build(&payload, &addon.join("absent")).is_empty());
        let lua = mlua::Lua::new();
        lua.globals().set("decode", lua.create_function(|_, s: String| market::decode_market_page(&s).map_err(mlua::Error::external))?)?;
        lua.load(r#"
            local function noop() end
            WC={House={},Saved=noop,KeptEvents=noop,Kept=function() return {} end}
            Enum={CompressionMethod={Zlib=1}}
            C_EncodingUtil={DecodeBase64=function(v) return v end,DecompressString=decode}
            WowCompanionMarketDB={history={Horde={times={100,200},items={
                [2318]="100,701,,0,0,0;200,702,701:2,3,4,100"}}}}
            a={at=300,scan={taken=300,items={[2318]="5,600,0",[4234]="12,4200,0"}}}
            WowCompanionMarketAPI={houses={Horde=a}}
        "#).exec()?;
        lua.load(build(&payload, &addon)).exec()?;
        for file in ["Stats.lua", "Market.lua"] {
            lua.load(addon.join("WowCompanion_Market").join(file)).exec()?;
        }
        lua.load(r#"
            local M=WC.Market
            local seed=assert(M.CatalogueSeed("Horde", a.scan))
            assert(not M.CatalogueSeed("Horde", {taken=300,items=a.scan.items}))
            local n=0 for _ in pairs(seed.orders) do n=n+1 end
            assert(n==6 and #seed.blocks==1 and seed.orders.cheap[1]==2318)
            assert(decode(seed.blocks[1])=="2318\t5\t120\n4234\t12\t350")
            local rows=M.CatalogueBlock("Horde",seed.blocks[1])
            local view=M.CatalogueView("Horde")
            local warm=view.evidence[2318]
            assert(rows[1].verified and rows[1].normal==701 and M.Evidence("Horde",2318)==warm)
            view.evidence[2318]=nil
            local fresh=M.Evidence("Horde",2318)
            for _,k in ipairs({"days","normal","sold","gone","perDay"}) do assert(warm[k]==fresh[k]) end
            seed.format="stale"
            assert(not M.CatalogueSeed("Horde",a.scan))
        "#).exec()?;
        payload.scan_items = (10000..14500).map(|i| (i, format!("1,{i},0"))).collect();
        lua.load(build(&payload, &addon)).exec()?;
        lua.load(r#"
            local n=0
            assert(#a.catalogue.blocks>1)
            for _,block in ipairs(a.catalogue.blocks) do
                for _ in decode(block):gmatch("[^\n]+") do n=n+1 end
            end
            assert(n==4500)
        "#).exec()?;
        fs::remove_dir_all(addon).unwrap();
        Ok(())
    }

    #[test]
    fn api_lua_writes_reads_and_history_counts() {
        let tmp = std::env::temp_dir().join(format!("wc-auctions-api-{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).unwrap();
        fs::write(tmp.join("character.txt"), "faction: Horde\n").unwrap();
        let cfg = BlizzardConfig {
            client_id: "id".into(),
            client_secret: "sec".into(),
            region: "us".into(),
            ruleset: "2".into(),
        };
        let t0 = 1_796_000_000i64;
        for k in 0..5 {
            let first = t0 + k * 3600;
            let before = if k > 0 { first - 900 } else { 0 };
            let rows = vec![
                row(1, 100, "", 10, 100, "VERY_LONG"),
                row(1000 + k as u64, 100, "", 3 + k as u64, 100, "LONG"),
                row(5000, 200, "1:2", 1, 900, "VERY_LONG"),
            ];
            keep_snap(&tmp, 114, first, before, &rows).unwrap();
        }
        let now = t0 + 4 * 3600 + 600;
        let (lua, payloads) = api_lua_with_payload(&tmp, &cfg, now, &HashMap::new()).unwrap();
        assert_eq!(payloads.len(), 1);
        assert_eq!(payloads[0].faction, "Horde");
        assert!(lua.contains("WowCompanionMarketAPI = { at = "));
        assert_eq!(lua.matches("] = 2").count(), 4);
        let _ = fs::remove_dir_all(&tmp);
    }
}
