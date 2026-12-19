use crate::{
    context::Account,
    savedvars::{self, LUA51_CONST_LIMIT, Lua},
    strip,
    wire::Ask,
};
use serde_json::{Value as V, json};
use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
};
use wow_companion_settings::Settings;

fn saves() -> io::Result<Option<PathBuf>> {
    let settings = Settings::read()?;
    let Some(addons) = settings.get("addons") else {
        return Ok(None);
    };
    Ok(Account::link(Path::new(addons))?.map(|(account, _)| account.0.join("SavedVariables")))
}

fn mib(size: u64) -> f64 {
    (size as f64 * 100. / 1048576.).round() / 100.
}

fn largest(text: &str) -> Result<Vec<V>, String> {
    type Sizes = BTreeMap<String, (usize, usize)>;
    fn measure<'a>(
        start: &'a str,
        path: &str,
        depth: u8,
        sizes: &mut Sizes,
    ) -> Result<&'a str, String> {
        let end = if depth == 4 || !start.starts_with('{') {
            savedvars::skip_value(start)?
        } else {
            let mut index = 0;
            savedvars::table(start, &mut |key, value| {
                if !value.starts_with('{') {
                    return savedvars::skip_value(value);
                }
                let key = key.map_or_else(
                    || {
                        index += 1;
                        index.to_string()
                    },
                    |k| k.text(),
                );
                measure(value, &format!("{path}/{key}"), depth + 1, sizes)
            })?
        };
        let bytes = start.len() - end.len();
        sizes.insert(path.to_owned(), (bytes, start[..bytes].lines().count()));
        Ok(end)
    }
    let mut sizes = Sizes::new();
    savedvars::assignments(text, |name, value| measure(value, name, 1, &mut sizes))?;
    let mut sizes: Vec<_> = sizes.into_iter().collect();
    sizes.sort_by_key(|(_, size)| std::cmp::Reverse(*size));
    Ok(sizes
        .into_iter()
        .take(5)
        .map(|(path, (bytes, lines))| json!({"path":path,"lines":lines,"mib":mib(bytes as u64)}))
        .collect())
}

fn diagnostics(name: &str, text: &str, diag: &mut V) -> Result<(), String> {
    let (report, key) = match name {
        "Harvest_Checklist.lua" => {
            let mut fields =
                json!({"checkpointError":null,"checkpointCut":null,"checkpointFormat":null});
            savedvars::assignments(text, |global, v| {
                if global != "HarvestChecklistDB" {
                    return savedvars::skip_value(v);
                }
                savedvars::table(v, &mut |k, v| match k.as_ref().map(Lua::text).as_deref() {
                    Some("checkpointError") => {
                        let (err, end) = Lua::parse(v)?;
                        fields["checkpointError"] = json!(err.text());
                        Ok(end)
                    }
                    Some("checkpoint") if v.starts_with('{') => savedvars::table(v, &mut |k, v| {
                        let key = match k.as_ref().map(Lua::text).as_deref() {
                            Some("format") => "checkpointFormat",
                            Some("cut") => "checkpointCut",
                            _ => return savedvars::skip_value(v),
                        };
                        let (value, end) = Lua::parse(v)?;
                        fields[key] = json!(value.number().map(|n| n as i64));
                        Ok(end)
                    }),
                    _ => savedvars::skip_value(v),
                })
            })?;
            diag["harvest_checklist"] = fields;
            return Ok(());
        }
        "WowCompanion_Nav.lua" => ("nav_drops", "reason"),
        "WowCompanion_Preferences.lua" => ("arrow_incidents", "cause"),
        _ => return Ok(()),
    };
    fn collect(v: &Lua, key: &str, recent: &mut Vec<String>) {
        for (k, v) in v.entries() {
            if k.as_ref().is_some_and(|k| k.text() == key) {
                recent.push(v.text())
            } else {
                collect(v, key, recent)
            }
        }
    }
    let mut recent = vec![];
    for (_, v) in savedvars::globals(text)? {
        collect(&v, key, &mut recent)
    }
    diag[report] = json!({"count":recent.len(),"recent":recent[recent.len().saturating_sub(5)..]});
    Ok(())
}

fn scan(dir: Option<&Path>, sv_only: bool) -> io::Result<V> {
    let mut files = vec![];
    let mut diag = json!({});
    if let Some(dir) = dir {
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().into_owned();
            if !name.ends_with(".lua")
                || !["Harvest", "WowCompanion", "SimpleController"]
                    .iter()
                    .any(|p| name.starts_with(p))
            {
                continue;
            }
            let bytes = fs::read(entry.path())?;
            let text = savedvars::source(&bytes);
            let count = savedvars::constant_count(&bytes);
            let pct = (1000. * count as f64 / LUA51_CONST_LIMIT as f64).round() / 10.;
            let status = if pct >= 75. {
                "CRIT"
            } else if pct >= 50. {
                "WARN"
            } else {
                "ok"
            };
            let mut row = json!({"file":name,"mib":mib(bytes.len() as u64),"lines":text.lines().count(),"constants":count,"const_pct":pct,"status":status});
            if pct >= 20. || bytes.len() >= 5 * 1048576 {
                match largest(&text) {
                    Ok(top) => row["top_tables"] = json!(top),
                    Err(e) => row["error"] = json!(e),
                }
            }
            if !sv_only && let Err(e) = diagnostics(&name, &text, &mut diag) {
                row["error"] = json!(e)
            }
            files.push(row);
        }
    }
    files.sort_by(|a, b| {
        b["constants"]
            .as_u64()
            .cmp(&a["constants"].as_u64())
            .then_with(|| b["mib"].as_f64().partial_cmp(&a["mib"].as_f64()).unwrap())
            .then_with(|| a["file"].as_str().cmp(&b["file"].as_str()))
    });
    let alerts: Vec<_> = files
        .iter()
        .filter(|f| f["status"] != "ok")
        .map(|f| {
            format!(
                "{}: {}/{LUA51_CONST_LIMIT} Lua 5.1 constants ({}%)",
                f["file"].as_str().unwrap(),
                f["constants"],
                f["const_pct"]
            )
        })
        .collect();
    let mut out = json!({"sv":{"dir":dir,"files":files,"alerts":alerts}});
    if !sv_only {
        out["saved_diagnostics"] = diag
    }
    Ok(out)
}

fn daemon(dir: &Path) -> io::Result<V> {
    let mut d = json!({"dir":dir,"ledger_leaders":null,"audit_errors":[]});
    let ledger = dir.join("ledger.json");
    if ledger.is_file() {
        match serde_json::from_slice::<V>(&fs::read(ledger)?) {
            Ok(v) => {
                d["ledger_leaders"] = match &v["leaders"] {
                    V::Object(m) => json!(m.keys().collect::<Vec<_>>()),
                    V::Null => json!([]),
                    other => other.clone(),
                }
            }
            Err(e) => d["ledger_error"] = json!(e.to_string()),
        }
    }
    for (name, key, n) in [
        ("audit.log", "audit_errors", 6),
        ("timing.log", "timing_recent", 4),
    ] {
        let path = dir.join(name);
        if !path.is_file() {
            continue;
        }
        let bytes = fs::read(path)?;
        let text = String::from_utf8_lossy(&bytes);
        let mut rows: Vec<_> = text
            .lines()
            .rev()
            .take(400)
            .filter(|line| {
                name == "timing.log"
                    || (!line.contains("pc main send { kind = \"lua\"")
                        && line
                            .split(|c: char| !c.is_alphanumeric() && c != '_')
                            .any(|word| {
                                matches!(
                                    word.to_ascii_lowercase().as_str(),
                                    "error" | "fail" | "panic" | "timeout" | "rejected" | "crash"
                                )
                            }))
            })
            .take(n)
            .collect();
        rows.reverse();
        d[key] = json!(rows);
    }
    let archive = dir.join("harvest");
    if archive.is_dir() {
        for folder in fs::read_dir(archive)? {
            let folder = folder?;
            if !folder.file_type()?.is_dir() {
                continue;
            }
            let (mut chunks, mut bytes) = (0, 0);
            for item in fs::read_dir(folder.path())? {
                let item = item?;
                if item.path().extension().is_some_and(|ext| ext == "txt") {
                    chunks += 1;
                    bytes += item.metadata()?.len()
                }
            }
            d["harvest_archive"][folder.file_name().to_string_lossy().as_ref()] =
                json!({"chunks":chunks,"mib":mib(bytes)});
        }
    }
    Ok(d)
}

fn live() -> V {
    match strip::ask(Ask::Lua(include_str!("triage.lua").into()), 6., None) {
        Err(e) => json!({"ok":false,"error":e.to_string()}),
        Ok(raw) => {
            let fields: BTreeMap<_, _> = raw.lines().filter_map(|l| l.split_once(": ")).collect();
            json!({"ok":true,"fields":fields,"raw":raw})
        }
    }
}

fn human(report: &V) -> String {
    let mut rows = vec![];
    for (key, title) in [
        ("live", "LIVE WOW MEMORY"),
        ("daemon", "DAEMON & ARCHIVE"),
        ("saved_diagnostics", "SAVED DIAGNOSTICS"),
    ] {
        if let Some(fields) = report[key].as_object() {
            rows.push(format!("=== {title} ==="));
            for (k, v) in fields {
                if k != "raw" {
                    rows.push(format!("  {k}: {v}"))
                }
            }
        }
    }
    let sv = &report["sv"];
    rows.push(format!(
        "=== SV DOCTOR ({}) ===",
        sv["dir"].as_str().unwrap_or("not found")
    ));
    for file in sv["files"].as_array().unwrap() {
        rows.push(format!(
            "  [{:4}] {:30} {} / {LUA51_CONST_LIMIT} ({}%)  {} MiB  {} lines",
            file["status"].as_str().unwrap(),
            file["file"].as_str().unwrap(),
            file["constants"],
            file["const_pct"],
            file["mib"],
            file["lines"]
        ));
        if let Some(error) = file["error"].as_str() {
            rows.push(format!("  {error}"))
        }
        for row in file["top_tables"].as_array().into_iter().flatten() {
            rows.push(format!(
                "    {}  {} lines  {} MiB",
                row["path"].as_str().unwrap(),
                row["lines"],
                row["mib"]
            ))
        }
    }
    rows.join("\n")
}

pub(crate) fn triage(args: &[String]) -> io::Result<String> {
    let (mut dir, mut sv_only, mut query, mut json) = (None, false, false, false);
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--sv-dir" => {
                dir =
                    Some(PathBuf::from(args.next().ok_or_else(|| {
                        io::Error::other("expected save directory")
                    })?))
            }
            "--sv-only" => sv_only = true,
            "--live" => query = true,
            "--json" => json = true,
            _ => return Err(io::Error::other(format!("unknown triage argument {arg}"))),
        }
    }
    if dir.is_none() {
        dir = saves()?
    }
    let mut report = scan(dir.as_deref(), sv_only)?;
    if !sv_only {
        report["daemon"] = daemon(&crate::data::dir()?)?;
        if query {
            report["live"] = live()
        }
    }
    Ok(if json {
        format!("{report:#}")
    } else {
        human(&report)
    })
}

fn visits(db: &Lua, unanswered: bool, n: usize) -> String {
    let mut visits: Vec<_> = db
        .get("houseLog")
        .into_iter()
        .flat_map(Lua::entries)
        .map(|(_, v)| v)
        .filter(|v| !unanswered || v.text_of("sends").contains("answer: none"))
        .collect();
    if visits.is_empty() {
        return "no visits recorded".into();
    }
    let mut rows = vec![];
    for v in visits.drain(visits.len().saturating_sub(n)..) {
        let at = v.get("at").and_then(Lua::number).unwrap_or_default() as i64;
        let cut = v
            .get("cut")
            .and_then(Lua::number)
            .filter(|n| *n > 0.)
            .map(|n| format!(", {n} lines past the limit not kept"))
            .unwrap_or_default();
        rows.push(format!(
            "== {} {}:{:02} {} ({}), ended: {}{cut}",
            crate::auctions::local_ymd(at),
            crate::auctions::local_hm(at),
            at.rem_euclid(60),
            v.text_of("house"),
            v.text_of("who"),
            v.text_of("ended")
        ));
        for (title, key) in [("sends", "sends"), ("timeline", "lines")] {
            rows.push(format!("{title}:"));
            if let Some(line) = v.get(key) {
                rows.extend(line.text().lines().map(|s| format!("  {s}")))
            }
        }
    }
    rows.join("\n")
}

pub(crate) fn houselog(args: &[String]) -> io::Result<()> {
    let mut unanswered = false;
    let mut count = None;
    for arg in args {
        if arg == "--unanswered" {
            unanswered = true
        } else if count.is_none() {
            count = Some(arg.parse().map_err(io::Error::other)?)
        } else {
            return Err(io::Error::other(
                "expected houselog [visits] [--unanswered]",
            ));
        }
    }
    let save = saves()?
        .ok_or_else(|| io::Error::other("no Link account"))?
        .join("WowCompanion_Market.lua");
    let db = savedvars::global(&savedvars::read(&save)?, "WowCompanionMarketDB")
        .ok_or_else(|| io::Error::other("invalid Market save"))?;
    println!("{}", visits(&db, unanswered, count.unwrap_or(usize::MAX)));
    Ok(())
}

#[test]
fn house_visits() {
    let db=savedvars::global(r#"DB={["houseLog"]={{["who"]="A",["sends"]="answer: none",["cut"]=2},{["who"]="B",["lines"]="finished"}}}"#,"DB").unwrap();
    let recent = visits(&db, false, 1);
    assert!(recent.contains("(B)") && recent.contains("finished") && !recent.contains("(A)"));
    let pending = visits(&db, true, 1);
    assert!(pending.contains("(A)") && pending.contains("2 lines") && !pending.contains("(B)"));
}

#[test]
fn disk_report() -> io::Result<()> {
    let tmp = tempfile::tempdir()?;
    let dir = tmp.path();
    let checkpoint = r#"HarvestChecklistDB = {
        ["checkpoint"] = { ["format"]=17, ["cut"]=42, ["blocks"]={ ["places.lives"]={ ["a"]="1", ["b"]="2" } } },
        ["checkpointError"]="none"
    }"#;
    fs::write(dir.join("Harvest_Checklist.lua"), checkpoint)?;
    fs::write(
        dir.join("WowCompanion_Nav.lua"),
        r#"WowCompanionNavDrops = { ["rows"] = { { ["reason"] = "Off mapped ground" } } }"#,
    )?;
    fs::write(dir.join("OtherAddon.lua"), "OtherDB={1,2,3}")?;
    fs::write(dir.join("ledger.json"), r#"{"leaders":{}}"#)?;
    fs::write(dir.join("audit.log"), "ok line\nERROR boom\n")?;
    let mut report = scan(Some(dir), false)?;
    let files = report["sv"]["files"].as_array().unwrap();
    assert_eq!(files.len(), 2);
    assert_eq!(files[0]["file"], "Harvest_Checklist.lua");
    assert!(files[0]["constants"].as_u64().unwrap() > 5);
    assert_eq!(files[0]["status"], "ok");
    assert_eq!(files[1]["file"], "WowCompanion_Nav.lua");
    assert_eq!(largest(checkpoint).unwrap().len(), 4);
    let diag = &report["saved_diagnostics"];
    assert_eq!(
        diag["harvest_checklist"],
        json!({"checkpointCut":42,"checkpointFormat":17,"checkpointError":"none"})
    );
    assert_eq!(
        diag["nav_drops"],
        json!({"count":1,"recent":["Off mapped ground"]})
    );
    report["daemon"] = daemon(dir)?;
    assert_eq!(report["daemon"]["ledger_leaders"], json!([]));
    assert_eq!(report["daemon"]["audit_errors"], json!(["ERROR boom"]));
    let text = human(&report);
    assert!(
        text.contains("SV DOCTOR")
            && text.contains("Harvest_Checklist.lua")
            && text.contains("ERROR boom")
    );
    Ok(())
}
