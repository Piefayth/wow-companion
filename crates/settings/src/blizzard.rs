//! Blizzard's API client for the auction data (docs/proposals/auction-api.md):
//! `%LOCALAPPDATA%\wow-companion\blizzard.toml`, written by the setup window and read by
//! `tools/auctions.py` (its `settings`), which the watcher (`start`) runs while the file
//! exists (src/auctions.rs). This PC only: the secret is never logged or shown.

use std::{fs, io, path::PathBuf};

use crate::Settings;

/// The file's keys, in the order written: the client's ID and secret (develop.battle.net),
/// the API region and the ruleset of the player's realm.
pub const KEYS: [&str; 4] = ["client_id", "client_secret", "region", "ruleset"];

/// Blizzard's API regions (the game's Config.wtf names its own as `portal`).
pub const REGIONS: [&str; 4] = ["us", "eu", "kr", "tw"];

/// Forever's rulesets: their ids in the API and their names in the game's realm list.
pub const RULESETS: [(&str, &str); 4] = [("2", "Normal"), ("1", "PvP"), ("3", "Roleplay"), ("15", "Roleplay PvP")];

pub fn path() -> Option<PathBuf> {
    Some(Settings::path()?.with_file_name("blizzard.toml"))
}

/// The client as the file has it, or none yet.
pub fn load() -> Settings {
    path().and_then(|path| fs::read_to_string(path).ok()).and_then(|text| Settings::parse(&text).ok()).unwrap_or_default()
}

/// Whether the file holds a whole client, every key set: the auction data is fetched.
pub fn is_set() -> bool {
    let client = load();
    KEYS.iter().all(|key| client.get(key).is_some())
}

pub fn save(client: &Settings) -> io::Result<PathBuf> {
    let path = path().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    fs::write(&path, render(client))?;
    Ok(path)
}

fn render(client: &Settings) -> String {
    let mut out = String::from("# Blizzard's API client for the auction data, this PC only (the setup window writes this)\n");
    for key in KEYS {
        if let Some(value) = client.get(key) {
            out.push_str(&format!("{key} = \"{value}\"\n"));
        }
    }
    out
}

/// The API region the game connects to: `SET portal "US"` in the client folder's
/// WTF\Config.wtf, when it names one of REGIONS.
pub fn region_of_game(client: &std::path::Path) -> Option<&'static str> {
    let text = fs::read_to_string(client.join("WTF").join("Config.wtf")).ok()?;
    let portal = text.lines().find_map(|line| line.trim().strip_prefix("SET portal "))?.trim().trim_matches('"').to_lowercase();
    REGIONS.into_iter().find(|region| *region == portal)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_what_auctions_py_reads() {
        let mut client = Settings::default();
        for (key, value) in [("ruleset", "2"), ("client_id", "made-up-id"), ("client_secret", "made-up-secret"), ("region", "us")] {
            client.set(key, value);
        }
        let text = render(&client);
        assert!(text.ends_with(
            "client_id = \"made-up-id\"\nclient_secret = \"made-up-secret\"\nregion = \"us\"\nruleset = \"2\"\n"
        ));
        assert_eq!(Settings::parse(&text).unwrap(), Settings::parse(&render(&Settings::parse(&text).unwrap())).unwrap());
    }

    #[test]
    fn the_region_is_the_game_s_portal() {
        let client = std::env::temp_dir().join(format!("wc-portal-{}", std::process::id()));
        fs::create_dir_all(client.join("WTF")).unwrap();
        fs::write(client.join("WTF").join("Config.wtf"), "SET textLocale \"enUS\"\nSET portal \"EU\"\n").unwrap();
        assert_eq!(region_of_game(&client), Some("eu"));
        fs::write(client.join("WTF").join("Config.wtf"), "SET portal \"XX\"\n").unwrap();
        assert_eq!(region_of_game(&client), None);
        fs::remove_dir_all(&client).unwrap();
    }
}
