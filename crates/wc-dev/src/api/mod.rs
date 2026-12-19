//! Client API inventory. Only api-names needs a live companion.
use crate::source;
use anyhow::{Context, Result, ensure};
use rayon::prelude::*;
use std::{
    collections::{BTreeMap as Map, BTreeSet as Set, HashMap, HashSet},
    fmt::Write,
    fs,
    path::Path,
    process::Command,
};

fn send(code: &str) -> Result<String> {
    let exe = std::env::var_os("WOW_COMPANION_EXE")
        .map(std::path::PathBuf::from)
        .unwrap_or(source::checkout()?.join("target/companion/wow-companion.exe"));
    loop {
        let out = Command::new(&exe)
            .args(["strip", "--send", code, "30"])
            .output()?;
        let err = String::from_utf8(out.stderr)?;
        if err.trim() == "error: Blocked in combat" {
            eprintln!("waiting for combat to end");
            std::thread::sleep(std::time::Duration::from_secs(3));
            continue;
        }
        let text = String::from_utf8(out.stdout)?;
        ensure!(out.status.success(), "{text}{err}");
        return Ok(text.replace("\r\n", "\n").trim_end_matches('\n').into());
    }
}

fn decode(text: &str, size: usize, count: usize) -> Result<String> {
    ensure!(
        text.len() == size,
        "expected {size} bytes, received {}",
        text.len()
    );
    let mut lines = text.lines();
    let (version, build) = lines
        .next()
        .and_then(|s| s.split_once(' '))
        .context("missing build")?;
    let mut previous = String::new();
    let mut names = Set::new();
    for line in lines {
        let (&n, tail) = line.as_bytes().split_first().context("empty name")?;
        let prefix = n.checked_sub(b'0').context("invalid prefix")? as usize;
        ensure!(previous.is_char_boundary(prefix), "invalid prefix length");
        previous.truncate(prefix);
        previous.push_str(std::str::from_utf8(tail)?);
        names.insert(previous.clone());
    }
    ensure!(
        names.len() == count,
        "expected {count} names, decoded {}",
        names.len()
    );
    Ok(format!(
        "-- World of Warcraft {version} build {build}\n{}\n",
        names.into_iter().collect::<Vec<_>>().join("\n")
    ))
}

pub fn names() -> Result<()> {
    let info = send("WCAnswer(true, table.concat({ WowCompanion_ApiNames.Dump() }, ' '))")?;
    let (size, count) = info.split_once(' ').context("invalid API inventory")?;
    let size: usize = size.parse()?;
    let mut text = String::new();
    for i in 1..=size.div_ceil(40000) {
        let page = send(&format!(
            "WCAnswer(true, '<' .. WowCompanion_ApiNames.Page({i}, 40000) .. '>')"
        ))?;
        text.push_str(
            page.strip_prefix('<')
                .and_then(|s| s.strip_suffix('>'))
                .context("truncated API page")?,
        );
    }
    fs::write("docs/api-1.60.1.txt", decode(&text, size, count.parse()?)?)?;
    Ok(())
}

const GENERATED: &str = "Interface/AddOns/Blizzard_APIDocumentationGenerated";
const TIERS: [&str; 11] = [
    "protected",
    "hardware",
    "nocombat",
    "restricted",
    "secret",
    "precondition",
    "read",
    "change",
    "dormant",
    "blizzard-lua",
    "unknown",
];
const LUA: &str = "assert collectgarbage date difftime error gcinfo getfenv getmetatable ipairs
load loadstring next newproxy pairs pcall print rawequal rawget rawset select setfenv
setmetatable tonumber tostring type unpack xpcall acos asin atan atan2 cos sin tan sqrt
floor ceil abs exp log log10 max min mod random fastrandom time frexp ldexp deg rad
strbyte strchar strfind strlen strlower strmatch strrep strrev strsub strupper format
gmatch gsub tinsert tremove sort wipe foreach foreachi getn";
const CHANGE: &str = "Set Add Remove Delete Use Buy Sell Post Place Cancel Confirm Start Stop
Send Request Query Refresh Close Open Accept Decline Clear Create Edit Pickup Learn Unlearn
Equip Unequip Leave Join Invite Uninvite Kick Toggle Save Load Reset Apply Enable Disable
Destroy Repair Split Swap Move Drop Release Repop Retrieve Claim Complete Abandon Select
Click Activate Deactivate Show Hide Track Untrack Mark Report Register Unregister Ignore
Unignore Mute Unmute Collect Purchase Bid Restore Upgrade Craft Recraft Train Rename
Commit Respond Reply Leave Promote Demote Assign Convert Withdraw Deposit Take Give Send
Initiate Return Dismiss Summon Spend Pay Bind Unbind Expand Collapse Sort Fire Do Play
Mount Dismount Logout Quit Accept Ack Acknowledge Submit Vote Roll Pass Loot Interact
Teleport Travel Queue Dequeue Lock Unlock Tag Untag Favorite Unfavorite Pin Unpin";

fn documentation(dir: &Path) -> Result<Vec<String>> {
    let mut files = Map::new();
    for name in source::read(dir.join("Blizzard_APIDocumentationGenerated.toc"))?
        .lines()
        .map(str::trim)
    {
        let path = dir.join(name);
        if name.ends_with(".lua") && path.is_file() {
            files.insert(name.to_string(), source::read(path)?);
        }
    }
    let lua = mlua::Lua::new();
    let mut lines = lua
        .load(include_str!("documentation.lua"))
        .eval::<mlua::Function>()
        .and_then(|f| f.call::<Vec<String>>(files))
        .map_err(|e| anyhow::anyhow!("{e}"))?;
    lines.sort();
    Ok(lines)
}

fn loads(dir: &Path) -> Result<bool> {
    for e in fs::read_dir(dir)? {
        let path = e?.path();
        if !path
            .extension()
            .is_some_and(|e| e.eq_ignore_ascii_case("toc"))
        {
            continue;
        }
        let text = source::read(path)?;
        let types = |prefix: &str| {
            text.lines().find_map(|l| l.strip_prefix(prefix)).map(|s| {
                s.split(',')
                    .map(|v| v.trim().to_lowercase())
                    .collect::<Set<_>>()
            })
        };
        if !types("## ExcludeLoadGameType:").is_some_and(|s| s.contains("camelot"))
            && types("## AllowLoadGameType:")
                .is_none_or(|s| s.contains("mainline") || s.contains("camelot"))
        {
            return Ok(true);
        }
    }
    Ok(false)
}

#[derive(Default)]
struct Uses {
    counts: HashMap<String, (usize, usize)>,
    defined: HashSet<String>,
}
fn uses(root: &Path) -> Result<Uses> {
    let addons = root.join("Interface/AddOns");
    let mut loading = HashSet::new();
    for entry in fs::read_dir(&addons)? {
        let dir = entry?.path();
        if dir.is_dir() && loads(&dir)? {
            loading.insert(dir);
        }
    }
    source::files(root,"lua")?.par_iter().filter(|p|!p.to_string_lossy().contains("APIDocumentationGenerated"))
    .try_fold(Uses::default,|mut found,path|->Result<_>{
        let live=path.strip_prefix(&addons).is_ok_and(|p|p.iter().next().is_some_and(|n|loading.contains(&addons.join(n))) &&
            !p.iter().any(|part|matches!(part.to_string_lossy().to_lowercase().as_str(),"classic"|"vanilla"|"tbc"|"wrath"|"cata"|"mists"|"glue"|"plunderstorm"|"standard")));
        let text=String::from_utf8_lossy(&fs::read(path)?).replace("\r\n","\n");
        for token in re!(r"[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?").find_iter(&text){
            let start=token.start();
            let key=if start>0 && text.as_bytes()[start-1]==b':' && text[token.end()..].trim_start().starts_with('(') && !token.as_str().contains('.'){
                &text[start-1..token.end()]
            }else{token.as_str()};
            let pair=found.counts.entry(key.to_owned()).or_default();
            pair.0+=1;
            pair.1+=live as usize;
        }
        for m in re!(r"(?m)^\s*(?:local\s+)?function\s+([A-Za-z_][\w.:]*)\s*\(|^\s*([A-Za-z_]\w*)\s*=\s*(?:function\b|[A-Za-z_][\w.:]*\s*;?\s*$)").captures_iter(&text){
            found.defined.insert(m.get(1).or(m.get(2)).unwrap().as_str().replace(':',"."));
        }
        Ok(found)
    }).try_reduce(Uses::default,|mut a,b|{
        for (key,(all,live)) in b.counts{let pair=a.counts.entry(key).or_default();pair.0+=all;pair.1+=live;}
        a.defined.extend(b.defined);
        Ok(a)
    })
}

fn refresh(path: &Path) -> Result<()> {
    let out=Command::new("curl").args(["--fail","--silent","--show-error","--max-time","60","-A","wow-companion-api-survey",
        "https://warcraft.wiki.gg/api.php?action=parse&page=World_of_Warcraft_API&prop=wikitext&format=json"]).output()?;
    ensure!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let data: serde_json::Value = serde_json::from_slice(&out.stdout)?;
    let mut rows = String::from(
        "# from warcraft.wiki.gg World_of_Warcraft_API (retail-era; CC BY-SA), name<TAB>tags\n",
    );
    for line in data["parse"]["wikitext"]["*"]
        .as_str()
        .context("missing wikitext")?
        .lines()
    {
        if let Some(m) = re!(r"^:\s*\[\[API:([^|\]]+)\|").captures(line) {
            let tags = re!(r"\{\{apitag\|([a-z]+)")
                .captures_iter(line)
                .map(|m| m.get(1).unwrap().as_str())
                .collect::<Set<_>>();
            writeln!(
                rows,
                "{}\t{}",
                m[1].trim(),
                tags.into_iter().collect::<Vec<_>>().join(",")
            )?;
        }
    }
    ensure!(rows.lines().count() > 1, "no API names in wiki response");
    fs::write(path, rows)?;
    Ok(())
}

fn tier(
    name: &str,
    flags: &Map<&str, &str>,
    tags: &[&str],
    ours: &str,
    documented: bool,
    defined: bool,
    live: usize,
) -> &'static str {
    let has = |tag| tags.contains(&tag);
    let yes = |flag: &str| flags.get(flag) == Some(&"true");
    if ours.contains("protected")
        || has("protected")
        || yes("IsProtectedFunction")
        || flags.get("Environment") == Some(&"SecureOnly")
    {
        "protected"
    } else if has("hwevent") {
        "hardware"
    } else if has("nocombat") {
        "nocombat"
    } else if has("deprecated") {
        "dormant"
    } else if yes("HasRestrictions") {
        "restricted"
    } else if flags.keys().any(|k| {
        k.starts_with("SecretWhen")
            || matches!(
                *k,
                "SecretReturns" | "SecretInChatMessagingLockdown" | "SecretInActivePvPMatch"
            )
    }) {
        "secret"
    } else if flags.keys().any(|k| k.starts_with("Require"))
        || has("noinstance")
        || has("grouponly")
    {
        "precondition"
    } else if LUA.split_whitespace().any(|s| s == name) {
        "read"
    } else if !documented {
        if defined { "blizzard-lua" } else { "unknown" }
    } else if live == 0 {
        "dormant"
    } else {
        let leaf = name.rsplit(['.', ':']).next().unwrap();
        if re!(r"^[A-Z][a-z]*")
            .find(leaf)
            .is_some_and(|verb| CHANGE.split_whitespace().any(|s| s == verb.as_str()))
        {
            "change"
        } else {
            "read"
        }
    }
}

fn generate(root: &Path, ui: &Path) -> Result<[(&'static str, String); 3]> {
    let docs = root.join("docs");
    let subject = source::git_at(ui, &["log", "-1", "--format=%s"])?;
    let build = &re!(r"\((\d+)\)")
        .captures(&subject)
        .context("no UI build")?[1];
    let list = source::read(docs.join("api-1.60.1.txt"))?;
    let client = list
        .lines()
        .next()
        .and_then(|s| s.split_whitespace().last())
        .context("missing client build")?;
    let wiki = source::read(docs.join("api-wiki-tags.tsv"))?;
    let wiki: Map<_, _> = wiki
        .lines()
        .filter(|l| !l.starts_with('#'))
        .filter_map(|l| l.split_once('\t'))
        .collect();
    let measured = source::read(docs.join("api-useful.md"))?;
    let mut ours = Map::new();
    for line in measured
        .lines()
        .filter(|l| l.starts_with('|') && !l.contains("---"))
    {
        let mut cells = line.trim_matches('|').split('|').map(str::trim);
        let (Some(names), Some(status)) = (cells.next(), cells.next()) else {
            continue;
        };
        let status = if status.contains("do not use") {
            "do not use"
        } else {
            status.split(':').next().unwrap().trim_matches(['*', ' '])
        };
        for m in re!(r"`([A-Za-z_][\w.]*)").captures_iter(names) {
            ours.insert(m.get(1).unwrap().as_str(), status);
        }
    }
    let lines = documentation(&ui.join(GENERATED))?;
    let signatures = format!(
        "-- Blizzard's API documentation for World of Warcraft 1.60.1 build {build} (its UI source's Blizzard_APIDocumentationGenerated), by wc-dev api-surface\n{}\n",
        lines.join("\n")
    );
    let sigs: Map<_, _> = lines
        .iter()
        .filter_map(|l| {
            Some((
                re!(r"^([A-Za-z_][\w.:]*)\(").captures(l)?.get(1)?.as_str(),
                l.as_str(),
            ))
        })
        .collect();
    let uses = uses(ui)?;
    let mut names: Set<_> = list
        .lines()
        .skip(1)
        .filter(|n| re!(r"^[A-Za-z_][\w.]*$").is_match(n))
        .collect();
    let listed = names.len();
    let documented = names.iter().filter(|&&n| sigs.contains_key(n)).count();
    let tagged = names.iter().filter(|&&n| wiki.contains_key(n)).count();
    names.extend(sigs.keys().copied().filter(|k| k.contains(':')));
    let mut tsv = String::from(
        "name\ttier\tdocumented\tconditions\tsecret_args\tforever_uses\tblizzard_uses\tours\tsignature\n",
    );
    let mut totals = Map::new();
    let mut spaces = Map::<_, Map<_, usize>>::new();
    let mut measurements = vec![];
    let mut used = 0;
    for &name in &names {
        let line = sigs.get(name).copied().unwrap_or("");
        let flags: Map<_, _> = line
            .split_once('[')
            .and_then(|(_, v)| v.strip_suffix(']'))
            .unwrap_or("")
            .split_whitespace()
            .map(|p| p.split_once('=').unwrap_or((p, "true")))
            .collect();
        let tags: Vec<_> = wiki
            .get(name)
            .copied()
            .unwrap_or("")
            .split(',')
            .filter(|v| !v.is_empty())
            .collect();
        let status = ours.get(name).copied().unwrap_or("");
        let key = name.find(':').map_or(name, |i| &name[i..]);
        let (all, live) = uses.counts.get(key).copied().unwrap_or_default();
        let rank = tier(
            name,
            &flags,
            &tags,
            status,
            !line.is_empty() || wiki.contains_key(name),
            uses.defined.contains(name),
            live,
        );
        let mut terms: Vec<_> = flags
            .iter()
            .filter(|(k, _)| **k != "SecretArguments")
            .map(|(&k, &v)| {
                if v == "true" {
                    k.into()
                } else {
                    format!("{k}={v}")
                }
            })
            .chain(tags.iter().map(|t| format!("wiki:{t}")))
            .collect();
        terms.sort();
        writeln!(
            tsv,
            "{name}\t{rank}\t{}\t{}\t{}\t{live}\t{all}\t{status}\t{}",
            if line.is_empty() { "no" } else { "yes" },
            terms.join(" "),
            flags.get("SecretArguments").unwrap_or(&""),
            line.split(" [").next().unwrap()
        )?;
        *totals.entry(rank).or_insert(0usize) += 1;
        let space = name.split_once(['.', ':']).map_or("(global)", |p| p.0);
        *spaces.entry(space).or_default().entry(rank).or_default() += 1;
        if !status.is_empty() {
            measurements.push(format!("| `{name}` | {rank} | {status} |"))
        }
        used += usize::from(live > 0);
    }
    let mut spaces: Vec<_> = spaces.into_iter().collect();
    spaces.sort_by_key(|(_, counts)| std::cmp::Reverse(counts.values().sum::<usize>()));
    let spaces = spaces
        .into_iter()
        .map(|(space, counts)| {
            let cols = TIERS.map(|k| counts.get(k).map(ToString::to_string).unwrap_or_default());
            format!(
                "| `{space}` | {} | {} |",
                cols.join(" | "),
                counts.values().sum::<usize>()
            )
        })
        .collect::<Vec<_>>();
    let mut md = include_str!("summary.md")
        .replace("{client}", client)
        .replace("{build}", build)
        .replace("{measurements}", &measurements.join("\n"))
        .replace("{spaces}", &spaces.join("\n"));
    for (k, n) in totals.into_iter().chain([
        ("listed", listed),
        ("total", names.len()),
        ("methods", names.len() - listed),
        ("documented", documented),
        ("wiki", tagged),
        ("used", used),
        ("measured", measurements.len()),
    ]) {
        let mut number = n.to_string();
        for i in (1..number.len()).rev().skip(2).step_by(3) {
            number.insert(i, ',');
        }
        md = md.replace(&format!("{{{k}}}"), &number);
    }
    Ok([
        ("api-1.60.1-signatures.txt", signatures),
        ("api-surface.tsv", tsv),
        ("api-surface.md", md),
    ])
}

pub fn publish(update: bool) -> Result<()> {
    let cache = Path::new("docs/api-wiki-tags.tsv");
    if update || !cache.is_file() {
        refresh(cache)?
    }
    for (file, data) in generate(Path::new("."), crate::ui::interface()?.parent().unwrap())? {
        fs::write(Path::new("docs").join(file), data)?;
        println!("docs/{file}");
    }
    Ok(())
}

#[cfg(test)]
mod tests;
