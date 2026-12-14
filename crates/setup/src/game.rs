//! Where WoW: Forever is installed, as Blizzard's Battle.net app records it, and the
//! game folder a player names turned into the client folder and its AddOns.
//!
//! The record is Battle.net's `%ProgramData%\Battle.net\Agent\product.db`, a protobuf
//! `Database` whose field 1 is each installed product: field 2 its product code
//! (`wowf` is Forever, as the client's own `.build.info` names it) and field 3 its
//! user settings, whose field 1 is the install root (`S:/World of Warcraft`) and
//! field 13 the game's folder in it (`_forever_`).

use std::path::{Path, PathBuf};

/// Forever's product code.
const FOREVER: &str = "wowf";
/// The game's executable in its client folder.
pub const EXE: &str = "Wow.exe";

/// Every Forever client folder Battle.net records that holds the game.
pub fn found() -> Vec<PathBuf> {
    let Some(data) = std::env::var_os("ProgramData") else {
        return Vec::new();
    };
    let db = Path::new(&data).join("Battle.net").join("Agent").join("product.db");
    let Ok(bytes) = std::fs::read(&db) else {
        return Vec::new();
    };
    installs(&bytes).into_iter().filter_map(|dir| client(&dir)).collect()
}

/// The client folders of the Forever installs in a product.db.
fn installs(db: &[u8]) -> Vec<PathBuf> {
    let mut found = Vec::new();
    for (field, product) in fields(db) {
        let (1, Value::Bytes(product)) = (field, product) else { continue };
        let mut code = None;
        let (mut root, mut folder) = (None, None);
        for (field, value) in fields(product) {
            match (field, value) {
                (2, Value::Bytes(text)) => code = std::str::from_utf8(text).ok(),
                (3, Value::Bytes(settings)) => {
                    for (field, value) in fields(settings) {
                        match (field, value) {
                            (1, Value::Bytes(text)) => root = std::str::from_utf8(text).ok(),
                            (13, Value::Bytes(text)) => folder = std::str::from_utf8(text).ok(),
                            _ => {}
                        }
                    }
                }
                _ => {}
            }
        }
        if let (Some(FOREVER), Some(root), Some(folder)) = (code, root, folder) {
            let client = PathBuf::from(root.replace('/', "\\")).join(folder);
            if !found.contains(&client) {
                found.push(client);
            }
        }
    }
    found
}

/// The client folder of a game folder the player named: the folder holding the
/// game's executable, or the one holding Forever's `_forever_` folder.
pub fn client(game: &Path) -> Option<PathBuf> {
    if !game.is_absolute() { return None }
    [game.join("_forever_"), game.to_path_buf()].into_iter().find(|dir|
        dir.file_name().is_some_and(|n| n.eq_ignore_ascii_case("_forever_")) && dir.join(EXE).is_file()
            && active_build(dir).is_some())
}

fn active_build(client: &Path) -> Option<String> {
    let manifest = std::fs::read_to_string(client.parent()?.join(".build.info")).ok()?;
    let mut lines = manifest.trim_start_matches('\u{feff}').lines();
    let fields: Vec<_> = lines.next()?.split('|').map(|s| s.split('!').next().unwrap()).collect();
    let column = |key| fields.iter().position(|&field| field == key);
    let (product, active, version) = (column("Product")?, column("Active")?, column("Version")?);
    let mut builds = lines.filter_map(|line| {
        let get = |index| line.split('|').nth(index);
        (get(product) == Some(FOREVER) && get(active) == Some("1")).then(|| get(version))?
    });
    let build = builds.next()?.to_owned();
    (!build.is_empty() && builds.next().is_none()).then_some(build)
}

pub fn readiness(client: &Path) -> std::io::Result<String> {
    let accounts = client.join("WTF/Account");
    let mut count = 0;
    if accounts.try_exists()? {
        for account in std::fs::read_dir(accounts)? {
            if account?.path().join("SavedVariables/WowCompanion_Link.lua").try_exists()? { count += 1; }
        }
    }
    let status = match count {
        0 => "First login. Use /reload once to save the Link identity.",
        1 => "One Link save. Use /reload after installing.",
        _ => "Multiple Link saves. Tied saves prevent selection. Live progress needs a single account.",
    };
    Ok(format!("{status} Forever {}. Optional progress needs 1.60.1.71346, one matching running game and a prepared bank. Run Doctor to check. Local browsing works offline.", active_build(client).unwrap_or_default()))
}

/// The AddOns folder of a client folder (made by install when a fresh game has none).
pub fn addons(client: &Path) -> PathBuf {
    client.join("Interface").join("AddOns")
}

/// The client folder an AddOns folder belongs to.
pub fn of_addons(addons: &Path) -> Option<&Path> {
    addons.parent()?.parent()
}

enum Value<'a> {
    Number,
    Bytes(&'a [u8]),
}

/// A protobuf message's fields in order, as far as they parse.
fn fields(mut data: &[u8]) -> Vec<(u64, Value<'_>)> {
    fn varint(data: &mut &[u8]) -> Option<u64> {
        let mut value = 0u64;
        for shift in (0..64).step_by(7) {
            let (&byte, rest) = data.split_first()?;
            *data = rest;
            value |= u64::from(byte & 0x7f) << shift;
            if byte & 0x80 == 0 {
                return Some(value);
            }
        }
        None
    }
    let mut out = Vec::new();
    while !data.is_empty() {
        let Some(key) = varint(&mut data) else { break };
        let value = match key & 7 {
            0 => varint(&mut data).map(|_| Value::Number),
            1 | 5 => {
                let size = if key & 7 == 1 { 8 } else { 4 };
                data.split_at_checked(size).map(|(_, rest)| {
                    data = rest;
                    Value::Number
                })
            }
            2 => varint(&mut data).and_then(|len| usize::try_from(len).ok()).and_then(|len| data.split_at_checked(len)).map(
                |(bytes, rest)| {
                    data = rest;
                    Value::Bytes(bytes)
                },
            ),
            _ => None,
        };
        let Some(value) = value else { break };
        out.push((key >> 3, value));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn field(number: u64, bytes: &[u8]) -> Vec<u8> {
        let mut out = vec![(number << 3 | 2) as u8];
        out.push(bytes.len() as u8);
        out.extend_from_slice(bytes);
        out
    }

    fn product(code: &str, root: &str, folder: &str) -> Vec<u8> {
        let mut settings = field(1, root.as_bytes());
        settings.extend([0x18, 0x00]); // a number field between
        settings.extend(field(13, folder.as_bytes()));
        let mut product = field(1, code.as_bytes());
        product.extend(field(2, code.as_bytes()));
        product.extend(field(3, &settings));
        field(1, &product)
    }

    #[test]
    fn forever_installs_are_read_from_battle_nets_record_and_others_are_not() {
        let mut db = product("wow", "D:/World of Warcraft", "_retail_");
        db.extend(product("wowf", "S:/World of Warcraft", "_forever_"));
        db.extend([0x10, 0x05]);
        assert_eq!(installs(&db), vec![PathBuf::from(r"S:\World of Warcraft\_forever_")]);
        // a record cut short reads what came before the cut
        assert_eq!(installs(&db[..db.len() / 2]), Vec::<PathBuf>::new());
    }

    #[test]
    fn a_game_folder_is_the_client_or_the_folder_holding_forever() {
        let root = std::env::temp_dir().join(format!("wc-game-{}", std::process::id()));
        let client = root.join("_forever_");
        std::fs::create_dir_all(&client).unwrap();
        std::fs::write(root.join(EXE), b"other product").unwrap();
        assert_eq!(super::client(&root), None);
        std::fs::write(client.join(EXE), b"").unwrap();
        let manifest = root.join(".build.info");
        std::fs::write(&manifest, "Product!STRING:0|Active|Version\nwow|1|123\n").unwrap();
        assert_eq!(super::client(&root), None);
        std::fs::write(manifest, "Product!STRING:0|Active|Version\nwowf|1|123\n").unwrap();
        assert!(readiness(&client).unwrap().starts_with("First login"));
        for account in ["A", "B"] {
            let saved = client.join("WTF/Account").join(account).join("SavedVariables");
            std::fs::create_dir_all(&saved).unwrap();
            std::fs::write(saved.join("WowCompanion_Link.lua"), "").unwrap();
        }
        assert!(readiness(&client).unwrap().starts_with("Multiple"));
        assert_eq!(super::client(&root), Some(client.clone()));
        assert_eq!(super::client(&client), Some(client.clone()));
        assert_eq!(of_addons(&addons(&client)), Some(client.as_path()));
        std::fs::remove_dir_all(&root).unwrap();
    }
}
