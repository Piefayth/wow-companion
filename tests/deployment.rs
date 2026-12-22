//! Exercise orch's installed status against the real installer in a disposable game.
#[macro_use]
extern crate wc_tickets;

#[path = "../.orch/src/addon.rs"]
pub mod addon;

use serde_json::json;
use std::{fs, io, process::Command};
use wow_companion_settings::{DATA_DIR, SOURCE_EXE, Settings};

#[test]
fn addon_status_tracks_completed_installs_across_failure_and_retry() -> io::Result<()> {
    let tmp = tempfile::tempdir()?;
    let root = tmp.path();
    let addons = root.join("game/Interface/AddOns");
    let data = root.join("data");
    fs::create_dir(&data)?;
    let report = || addon::report(&data);
    assert!(report().is_err());
    let mut settings = Settings::default();
    settings.set("agent", "off");
    settings.set("addons", addons.to_str().unwrap());
    fs::write(data.join("settings.toml"), settings.render())?;
    let missing = json!({"live": [], "working": false, "line": "Missing or incomplete install"});
    assert_eq!(report()?, missing);

    fs::create_dir(root.join("agent"))?;
    fs::write(root.join("agent/rules.md"), "")?;
    for name in ["WowCompanion", "WowCompanion_Agent", "WowCompanion_Link", "WowCompanion_Mailbox", "Harvest_Checklist", "WowCompanion_Market"] {
        let dir = root.join("addon").join(name);
        fs::create_dir_all(&dir)?;
        fs::write(dir.join(format!("{name}.toc")), "## Interface: 16001\n## Group: WowCompanion\n")?;
    }
    let git = |args: &[&str]| {
        let out = Command::new("git").current_dir(root)
            .args(["-c", "user.email=test@example.org", "-c", "user.name=test"])
            .args(args).output().unwrap();
        assert!(out.status.success(), "{out:?}");
        String::from_utf8(out.stdout).unwrap().trim().to_owned()
    };
    git(&["init", "-q"]);
    git(&["add", "addon"]);
    git(&["commit", "-qm", "first"]);
    let install = |success| -> io::Result<()> {
        let out = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
            .env(DATA_DIR, &data).env(SOURCE_EXE, root.join("wow-companion.exe"))
            .current_dir(root).arg("install").arg(&addons).output()?;
        assert_eq!(out.status.success(), success, "{out:?}");
        Ok(())
    };
    let installed = |id: &str| json!({"live": [id], "working": true, "line": format!("Installed {}", &id[..10])});
    let first = git(&["rev-parse", "HEAD"]);
    install(true)?;
    fs::write(root.join("addon/WowCompanion/update.lua"), "return 2")?;
    install(true)?;
    assert!(!addons.join("WowCompanion/update.lua").try_exists()?);
    git(&["add", "addon"]);
    install(false)?;
    assert_eq!(report()?, installed(&first));
    git(&["commit", "-qm", "second"]);
    assert_eq!(report()?, installed(&first));

    // Git can report a clean checkout with a tracked file absent.
    let source = "addon/WowCompanion/update.lua";
    git(&["update-index", "--skip-worktree", source]);
    fs::remove_file(root.join(source))?;
    assert!(git(&["status", "--porcelain", "--untracked-files=no"]).is_empty());
    install(false)?;
    assert_eq!(report()?, installed(&first));
    git(&["update-index", "--no-skip-worktree", source]);
    git(&["restore", source]);

    // Block the final mailbox seed after the new files have already been copied.
    let mail = addons.join("WowCompanion_Mailbox/Mail.lua");
    let stamp = addons.join("WowCompanion_Link/Build.lua");
    let saved = root.join("Mail.lua");
    fs::rename(&mail, &saved)?;
    fs::create_dir(&mail)?;
    install(false)?;
    assert_eq!(fs::read_to_string(addons.join("WowCompanion/update.lua"))?, "return 2");
    assert!(!stamp.try_exists()?);
    fs::remove_dir(&mail)?;
    fs::rename(saved, &mail)?;
    assert_eq!(report()?, missing);
    install(true)?;
    let second = installed(&git(&["rev-parse", "HEAD"]));
    assert_eq!(report()?, second);
    fs::write(&mail, "WowCompanion_Mail = { live = true }")?;
    assert_eq!(report()?, second);
    let inventory = addons.join("WowCompanion_Link/Install.json");
    let bytes = fs::read(&inventory)?;
    let mut entries: Vec<serde_json::Value> = serde_json::from_slice(&bytes)?;
    entries.pop().unwrap();
    fs::write(&inventory, serde_json::to_vec(&entries)?)?;
    assert!(report().unwrap_err().to_string().contains("inventory"));
    fs::write(&inventory, bytes)?;
    let update = addons.join("WowCompanion/update.lua");
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        let _held = fs::File::options().read(true).share_mode(0).open(&update)?;
        assert!(report().unwrap_err().to_string().contains("update.lua"));
    }
    let modified = fs::metadata(&update)?.modified()?;
    fs::write(&update, "return 3")?;
    fs::File::options().write(true).open(&update)?.set_modified(modified)?;
    assert_eq!(report()?, missing);
    fs::write(&update, "return 2")?;
    assert_eq!(report()?, second);
    fs::write(&update, "return")?;
    assert_eq!(report()?, missing);
    fs::remove_file(update)?;
    assert_eq!(report()?, missing);
    fs::write(stamp, "truncated")?;
    assert!(report().is_err());
    Ok(())
}
