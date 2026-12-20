//! The player's private trading terminology must never appear in a release.

#[macro_use]
extern crate wc_tickets;

use base64::{Engine, engine::general_purpose::STANDARD};
use flate2::{Decompress, FlushDecompress, Status};
use regex::Regex;
use std::{fs, path::Path, process::Command};

fn compressed(data: &[u8]) -> bool {
    let mut decoder = Decompress::new(true);
    loop {
        let input = &data[decoder.total_in() as usize..];
        match decoder.decompress(input, &mut [0; 8192], FlushDecompress::None) {
            Ok(Status::StreamEnd) => return true,
            Ok(Status::Ok) => (),
            _ => return false,
        }
    }
}

#[test]
fn only_complete_streams_are_exempt() {
    let empty = [120, 156, 3, 0, 0, 0, 0, 1];
    assert!(compressed(&empty));
    assert!(!compressed(&empty[..7]));
}

#[test]
fn private_trading_terms_stay_out_of_shipped_text() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let manifest = "$ErrorActionPreference='Stop'; . ./packaging/shipped.ps1; \
        (Get-ShippedFiles $PWD).From";
    let result = Command::new("powershell")
        .current_dir(&root)
        .args(["-NoProfile", "-Command", manifest])
        .output()
        .unwrap();
    assert!(result.status.success(), "{result:?}");
    let files = String::from_utf8(result.stdout).unwrap();
    assert!(!files.is_empty());
    let word = Regex::new(r"(?i)\bfunds?\b").unwrap();
    let literal = Regex::new(r#""([A-Za-z0-9+/=]+)""#).unwrap();
    let paths: Vec<&str> = files.lines().collect();
    wc_tickets::par_for_each(&paths, usize::MAX, |&path| {
        // Client item names and recorded quest text are the game's own words.
        if path == "addon/WowCompanion_Items/Data.lua" || path.starts_with("addon/Compendium_EGLink/Data_questText_") {
            return;
        }
        let bytes = fs::read(root.join(path)).unwrap();
        let Ok(text) = std::str::from_utf8(&bytes) else { return };
        if !word.is_match(text) {
            return;
        }
        for (i, line) in text.lines().enumerate() {
            if !word.is_match(line) {
                continue;
            }
            // Compressed map literals are binary. Decode before excluding any match.
            let words = literal.replace_all(line, |m: &regex::Captures<'_>| {
                if STANDARD.decode(&m[1]).is_ok_and(|data| compressed(&data)) {
                    String::from("\"\"")
                } else {
                    m[0].to_owned()
                }
            });
            assert!(
                !word.is_match(&words),
                "{path}:{} contains private trading terminology",
                i + 1
            );
        }
    });
}
