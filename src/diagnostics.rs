//! Diagnostics read saves and use the companion's serialized strip requests.
mod hairlines;
mod triage;
pub(crate) use hairlines::hairlines;
pub(crate) use triage::{triage, houselog};
use crate::{savedvars, strip, wire::Ask};
use std::{
    collections::BTreeMap,
    fs, io,
    path::Path,
    thread,
    time::{Duration, Instant, UNIX_EPOCH},
};
use wow_companion_settings::Settings;

const PAGE: usize = 6000;

fn ask(code: &str, seconds: f64) -> io::Result<String> {
    loop {
        match strip::ask(Ask::Lua(code.into()), seconds, None) {
            Err(e) if e.to_string() == "Blocked in combat" => {
                eprintln!("waiting for the fight to end");
                thread::sleep(Duration::from_secs(3));
            }
            r => return r,
        }
    }
}

fn report(expr: String) -> io::Result<String> {
    let size = ask(
        &format!("WC.Perf.last = {expr} WCAnswer(true, tostring(#WC.Perf.last))"),
        30.,
    )?
    .parse::<usize>()
    .map_err(io::Error::other)?;
    let mut out = String::new();
    for start in (1..=size).step_by(PAGE) {
        out.push_str(&ask(
            &format!("WCAnswer(true, WC.Perf.last:sub({start}, {}))", start + PAGE - 1),
            30.,
        )?);
    }
    Ok(out)
}

pub(crate) fn perf(args: &[String]) -> io::Result<()> {
    let args = args.iter().map(String::as_str).collect::<Vec<_>>();
    let count = |s: &str| s.parse::<usize>().map_err(io::Error::other);
    let text = match args.as_slice() {
        [] | ["report"] => report("WC.Perf.Text(30)".into())?,
        ["--spikes", n] | ["report", "--spikes", n] => report(format!("WC.Perf.Text({})", count(n)?))?,
        ["startup"] => ask(
            r#"local a={WC.StartupText and WC.StartupText() or "Startup timing not loaded"}
local log=HarvestChecklist and HarvestChecklist.LoadLog
local r=log and log.read
if r and r.phases then
    a[#a+1]=string.format("Journal %s: %.1f ms elapsed to last slice; %.1f active, %.1f waiting; %d slices, %d yields, peak %.2f ms",
        r.error and "failed" or r.ended and "ready" or "pending",r.wallMS or r.work,r.work,r.waitMS,r.frames,r.yields,r.maxMS)
    local keys={};for phase in pairs(r.phases) do keys[#keys+1]=phase end;table.sort(keys)
    for _,name in ipairs(keys) do local p=r.phases[name]
        a[#a+1]=string.format("  %s: %.2f ms active, %.1f wait, %d yields, peak %.2f ms/slice",
            name,p.ms,p.waitMS,p.yields,p.maxSliceMS)
    end
    if r.error or log.seedError then a[#a+1]=tostring(r.error or log.seedError) end
end
WCAnswer(true, table.concat(a,string.char(10)))"#,
            30.,
        )?,
        ["reset"] => ask("WC.Perf.Reset() WCAnswer(true, 'reset')", 30.)?,
        ["plans", rest @ ..] if rest.len() <= 1 => report(format!(
            "WC.Perf.TraceText('plan', {})",
            count(rest.first().unwrap_or(&"5"))?
        ))?,
        ["bench", lua, rest @ ..] if rest.len() <= 1 => ask(
            &format!(
                "WCAnswer(true, WC.Perf.Bench({lua}, {}))",
                count(rest.first().unwrap_or(&"20"))?
            ),
            60.,
        )?,
        _ => {
            return Err(io::Error::other(
                "perf [report [--spikes N] | startup | reset | plans [N] | bench FUNCTION [N]]",
            ));
        }
    };
    println!("{text}");
    Ok(())
}

pub(crate) fn taint(args: &[String]) -> io::Result<()> {
    let (mut read, mut filter, mut dest) = (false, String::new(), None);
    let mut args = args.iter();
    while let Some(key) = args.next() {
        let mut value = || {
            args.next()
                .ok_or_else(|| io::Error::other(format!("expected value for {key}")))
        };
        match key.as_str() {
            "--read" => read = true,
            "--out" => dest = Some(value()?),
            "--grep" => filter = value()?.to_lowercase(),
            _ => return Err(io::Error::other(format!("unknown option {key}"))),
        }
    }
    if !read {
        ask("WowCompanion_TaintAudit.Start() WCAnswer(true, 'started')", 30.)?;
    }
    let start = Instant::now();
    let result = loop {
        let status = ask(
            "local a = WowCompanion_TaintAudit.result WCAnswer(true, ('%s %d %d %d'):format(tostring(a.done), a.tables, a.entries, a.count))",
            30.,
        )?;
        if status.starts_with("true ") {
            break status;
        }
        if start.elapsed() >= Duration::from_secs(120) {
            return Err(io::Error::other(format!("audit unfinished: {status}")));
        }
        eprintln!("walking: {status}");
        thread::sleep(Duration::from_secs(1));
    };
    let invalid = || io::Error::other("invalid taint audit response");
    let values = result.split_whitespace().collect::<Vec<_>>();
    let [_, tables, entries, count] = values.as_slice() else {
        return Err(invalid());
    };
    let mut hits = Vec::new();
    loop {
        let at = hits.len() + 1;
        let page = ask(
            &format!(
                r#"local h,out,n=WowCompanion_TaintAudit.result.hits,{{}},0
for i={at},#h do n=n+#h[i]+1 if n>{PAGE} and #out>0 then break end out[#out+1]=h[i] end
WCAnswer(true,'#' .. #out .. '\n' .. table.concat(out,'\n'))"#
            ),
            30.,
        )?;
        let (first, body) = page.split_once('\n').unwrap_or((&page, ""));
        let n = first
            .strip_prefix('#')
            .and_then(|s| s.parse::<usize>().ok())
            .ok_or_else(invalid)?;
        if n == 0 {
            break;
        }
        if body.lines().count() != n {
            return Err(invalid());
        }
        hits.extend(body.lines().map(str::to_owned));
    }
    if let Some(path) = dest {
        fs::write(path, format!("{}\n", hits.join("\n")))?;
    }
    println!(
        "{tables} tables, {entries} entries, {count} held values an addon wrote ({} listed)",
        hits.len()
    );
    println!("{}", grouped(&hits, &filter));
    Ok(())
}

fn grouped(hits: &[String], filter: &str) -> String {
    let mut by = BTreeMap::<_, Vec<_>>::new();
    for hit in hits {
        let (who, path) = hit.split_once('\t').unwrap_or((hit, ""));
        by.entry(who).or_default().push(path);
    }
    let mut order = by.iter().collect::<Vec<_>>();
    order.sort_by_key(|(_, paths)| std::cmp::Reverse(paths.len()));
    let mut out = order
        .into_iter()
        .map(|(who, paths)| format!("{:6}  {who}", paths.len()))
        .collect::<Vec<_>>();
    for (who, paths) in by {
        if !who.to_lowercase().contains(filter) {
            continue;
        }
        out.push(format!("\n== {who}"));
        let mut held = BTreeMap::<_, Vec<_>>::new();
        for path in paths {
            let (table, field) = path.split_at(path.rfind(['.', '[']).filter(|&i| i > 0).unwrap_or(path.len()));
            held.entry(table).or_default().push(field);
        }
        for (table, fields) in held {
            let more = if fields.len() > 6 {
                format!(" ... ({})", fields.len())
            } else {
                String::new()
            };
            out.push(format!("  {table}  {}{more}", fields[..fields.len().min(6)].join(" ")));
        }
    }
    out.join("\n")
}

/// Merge the PC logs with the most recent audit saved by each account.
pub(crate) fn audit(args: &[String]) -> io::Result<()> {
    let (mut minutes, mut slot, mut grep) = (30.0, None, String::new());
    for pair in args.chunks(2) {
        match pair {
            [k, v] if k == "--minutes" => minutes = v.parse::<f64>().map_err(io::Error::other)?,
            [k, v] if k == "--slot" => slot = Some(v.as_str()),
            [k, v] if k == "--grep" => grep = v.to_lowercase(),
            _ => return Err(io::Error::other("expected --minutes N, --slot NAME or --grep TEXT")),
        }
    }
    let now_ms = UNIX_EPOCH.elapsed().unwrap_or_default().as_millis();
    let since = now_ms.saturating_sub((minutes * 60000.) as u128);
    let mut rows = Vec::new();
    let mut collect = |line: &str| {
        let mut parts = line.splitn(5, ' ');
        let Some(ms) = parts.next().and_then(|s| s.parse::<u128>().ok()) else {
            return;
        };
        if ms < since {
            return;
        }
        let (Some(side), Some(who), Some(what)) = (parts.next(), parts.next(), parts.next()) else {
            return;
        };
        if slot.is_some_and(|s| s != who) || !line.to_lowercase().contains(&grep) {
            return;
        }
        let detail = parts.next().unwrap_or_default();
        rows.push((ms, side != "pc", format!("{side:4} {who:5} {what:7} {detail}")));
    };
    let home = wow_companion_settings::resolve_dir()?;
    for name in ["audit.old.log", "audit.log"] {
        let path = home.join(name);
        if path.try_exists()? {
            for line in String::from_utf8_lossy(&fs::read(path)?).lines() {
                collect(line);
            }
        }
    }
    if let Some(accounts) = Settings::load()
        .get("addons")
        .and_then(|a| wow_companion_settings::client_dir(Path::new(a)))
        .map(|p| p.join("WTF/Account"))
        .filter(|p| p.is_dir())
    {
        for entry in fs::read_dir(accounts)? {
            let path = entry?.path().join("SavedVariables/WowCompanion_Link.lua");
            if path.is_file()
                && let Some(db) = savedvars::global(&savedvars::read(&path)?, "WowCompanionLinkDB")
                && let Some(audit) = db.get("audit")
            {
                for (_, value) in audit.entries() {
                    collect(&value.text());
                }
            }
        }
    }
    rows.sort_by_key(|r| (r.0, r.1));
    if rows.is_empty() {
        eprintln!("nothing in that window");
    }
    for (ms, _, line) in rows {
        let t = time::OffsetDateTime::from_unix_timestamp((ms / 1000) as i64).map_err(io::Error::other)?;
        println!("{:02}:{:02}:{:02}.{:03} UTC {line}", t.hour(), t.minute(), t.second(), ms % 1000);
    }
    Ok(())
}

#[test]
fn filtering_details_keeps_counts() {
    let out = grouped(&["A\tfoo.bar".into(), "B\tm[2]".into(), "B\tm.k".into()], "b");
    assert!(out.starts_with("     2  B\n     1  A") && out.contains("m  [2] .k") && !out.contains("foo"));
}
