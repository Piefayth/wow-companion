//! Modules live as files.
//!
//! A module is Lua the agent wants run at every login. Each one is
//! `player/modules/<Name>.lua`, in the player's data (src/data.rs, committed after
//! every run), the source of truth: the addon's
//! SavedVariables, written only at a reload or logout, keep no history, are lost
//! in a crash, and reach the agents only at the next export.
//! Every change regenerates `addon/WowCompanion_Agent/Modules.lua` (gitignored, listed
//! in the .toc, so a /reload rereads it) and copies it into the installed addon. The
//! `module` step is sent too, so a change runs at once without waiting for a reload.
//! The file is the only copy: deleting it removes the module at the next /reload (saved
//! copies outlived their files, 2026-11-28).

use std::{
    fs, io,
    path::{Path, PathBuf},
};

/// `modules/` in the player's data.
pub fn dir() -> io::Result<PathBuf> {
    Ok(crate::data::dir()?.join("modules"))
}

/// The generated file in the companion's folder's copy of the addon.
fn generated_in_repo() -> PathBuf {
    wow_companion_settings::home().join("addon").join(crate::context::AGENT).join("Modules.lua")
}

/// A module name the addon accepts: letters, digits and underscores.
pub fn valid_name(name: &str) -> bool {
    !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
}

/// Apply the ledger's committed module edits together and publish their one generated file.
pub fn apply(addons: &Path, edits: &std::collections::BTreeMap<String, Option<String>>, rev: u64) -> io::Result<()> {
    if edits.is_empty() { return Ok(()); }
    let dir = dir()?;
    fs::create_dir_all(&dir)?;
    for (name, code) in edits {
        if !valid_name(name) { return Err(io::Error::other(format!("{name:?} is not a module name"))); }
        let file = dir.join(format!("{name}.lua"));
        match code {
            Some(code) => wow_companion_settings::replace_file(&file, code.as_bytes())?,
            None => match fs::remove_file(file) {
                Err(err) if err.kind() != io::ErrorKind::NotFound => return Err(err),
                _ => {}
            },
        }
    }
    regenerate(Some(addons), rev)
}

/// Rebuild Modules.lua from `player/modules/`, in the companion's folder and, given the AddOns
/// folder, in the installed addon.
pub fn regenerate(addons: Option<&Path>, rev: u64) -> io::Result<()> {
    regenerate_from(&dir()?, addons, rev)
}

/// Rebuild Modules.lua from an explicit modules directory, in the companion's folder and,
/// given the AddOns folder, in the installed addon.
pub(crate) fn regenerate_from(modules_dir: &Path, addons: Option<&Path>, rev: u64) -> io::Result<()> {
    let lua = render(&read_all(modules_dir)?, rev);
    wow_companion_settings::replace_file(&generated_in_repo(), lua.as_bytes())?;
    if let Some(addons) = addons {
        let installed = addons.join(crate::context::AGENT);
        wow_companion_settings::replace_file(&installed.join("Modules.lua"), lua.as_bytes())?;
    }
    Ok(())
}

/// Every module in a folder, sorted by name.
fn read_all(dir: &Path) -> io::Result<Vec<(String, String)>> {
    let mut all = Vec::new();
    let entries = match fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(all),
        Err(err) => return Err(err),
    };
    for entry in entries {
        let path = entry?.path();
        let Some(name) = path.file_name().and_then(|n| n.to_str()).and_then(|n| n.strip_suffix(".lua")) else {
            continue;
        };
        if valid_name(name) {
            all.push((name.to_string(), fs::read_to_string(&path)?));
        }
    }
    all.sort();
    Ok(all)
}

/// The Lua the addon loads: a table of name to code, each in a long bracket of a
/// level its code never closes.
fn render(modules: &[(String, String)], rev: u64) -> String {
    let mut lua = format!(
        "-- Generated from player/modules/*.lua by the companion (src/modules.rs). Edit those, not this.\n\
         WowCompanion_DiskModules = {{ rev = {rev}, code = {{\n",
    );
    for (name, code) in modules {
        let level = (0..).find(|n| !code.contains(&format!("]{}]", "=".repeat(*n)))).unwrap_or(0);
        let eq = "=".repeat(level);
        // a newline straight after the opening bracket is dropped by Lua, so the
        // code's first line stays its first line
        lua.push_str(&format!("\t[\"{name}\"] = [{eq}[\n{code}]{eq}],\n"));
    }
    lua.push_str("} }\n");
    lua
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_letters_digits_and_underscores() {
        assert!(valid_name("Bags"));
        assert!(valid_name("Make_Room2"));
        assert!(!valid_name(""));
        assert!(!valid_name("../evil"));
        assert!(!valid_name("a b"));
    }

    #[test]
    fn code_that_closes_a_long_bracket_gets_a_longer_one() {
        let lua = render(&[
            ("Plain".to_string(), "print('hi')\n".to_string()),
            ("Tricky".to_string(), "local s = [[x]] .. [=[y]=]\n".to_string()),
        ], 42);
        assert!(lua.contains("rev = 42"));
        assert!(lua.contains("[\"Plain\"] = [[\nprint('hi')\n]],"), "{lua}");
        assert!(lua.contains("[\"Tricky\"] = [==[\nlocal s = [[x]] .. [=[y]=]\n]==],"), "{lua}");
    }

    #[test]
    fn a_folder_reads_sorted_and_skips_other_files() {
        let dir = std::env::temp_dir().join(format!("wc-modules-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("Zed.lua"), "z").unwrap();
        fs::write(dir.join("Alpha.lua"), "a").unwrap();
        fs::write(dir.join("notes.txt"), "n").unwrap();
        fs::write(dir.join("bad name.lua"), "b").unwrap();
        let names: Vec<String> = read_all(&dir).unwrap().into_iter().map(|(n, _)| n).collect();
        assert_eq!(names, ["Alpha", "Zed"]);
        let _ = fs::remove_dir_all(&dir);
    }
}
