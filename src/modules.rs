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
pub fn dir() -> PathBuf {
    crate::data::dir().join("modules")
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
    crate::data::check_ready()?;
    let dir = dir();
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
    let installed = addons.map(|addons| addons.join(crate::context::AGENT).join("Modules.lua"));
    regenerate_checked(crate::data::check_ready(), &dir(), &generated_in_repo(), installed.as_deref(), rev)
}

fn regenerate_checked(
    ready: io::Result<()>,
    modules_dir: &Path,
    repo_file: &Path,
    installed_file: Option<&Path>,
    rev: u64,
) -> io::Result<()> {
    ready?;
    let lua = render(&read_all(modules_dir)?, rev);
    wow_companion_settings::replace_file(repo_file, lua.as_bytes())?;
    if let Some(installed) = installed_file {
        wow_companion_settings::replace_file(installed, lua.as_bytes())?;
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

    #[test]
    fn regenerate_refuses_to_wipe_modules_while_legacy_data_is_unmigrated_and_restores_after_migration() {
        let root = std::env::temp_dir().join(format!("wc-modules-guard-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let data_home = root.join("data-home");
        let program = root.join("program");
        let legacy_modules = crate::data::player_dir_in(&program).join("modules");
        let repo_out = root.join("repo").join("Modules.lua");
        let installed_out = root.join("addons").join("Modules.lua");
        fs::create_dir_all(&data_home).unwrap();
        fs::create_dir_all(&legacy_modules).unwrap();
        fs::create_dir_all(repo_out.parent().unwrap()).unwrap();
        fs::create_dir_all(installed_out.parent().unwrap()).unwrap();
        fs::write(legacy_modules.join("MenuWheel.lua"), "local M = WC.Module('MenuWheel')\n").unwrap();
        fs::write(&repo_out, "-- existing repo modules\n").unwrap();
        fs::write(&installed_out, "-- existing installed modules\n").unwrap();

        let active_modules = crate::data::player_dir_in(&data_home).join("modules");
        // Unmigrated legacy data: regenerate must fail and preserve existing Modules.lua files.
        let err = regenerate_checked(
            crate::data::check_ready_in(&data_home, &program),
            &active_modules,
            &repo_out,
            Some(&installed_out),
            7,
        )
        .unwrap_err();
        assert!(err.to_string().contains("legacy player data"), "{err}");
        assert_eq!(fs::read_to_string(&repo_out).unwrap(), "-- existing repo modules\n");
        assert_eq!(fs::read_to_string(&installed_out).unwrap(), "-- existing installed modules\n");

        // After migration: regenerate writes MenuWheel into both repo and installed Modules.lua.
        crate::data::migrate_legacy_in(&data_home, &program).unwrap();
        regenerate_checked(
            crate::data::check_ready_in(&data_home, &program),
            &active_modules,
            &repo_out,
            Some(&installed_out),
            7,
        )
        .unwrap();
        for out in [&repo_out, &installed_out] {
            let text = fs::read_to_string(out).unwrap();
            assert!(text.contains("rev = 7"), "{text}");
            assert!(text.contains("[\"MenuWheel\"]"), "{text}");
            assert!(text.contains("WC.Module('MenuWheel')"), "{text}");
        }
        let _ = fs::remove_dir_all(&root);
    }
}
