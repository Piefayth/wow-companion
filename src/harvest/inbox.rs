//! The public inbox accepts only the selected installation's closed chunks.
//! Administrative reads use separate B2 credentials and never modify remote data.
use flate2::{Compression, read::GzDecoder, write::GzEncoder};
use ring::hmac;
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, HashSet},
    fs,
    io::{self, Read, Write},
    path::{Path, PathBuf},
    time::Duration,
};
use time::{OffsetDateTime, macros::format_description};
use wow_companion_settings::{self as settings, Settings};

fn client() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .timeout(Duration::from_secs(30))
        .redirects(0)
        .build()
}

fn destination(cfg: &Settings) -> &str {
    cfg.get("url")
        .map(|s| s.trim().trim_end_matches('/'))
        .filter(|s| !s.is_empty())
        .unwrap_or(settings::harvest::DEFAULT_URL)
}

fn success(result: Result<ureq::Response, ureq::Error>) -> io::Result<ureq::Response> {
    let response = match result {
        Err(ureq::Error::Status(401, _)) => {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "inbox authorization failed",
            ));
        }
        other => other.map_err(io::Error::other)?,
    };
    if !(200..300).contains(&response.status()) {
        return Err(io::Error::other(format!("HTTP {}", response.status())));
    }
    Ok(response)
}

pub(crate) fn upload() -> io::Result<()> {
    let http = client();
    let n = send_pending(&settings::made_dir()?, |url, token, body| {
        success(
            http.put(url)
                .set("Authorization", &format!("Bearer {token}"))
                .set("Content-Type", "application/gzip")
                .set("Content-Encoding", "gzip")
                .send_bytes(body),
        )?;
        Ok(())
    })?;
    if n > 0 {
        println!("Harvest uploaded {n} chunks");
    }
    Ok(())
}

fn send_pending(base: &Path, mut send: impl FnMut(&str, &str, &[u8]) -> io::Result<()>) -> io::Result<usize> {
    let read = || Settings::read_in(base, "harvest.toml");
    let cfg = read()?;
    let token = cfg.get("token").unwrap_or("").trim();
    let id = cfg.get("install").unwrap_or("");
    if token.is_empty() || id.is_empty() || !id.bytes().all(|c| c.is_ascii_alphanumeric()) {
        return Ok(0);
    }
    let store = base.join("harvest");
    let dir = store.join(id);
    if !dir.try_exists()? || !dir.symlink_metadata()?.is_dir() {
        return Ok(0);
    }
    let lock = fs::File::options()
        .create(true)
        .truncate(false)
        .write(true)
        .open(store.join("upload.lock"))?;
    lock.try_lock()?;
    let ledger = store.join("uploaded.txt");
    let history = if ledger.try_exists()? {
        fs::read_to_string(&ledger)?
    } else {
        String::new()
    };
    let done: HashSet<_> = history.lines().map(str::trim).collect();
    let mut chunks = Vec::new();
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let name = entry.file_name();
        let Some(n) = name.to_str().and_then(|s| s.strip_suffix(".txt")) else {
            continue;
        };
        if entry.file_type()?.is_file()
            && !n.is_empty()
            && n.bytes().all(|b| b.is_ascii_digit())
            && !done.contains(format!("{id}/{n}").as_str())
        {
            chunks.push((n.to_owned(), entry.path()));
        }
    }
    chunks.sort();
    let mut count = 0;
    let mut failure = None;
    for (n, path) in chunks {
        let mut gzip = GzEncoder::new(Vec::new(), Compression::default());
        if io::copy(&mut fs::File::open(path)?, &mut gzip)? == 0 {
            continue;
        }
        let bytes = gzip.finish()?;
        if read()? != cfg {
            break;
        }
        if let Err(e) = send(&format!("{}/chunks/{id}/{n}", destination(&cfg)), token, &bytes) {
            if e.kind() == io::ErrorKind::PermissionDenied {
                return Err(e);
            }
            failure = Some(e);
            continue;
        }
        writeln!(fs::File::options().create(true).append(true).open(&ledger)?, "{id}/{n}")?;
        count += 1;
    }
    failure.map_or(Ok(count), Err)
}

pub(crate) fn feedback(args: &[String]) -> io::Result<()> {
    if settings::made_dir()?.join("harvest-b2.env").try_exists()? {
        return Err(io::Error::other("feedback disabled on the developer's machine"));
    }
    let [kind, title, rest @ ..] = args else {
        return Err(io::Error::other("expected kind and title"));
    };
    if !matches!(kind.as_str(), "bug" | "suggestion" | "other") {
        return Err(io::Error::other("invalid report kind"));
    }
    let cfg = settings::harvest::read()?;
    let token = cfg
        .get("token")
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| io::Error::other("no sharing token configured"))?;
    let body = match rest {
        [] => io::read_to_string(io::stdin())?,
        [opt, body] if opt == "--body" => body.clone(),
        [opt, path] if opt == "--file" => fs::read_to_string(path)?,
        _ => return Err(io::Error::other("expected --body TEXT or --file PATH")),
    };
    let body = body.trim();
    if body.is_empty() {
        return Err(io::Error::other("empty report"));
    }
    let at = OffsetDateTime::now_utc()
        .format(format_description!("[year]-[month]-[day] [hour]:[minute]:[second]Z"))
        .map_err(io::Error::other)?;
    let report = format!("# [{kind}] {}\n\nSubmitted: {at}\n\n{body}\n", title.trim());
    if report.len() > 256 * 1024 {
        return Err(io::Error::other("report exceeds 256 KiB"));
    }
    let response = success(
        client()
            .post(&format!("{}/feedback/{kind}", destination(&cfg)))
            .set("Authorization", &format!("Bearer {token}"))
            .set("Content-Type", "text/markdown; charset=utf-8")
            .send_bytes(report.as_bytes()),
    )?;
    let info: serde_json::Value = serde_json::from_reader(response.into_reader())?;
    println!(
        "Sent {kind} report: {} ({} bytes)",
        info["key"].as_str().unwrap_or("ok"),
        report.len()
    );
    Ok(())
}

fn encode(s: &str) -> String {
    s.bytes()
        .map(|b| {
            if b.is_ascii_alphanumeric() || b"-_.~/".contains(&b) {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect()
}

struct Bucket {
    http: ureq::Agent,
    host: String,
    region: String,
    key: String,
    secret: String,
}

impl Bucket {
    fn open(path: &Path) -> io::Result<Self> {
        let text = fs::read_to_string(path)?;
        let vars: BTreeMap<_, _> = text
            .lines()
            .filter_map(|line| line.split_once('='))
            .map(|(k, v)| (k.trim(), v.trim()))
            .collect();
        let get = |k| {
            vars.get(k)
                .copied()
                .filter(|v| !v.is_empty())
                .ok_or_else(|| io::Error::other(format!("missing {k}")))
        };
        let endpoint = get("B2_ENDPOINT")?;
        Ok(Self {
            http: client(),
            host: format!("{}.{endpoint}", get("B2_BUCKET")?),
            region: endpoint
                .split('.')
                .nth(1)
                .ok_or_else(|| io::Error::other("invalid B2 endpoint"))?
                .into(),
            key: get("B2_KEY_ID")?.into(),
            secret: get("B2_APP_KEY")?.into(),
        })
    }

    fn get(&self, key: &str, query: &str) -> io::Result<impl Read> {
        let stamp = OffsetDateTime::now_utc()
            .format(format_description!("[year][month][day]T[hour][minute][second]Z"))
            .map_err(io::Error::other)?;
        let date = &stamp[..8];
        let host = &self.host;
        let path = format!("/{}", encode(key));
        let hash = format!("{:x}", Sha256::digest([]));
        let headers = "host;x-amz-content-sha256;x-amz-date";
        let request = format!(
            "GET\n{path}\n{query}\nhost:{host}\nx-amz-content-sha256:{hash}\nx-amz-date:{stamp}\n\n{headers}\n{hash}"
        );
        let scope = format!("{date}/{}/s3/aws4_request", self.region);
        let signed = format!("AWS4-HMAC-SHA256\n{stamp}\n{scope}\n{:x}", Sha256::digest(request));
        let mut mac = format!("AWS4{}", self.secret).into_bytes();
        for part in [date, &self.region, "s3", "aws4_request", &signed] {
            mac = hmac::sign(&hmac::Key::new(hmac::HMAC_SHA256, &mac), part.as_bytes())
                .as_ref()
                .to_vec();
        }
        let signature: String = mac.iter().map(|b| format!("{b:02x}")).collect();
        let auth = format!(
            "AWS4-HMAC-SHA256 Credential={}/{scope}, SignedHeaders={headers}, Signature={signature}",
            self.key
        );
        let mut url = format!("https://{host}{path}");
        if !query.is_empty() {
            url.push('?');
            url.push_str(query)
        }
        Ok(success(
            self.http
                .get(&url)
                .set("x-amz-content-sha256", &hash)
                .set("x-amz-date", &stamp)
                .set("Authorization", &auth)
                .call(),
        )?
        .into_reader())
    }
}

fn page(input: impl Read) -> io::Result<(Vec<String>, Option<String>)> {
    use xml::reader::XmlEvent;
    let (mut keys, mut token, mut truncated) = (Vec::new(), String::new(), false);
    let mut value = String::new();
    for event in xml::EventReader::new(input) {
        match event.map_err(io::Error::other)? {
            XmlEvent::StartElement { .. } => value.clear(),
            XmlEvent::Characters(text) | XmlEvent::CData(text) => value.push_str(&text),
            XmlEvent::EndElement { name } => match name.local_name.as_str() {
                "Key" => keys.push(std::mem::take(&mut value)),
                "NextContinuationToken" => token = std::mem::take(&mut value),
                "IsTruncated" => truncated = value == "true",
                _ => {}
            },
            _ => {}
        }
    }
    if truncated && token.is_empty() {
        return Err(io::Error::other("incomplete B2 listing"));
    }
    Ok((keys, truncated.then_some(token)))
}

fn output(dest: &Path, key: &str) -> io::Result<PathBuf> {
    let mut out = dest.to_owned();
    for part in key.strip_suffix(".gz").unwrap_or(key).split('/') {
        if part.is_empty() || part.ends_with(['.', ' ']) || part.contains(['\\', ':', '\0']) {
            return Err(io::Error::other("invalid inbox path"));
        }
        out.push(part);
        match out.symlink_metadata() {
            Ok(m) if m.is_symlink() => return Err(io::Error::other("inbox path contains a symlink")),
            Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
            _ => {}
        }
    }
    Ok(out)
}

pub(crate) fn pull(args: &[String]) -> io::Result<()> {
    crate::conversation::Mode::Dev.require(&Settings::read()?)?;
    let base = settings::made_dir()?;
    let mut env = base.join("harvest-b2.env");
    let mut dest = base.join("harvest-inbox");
    for pair in args.chunks(2) {
        match pair {
            [k, v] if k == "--dest" => dest = v.into(),
            [k, v] if k == "--env" => env = v.into(),
            _ => return Err(io::Error::other("expected --dest DIR or --env FILE")),
        }
    }
    let bucket = Bucket::open(&env)?;
    let mut query = "list-type=2".to_owned();
    let (mut total, mut fetched) = (0, 0);
    loop {
        let (keys, next) = page(bucket.get("", &query)?)?;
        for key in keys {
            total += 1;
            let path = output(&dest, &key)?;
            if path.try_exists()? {
                continue;
            }
            let data = bucket.get(&key, "")?;
            let bytes = if key.ends_with(".gz") {
                io_bytes(GzDecoder::new(data))?
            } else {
                io_bytes(data)?
            };
            fs::create_dir_all(path.parent().unwrap())?;
            settings::replace_file(&path, bytes)?;
            fetched += 1;
        }
        let Some(token) = next else { break };
        query = format!("continuation-token={}&list-type=2", encode(&token).replace('/', "%2F"));
    }
    println!(
        "{total} remote, {fetched} downloaded, {} already local -> {}",
        total - fetched,
        dest.display()
    );
    Ok(())
}

fn io_bytes(mut input: impl Read) -> io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    input.read_to_end(&mut bytes)?;
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn selected_install_only_and_revocation_before_every_send() -> io::Result<()> {
        let tmp = tempfile::tempdir()?;
        let base = tmp.path();
        for id in ["A", "B"] {
            let dir = base.join("harvest").join(id);
            fs::create_dir_all(&dir)?;
            for name in ["1.txt", "2.txt", "other.txt"] {
                fs::write(dir.join(name), b"example")?;
            }
        }
        let config = base.join("harvest.toml");
        let never = |_: &str, _: &str, _: &[u8]| panic!("unexpected upload");
        assert_eq!(send_pending(base, never)?, 0);
        fs::write(&config, "install = \"B\"\ntoken = \"test\"\n")?;
        assert_eq!(
            send_pending(base, |url, token, body| {
                assert!(url.ends_with("/chunks/B/1"));
                assert_eq!(token, "test");
                assert_eq!(io_bytes(GzDecoder::new(body))?, b"example");
                fs::write(&config, "")
            })?,
            1
        );
        assert_eq!(send_pending(base, never)?, 0);
        assert_eq!(fs::read_to_string(base.join("harvest/uploaded.txt"))?.trim(), "B/1");
        Ok(())
    }

    #[test]
    fn listing_preserves_keys_and_confines_downloads() {
        let (keys,next) = page(br#"<ListBucketResult xmlns="urn:s3"><Contents><Key>a/B/7.txt.gz</Key></Contents><IsTruncated>true</IsTruncated><NextContinuationToken>a+b/c=</NextContinuationToken></ListBucketResult>"#.as_slice()).unwrap();
        assert_eq!(next.unwrap(), "a+b/c=");
        let root = tempfile::tempdir().unwrap();
        assert_eq!(output(root.path(), &keys[0]).unwrap(), root.path().join("a/B/7.txt"));
        for bad in ["../abc", "/a", "a/..", "C:/x", "a\\x"] {
            assert!(output(root.path(), bad).is_err());
        }
    }
}
