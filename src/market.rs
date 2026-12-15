//! The auction house scans the Market addon saves (addon/WowCompanion_Market),
//! kept for good. The game keeps only the last two scans per house, enough for
//! one comparison. Publish complete batches under numeric filenames, as
//! tools/scans.py reads them.

use crate::savedvars::{self, Lua};
use std::{collections::BTreeMap, fs, io, path::Path};

/// Batches are immutable. Cache only their IDs and derive membership from
/// the committed files on each save, so a partial publish cannot hide a scan.
pub(crate) type Index = BTreeMap<u64, Vec<String>>;

pub(crate) fn keep(account: &crate::context::Account, index: &mut Index) -> io::Result<Vec<String>> {
    let Some(save) = account.save("WowCompanion_Market")? else { return Ok(vec![]) };
    let seconds = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_err(io::Error::other)?.as_secs();
    archive(index, &wow_companion_settings::made_dir()?.join("market"), &savedvars::read(&save)?, seconds)
}

fn archive(index: &mut Index, dir: &Path, text: &str, mut generation: u64) -> io::Result<Vec<String>> {
    fs::create_dir_all(dir)?;
    let lock = fs::File::options().read(true).write(true).create(true).truncate(false).open(dir.join("write.lock"))?;
    lock.lock()?;
    let mut kept = std::collections::BTreeSet::new();
    let invalid = || io::Error::new(io::ErrorKind::InvalidData, "invalid Market scans");
    for entry in fs::read_dir(dir)? {
        let path = entry?.path();
        if !path.extension().is_some_and(|ext| ext == "lua") { continue }
        let n = path.file_stem().and_then(|s| s.to_str()?.parse::<u64>().ok()).ok_or_else(invalid)?;
        generation = generation.max(n.checked_add(1).ok_or_else(invalid)?);
        let batch = match index.entry(n) {
            std::collections::btree_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::btree_map::Entry::Vacant(e) => {
                let text = savedvars::read(&path)?;
                e.insert(scans(&text).ok_or_else(invalid)?.into_iter().map(|(id, _)| id).collect())
            }
        };
        kept.extend(batch.iter().cloned());
    }
    let mut ids = vec![];
    let mut out = String::from("WowCompanionMarketDB = {\n[\"scans\"] = {\n");
    for (id, scan) in scans(text).ok_or_else(invalid)? {
        if id.is_empty() { return Err(invalid()) }
        if kept.insert(id.clone()) {
            ids.push(id);
            out.push_str(scan);
            out.push_str(",\n");
        }
    }
    if !ids.is_empty() {
        out.push_str("},\n}\n");
        wow_companion_settings::replace_file(dir.join(format!("{generation}.lua")), out)?;
        index.insert(generation, ids.clone());
    }
    Ok(ids)
}

/// Every Market scan with its original Lua text, after the entire save parses.
fn scans(text: &str) -> Option<Vec<(String, &str)>> {
    let mut found = Vec::new();
    savedvars::assignments(text, |name, db| {
        if name != "WowCompanionMarketDB" { return Lua::parse(db).map(|(_, end)| end) }
        savedvars::table(db, &mut |key, value| {
            if key != Some(Lua::Text("scans".into())) { return Lua::parse(value).map(|(_, end)| end) }
            savedvars::table(value, &mut |_, start| {
                let (scan, end) = Lua::parse(start)?;
                found.push((scan.text_of("id"), &start[..start.len() - end.len()]));
                Ok(end)
            })
        })
    }).ok()?;
    Some(found)
}

#[cfg(test)]
mod tests {
    #[test]
    fn two_batches_in_one_second_survive_and_replay_is_idempotent() {
        let dir = std::env::temp_dir().join(format!("wc-market-{}", std::process::id()));
        let keep = |id| super::archive(&mut super::Index::new(), &dir, &format!(r#"WowCompanionMarketDB = {{["scans"]={{{{["id"]="{id}"}}}}}}"#), 42).unwrap();
        assert_eq!(keep("first"), ["first"]);
        assert_eq!(keep("second"), ["second"]);
        assert!(keep("first").is_empty());
        assert!(dir.join("42.lua").is_file() && dir.join("43.lua").is_file());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn finds_every_scan_whole() {
        let save = "WowCompanionMarketDB = {\n[\"prices\"] = {\n[\"id\"] = \"not a scan\",\n},\n[\"scans\"] = {\n{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}, -- [1]\n{\n[\"id\"] = \"Neutral@200\",\n}, -- [2]\n},\n}\n";
        assert!(super::scans(&format!("{save}OtherDB = {{")).is_none());
        let found = super::scans(save).unwrap();
        assert_eq!(found[0], ("Horde@100".to_string(), "{\n[\"id\"] = \"Horde@100\",\n[\"items\"] = {\n[7] = \"1,2,3\",\n},\n}"));
        assert_eq!(found[1].0, "Neutral@200");
        assert_eq!(found.len(), 2);
    }
}
