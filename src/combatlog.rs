//! Fold complete combat log lines into one atomic, identity-free creature index.
//! Queries never advance cursors. Absent logs retain their last known generations.
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap as Map,
    fs,
    io::{self, BufRead, BufReader, Read, Seek, SeekFrom},
    path::Path,
    thread,
    time::Duration,
};
use wow_companion_settings::{platform, replace_file};

const BLOCK: usize = 1 << 20;
type Unit = (i64, i64, Option<bool>, bool);
type Spell = (String, u64, u64, u64);

#[derive(Default, Serialize, Deserialize)]
struct Creature {
    name: Option<String>,
    kills: u64,
    health: Map<i64, u64>,
    sums: Vec<i64>,
    spells: Map<String, Spell>,
}

#[derive(Default, Serialize, Deserialize)]
struct Cursor {
    header: String,
    offset: u64,
    digest: String,
    link: String,
    version: Option<u32>,
    advanced: bool,
    project: Option<String>,
    units: Map<String, Unit>,
    stopped: Option<String>,
}

#[derive(Serialize, Deserialize)]
struct Index {
    ownership: String,
    block: usize,
    #[serde(default)]
    files: Map<String, Cursor>,
    #[serde(default)]
    history: Map<String, Map<String, Cursor>>,
    creatures: Map<String, Creature>,
    #[serde(rename = "playerCasts")]
    casts: Map<String, String>,
}

fn actor<'a>(f: &[&str], guid: &'a str) -> Option<&'a str> {
    let mut parts = guid.split('-');
    if !matches!(parts.next(), Some("Creature" | "Vehicle")) {
        return None;
    }
    let id = parts.nth(4)?;
    if id.is_empty() || !id.bytes().all(|c| c.is_ascii_digit()) || parts.count() != 1 {
        return None;
    }
    let mut found = false;
    for i in [1, 5] {
        if f[i] == guid {
            if u32::from_str_radix(f.get(i + 2)?.trim_start_matches("0x"), 16).ok()? & 0x300 != 0x200 {
                return None;
            }
            found = true;
        }
    }
    found.then_some(id)
}

fn day(stamp: &str) -> Option<String> {
    let (date, clock) = stamp.split_once(' ')?;
    let mut d = date.split('/');
    let month = d.next()?.parse::<u8>().ok()?.try_into().ok()?;
    let day = d.next()?.parse().ok()?;
    let date = time::Date::from_calendar_date(d.next()?.parse().ok()?, month, day).ok()?;
    let hour = clock.get(..2)?.parse().ok()?;
    let offset = clock.get(12..)?.parse().ok()?;
    Some(
        date.with_hms(hour, 0, 0)
            .ok()?
            .checked_sub(time::Duration::hours(offset))?
            .date()
            .to_string(),
    )
}

fn invalid() -> io::Error {
    io::Error::other("invalid combat log record")
}

impl Index {
    fn load(path: &Path) -> io::Result<Self> {
        if path.try_exists()? {
            let raw = fs::read(path)?;
            #[derive(Deserialize)]
            struct Format {
                ownership: Option<String>,
                block: Option<usize>,
                #[serde(rename = "playerCasts")]
                casts: Option<serde::de::IgnoredAny>,
            }
            let format: Format = serde_json::from_slice(&raw)?;
            if format.ownership.as_deref() == Some("npc") && format.block == Some(BLOCK) && format.casts.is_some() {
                return Ok(serde_json::from_slice(&raw)?);
            }
        }
        Ok(Self {
            ownership: "npc".into(),
            block: BLOCK,
            files: Map::new(),
            history: Map::new(),
            creatures: Map::new(),
            casts: Map::new(),
        })
    }

    fn creature(&mut self, id: &str, name: &str) -> &mut Creature {
        let c = self.creatures.entry(id.into()).or_default();
        if !matches!(name, "" | "nil") {
            c.name = Some(name.into());
        }
        c
    }

    fn line(&mut self, cur: &mut Cursor, text: &str, csv: &mut csv_core::Reader) -> io::Result<()> {
        let Some((stamp, rest)) = text.split_once("  ") else {
            return Ok(());
        };
        let Some((event, data)) = rest.trim_end().split_once(',') else {
            return Ok(());
        };
        let stop = |cur: &mut Cursor| cur.stopped = Some(rest.trim().chars().take(80).collect());
        if event == "COMBAT_LOG_VERSION" {
            let mut fields = data.split(',');
            let version = fields.next().and_then(|s| s.parse().ok());
            if !matches!(version, Some(20..=22)) {
                stop(cur);
                return Ok(());
            }
            cur.version = version;
            cur.advanced = false;
            cur.project = None;
            while let (Some(k), Some(v)) = (fields.next(), fields.next()) {
                match k {
                    "ADVANCED_LOG_ENABLED" => cur.advanced = v == "1",
                    "PROJECT_ID" => cur.project = Some(v.into()),
                    _ => {}
                }
            }
            return Ok(());
        }
        let prefix = match event {
            "SWING_DAMAGE" => 0,
            "ENVIRONMENTAL_DAMAGE" => 1,
            "RANGE_DAMAGE"
            | "SPELL_DAMAGE"
            | "SPELL_PERIODIC_DAMAGE"
            | "DAMAGE_SPLIT"
            | "DAMAGE_SHIELD"
            | "SPELL_HEAL"
            | "SPELL_PERIODIC_HEAL"
            | "SPELL_CAST_SUCCESS" => 3,
            "SPELL_CAST_START" | "SPELL_AURA_APPLIED" | "UNIT_DIED" | "SPELL_INSTAKILL" => 0,
            _ => return Ok(()),
        };
        if cur.version.is_none() {
            stop(cur);
            return Ok(());
        }
        let mut buf = vec![0; rest.len()];
        let mut ends = vec![0; rest.len()];
        csv.reset();
        let (result, _, len, count) = csv.read_record(rest.as_bytes(), &mut buf, &mut ends);
        if result != csv_core::ReadRecordResult::Record || count < 9 {
            return Err(invalid());
        }
        let row = std::str::from_utf8(&buf[..len]).map_err(io::Error::other)?;
        let mut start = 0;
        let f: Vec<_> = ends[..count]
            .iter()
            .map(|&end| {
                let field = &row[start..end];
                start = end;
                field
            })
            .collect();
        let get = |i: usize| f.get(i).copied().ok_or_else(invalid);
        let number = |i| get(i)?.parse::<f64>().map(|n| n as i64).map_err(io::Error::other);
        let dest = actor(&f, f[5]);
        if event == "SPELL_CAST_SUCCESS"
            && f[1].starts_with("Player-")
            && cur.version == Some(22)
            && cur.project.as_deref() == Some("18")
        {
            let at = day(stamp).ok_or_else(invalid)?;
            let last = self.casts.entry(get(9)?.into()).or_default();
            if *last < at {
                *last = at;
            }
        }
        if matches!(event, "SPELL_CAST_SUCCESS" | "SPELL_CAST_START" | "SPELL_AURA_APPLIED")
            && let Some(id) = actor(&f, f[1])
        {
            let spell = self
                .creature(id, f[2])
                .spells
                .entry(get(9)?.into())
                .or_insert((get(10)?.into(), 0, 0, 0));
            match event {
                "SPELL_CAST_START" => spell.1 += 1,
                "SPELL_CAST_SUCCESS" => spell.2 += 1,
                _ => spell.3 += 1,
            }
        }
        match event {
            "SPELL_CAST_START" | "SPELL_AURA_APPLIED" => {}
            "UNIT_DIED" => {
                if let Some(id) = dest {
                    let c = self.creature(id, f[6]);
                    c.kills += 1;
                    if let Some((damage, heal, Some(true), _)) = cur.units.remove(f[5])
                        && damage > heal
                    {
                        c.sums.push(damage - heal);
                    }
                }
            }
            "SPELL_INSTAKILL" => {
                if dest.is_some() {
                    let u = cur.units.entry(f[5].into()).or_default();
                    *u = (0, 0, Some(false), u.3);
                }
            }
            _ => {
                let mut i = 9 + prefix;
                if cur.advanced {
                    let guid = get(i)?;
                    if let Some(id) = actor(&f, guid) {
                        let max = number(i + 3)?;
                        let u = cur.units.entry(guid.into()).or_default();
                        if max > 0 && !u.3 {
                            *self.creature(id, "").health.entry(max).or_default() += 1;
                            u.3 = true;
                        }
                    }
                    i += 17;
                }
                if dest.is_some() && event != "SPELL_CAST_SUCCESS" {
                    let u = cur.units.entry(f[5].into()).or_default();
                    let heal = event.ends_with("_HEAL");
                    let amount = number(i)? - number(i + 2)?.max(0);
                    if amount > 0 {
                        u.2.get_or_insert(!heal);
                    }
                    if heal {
                        u.1 += amount;
                    } else {
                        u.0 += amount;
                    }
                }
            }
        }
        Ok(())
    }

    fn fold(&mut self, path: &Path) -> io::Result<Option<String>> {
        let name = path.file_name().unwrap().to_string_lossy().into_owned();
        let mut input = BufReader::new(fs::File::open(path)?);
        let mut raw = Vec::new();
        input.read_until(b'\n', &mut raw)?;
        if !raw.ends_with(b"\n") {
            return Ok(Some(format!("{name}: no complete header")));
        }
        let header = format!("{:x}", Sha256::digest(&raw));
        let mut cur = self
            .files
            .remove(&name)
            .and_then(|old| {
                if old.header == header {
                    return Some(old);
                }
                let history = self.history.entry(name.clone()).or_default();
                history.insert(old.header.clone(), old);
                history.remove(&header)
            })
            .unwrap_or_default();
        let mut tail = vec![0; (cur.offset % BLOCK as u64) as usize];
        input.seek(SeekFrom::Start(cur.offset - tail.len() as u64))?;
        input.read_exact(&mut tail)?;
        let mut link = cur
            .link
            .as_bytes()
            .chunks(2)
            .map(|s| {
                u8::from_str_radix(std::str::from_utf8(s).map_err(io::Error::other)?, 16).map_err(io::Error::other)
            })
            .collect::<io::Result<Vec<_>>>()?;
        let hash = |link: &[u8], chunk: &[u8]| Sha256::new().chain_update(link).chain_update(chunk).finalize();
        if !cur.header.is_empty() && cur.digest != format!("{:x}", hash(&link, &tail)) {
            return Err(io::Error::other(format!(
                "{name}: indexed prefix changed under the same header"
            )));
        }
        cur.header = header;
        cur.stopped = None;
        let mut csv = csv_core::Reader::new();
        loop {
            raw.clear();
            input.read_until(b'\n', &mut raw)?;
            if !raw.ends_with(b"\n") {
                break;
            }
            self.line(&mut cur, &String::from_utf8_lossy(&raw), &mut csv)?;
            if cur.stopped.is_some() {
                break;
            }
            cur.offset += raw.len() as u64;
            tail.extend_from_slice(&raw);
            while tail.len() >= BLOCK {
                link = hash(&link, &tail[..BLOCK]).to_vec();
                tail.drain(..BLOCK);
            }
        }
        cur.link = link.iter().map(|b| format!("{b:02x}")).collect();
        cur.digest = format!("{:x}", hash(&link, &tail));
        let failure = cur
            .stopped
            .as_ref()
            .map(|s| format!("{name}: stopped at an unknown layout {s}"));
        self.files.insert(name, cur);
        Ok(failure)
    }
}

fn update(path: &Path, logs: &Path) -> io::Result<()> {
    fs::create_dir_all(path.parent().unwrap())?;
    let lock = fs::File::options()
        .write(true)
        .create(true)
        .truncate(false)
        .open(path.with_extension("json.lock"))?;
    lock.try_lock()?;
    if !logs.try_exists()? {
        return Ok(());
    }
    let mut index = Index::load(path)?;
    let mut paths = Vec::new();
    for entry in fs::read_dir(logs)? {
        let entry = entry?;
        let name = entry.file_name();
        let s = name.to_string_lossy();
        if s.starts_with("WoWCombatLog") && s.ends_with(".txt") {
            paths.push(entry.path());
        }
    }
    if paths.is_empty() {
        return Ok(());
    }
    paths.sort();
    let mut errors = Vec::new();
    for p in paths {
        if let Some(e) = index.fold(&p)? {
            errors.push(e);
        }
    }
    replace_file(path, serde_json::to_vec(&index)?)?;
    if errors.is_empty() {
        Ok(())
    } else {
        Err(io::Error::other(errors.join("\n")))
    }
}

pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let path = wow_companion_settings::resolve_dir()?.join("combatlog/read.json");
    match args {
        [a] if a == "read" => {
            let settings = wow_companion_settings::Settings::load();
            let client = settings
                .get("addons")
                .and_then(|a| wow_companion_settings::client_dir(Path::new(a)))
                .ok_or_else(|| io::Error::other("no client installed"))?;
            update(&path, &client.join("Logs"))?;
        }
        [a] if a == "status" => {
            let index = Index::load(&path)?;
            println!("{} indexed combat log files", index.files.len());
            for (name, c) in index.files {
                println!(
                    "{name}: {} bytes read, layout {:?}, advanced {}, {} units alive, {}",
                    c.offset,
                    c.version,
                    c.advanced,
                    c.units.len(),
                    c.stopped.as_deref().unwrap_or("read")
                );
            }
            println!(
                "kept: {} creatures, {} kills, {} with health ({})",
                index.creatures.len(),
                index.creatures.values().map(|c| c.kills).sum::<u64>(),
                index
                    .creatures
                    .values()
                    .filter(|c| !c.sums.is_empty() || !c.health.is_empty())
                    .count(),
                path.display()
            );
        }
        [a, rest @ ..] if a == "creature" && !rest.is_empty() => {
            let query = rest.join(" ").to_lowercase();
            let mut found = false;
            for (id, mut c) in Index::load(&path)?.creatures {
                let name = c.name.as_deref().unwrap_or("?");
                if id != query && name.to_lowercase() != query {
                    continue;
                }
                found = true;
                println!("{name} ({id}): {} kills seen", c.kills);
                if c.health.is_empty() && c.sums.is_empty() {
                    println!("  health: not known");
                }
                let mut health: Vec<_> = c.health.into_iter().collect();
                health.sort_by_key(|&(_, n)| std::cmp::Reverse(n));
                for (hp, n) in health {
                    println!("  health, read in the advanced log: {hp} ({n} units)");
                }
                if !c.sums.is_empty() {
                    c.sums.sort_unstable();
                    let n = c.sums.len();
                    let median = c.sums[n / 2].midpoint(c.sums[(n - 1) / 2]);
                    println!(
                        "  estimated health over {n} kills followed from full: median {median}, from {} to {}",
                        c.sums[0],
                        c.sums[n - 1]
                    );
                }
                let mut spells: Vec<_> = c.spells.into_iter().collect();
                spells.sort_by_key(|(_, s)| std::cmp::Reverse(s.1 + s.2 + s.3));
                for (sid, (spell, begun, casts, auras)) in spells {
                    println!("  {spell} ({sid}): {begun} begun / {casts} casts / {auras} auras");
                }
            }
            if !found {
                return Err(io::Error::other(format!(
                    "no creature {query:?} in the combat logs read"
                )));
            }
        }
        _ => return Err(io::Error::other("combatlog read | status | creature ID_OR_NAME")),
    }
    Ok(())
}
const TICK: Duration = Duration::from_secs(300);

pub fn start() {
    thread::spawn(|| {
        let mut was = false;
        let mut said = String::new();
        loop {
            let game = platform::process_count("Wow.exe") > 0;
            if game || was {
                let failed = command(&["read".into()])
                    .err()
                    .map(|e| e.to_string())
                    .unwrap_or_default();
                if failed != said {
                    for line in failed.lines() {
                        crate::logfile::failed(&format!("combat log: {line}"));
                    }
                    said = failed;
                }
            }
            was = game;
            thread::sleep(TICK);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    const HEADER: &str = "12/2/2026 20:31:03.123-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,PROJECT_ID,18\n";
    const MOB: &str = "Creature-0-1-2-3-100-0000,\"Kobold, the Vermin\",0xa48,0";
    const PLAYER: &str = "Player-1-AB,Player,0x511,0";

    #[test]
    fn complete_lines_generations_and_atomicity() -> io::Result<()> {
        let tmp = tempfile::tempdir()?;
        let path = tmp.path().join("read.json");
        let log = tmp.path().join("WoWCombatLog.txt");
        let read = || update(&path, tmp.path());
        let raw = format!(
            "{HEADER}{}x  SWING_DAMAGE,{PLAYER},{MOB},1000,0,100\nx  SPELL_HEAL,{PLAYER},{MOB},2061,Heal,2,150,0,50\nx  UNIT_DIED,{PLAYER},{MOB}",
            "x".repeat(BLOCK)
        );
        fs::write(&log, &raw)?;
        read()?;
        let index = Index::load(&path)?;
        let cursor = &index.files["WoWCombatLog.txt"];
        let bytes = &raw.as_bytes()[..cursor.offset as usize];
        let expected = Sha256::new()
            .chain_update(Sha256::digest(&bytes[..BLOCK]))
            .chain_update(&bytes[BLOCK..])
            .finalize();
        assert_eq!(cursor.digest, format!("{expected:x}"));
        assert!(index.creatures.is_empty());
        let whole = format!("{raw}\n");
        fs::write(&log, &whole)?;
        read()?;
        read()?;
        let c = &Index::load(&path)?.creatures["100"];
        assert_eq!(c.sums, [800]);
        assert_eq!(c.name.as_deref(), Some("Kobold, the Vermin"));
        let snapshot = fs::read(&path)?;
        fs::write(&log, HEADER)?;
        assert!(read().is_err());
        fs::write(&log, whole.replace("1000,0", "1200,0"))?;
        assert!(read().is_err());
        assert_eq!(fs::read(&path)?, snapshot);
        fs::write(&log, whole.replace("20:31", "20:32"))?;
        read()?;
        fs::write(&log, whole)?;
        read()?;
        assert_eq!(Index::load(&path)?.creatures["100"].kills, 2);
        fs::write(&log, HEADER.replace(",22,", ",9,"))?;
        assert!(read().is_err());
        assert_eq!(Index::load(&path)?.files["WoWCombatLog.txt"].offset, 0);
        let lock = fs::File::options().write(true).open(path.with_extension("json.lock"))?;
        lock.try_lock()?;
        assert!(read().is_err());
        Ok(())
    }

    #[test]
    fn position_owner_uses_its_own_control_flags() {
        let creature = "Creature-0-1-1-1-7-0001";
        let vehicle = "Vehicle-0-1-1-1-8-0001";
        for (owner, flags, expected) in [
            (creature, "0x1101", None),
            (creature, "0xa48", Some("7")),
            (vehicle, "0xa48", None),
            (creature, "nil", None),
        ] {
            let fields = ["SPELL_CAST_SUCCESS", creature, "x", flags, "0", vehicle, "x", "0x1101", "0"];
            assert_eq!(actor(&fields, owner), expected);
        }
    }

    #[test]
    fn spells_health_control_and_utc_casts() -> io::Result<()> {
        let tmp = tempfile::tempdir()?;
        let mut index = Index::load(&tmp.path().join("read.json"))?;
        let mut c = Cursor::default();
        let mut csv = csv_core::Reader::new();
        let mut line = |text: &str| index.line(&mut c, text, &mut csv);
        line(&HEADER.replace("ENABLED,0", "ENABLED,1"))?;
        for flags in ["0x1101", "0x300", "0", "nil", "0xa48", "0xa48"] {
            let mob = MOB.replace("0xa48", flags);
            line(&format!(
                "x  SPELL_CAST_SUCCESS,{mob},{PLAYER},3,Ice,1,Creature-0-1-2-3-100-0000,0,10,500\n"
            ))?;
        }
        let cast = format!("12/2/2026 20:31:03.123-5  SPELL_CAST_SUCCESS,{PLAYER},{MOB},5,Craft,1,0\n");
        line(&cast)?;
        line(&cast.replace("SUCCESS", "FAILED").replace(",5,Craft", ",6,Craft"))?;
        line(&HEADER.replace("PROJECT_ID,18", "PROJECT_ID,1"))?;
        line(&cast.replace(",5,Craft", ",7,Craft"))?;
        assert_eq!(index.casts, Map::from([("5".into(), "2026-12-03".into())]));
        assert_eq!(index.creatures["100"].health[&500], 1);
        assert_eq!(index.creatures["100"].spells["3"], ("Ice".into(), 0, 2, 0));
        assert_eq!(day("1/1/2026 00:00:00.000+2").unwrap(), "2025-12-31");
        Ok(())
    }
}
