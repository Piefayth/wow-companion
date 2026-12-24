//! `wow-companion doctor <AddOns>`: every link of the chain checked in a few
//! seconds, so "is it broken?" is a check rather than a guess. Each line is OK or
//! a problem with what it means; nothing here changes the game. Its links: the
//! game, the companion, the watcher, the auction data, the player's data (its last
//! commit, files changed since), the logs, a restart pending, the ledger and the
//! agent, the inbox and its slots, the bells, the heartbeat, speech and the mic.
//! Run it first when something seems broken.

use std::{fs, path::Path, thread, time::Duration};

fn line(ok: bool, what: &str, detail: &str) {
    println!("{} {what}: {detail}", if ok { "OK     " } else { "PROBLEM" });
}

pub fn run(addons: &Path) -> std::io::Result<()> {
    line(true, "version", wow_companion_settings::VERSION);
    let signals = addons.join(crate::context::LINK).join("Signals");

    let identity = crate::game::identity(addons);
    use crate::game::Identity;
    match identity {
        Identity::None => line(false, "game", "Not running"),
        Identity::Single { .. } => line(true, "game", "Running the selected client"),
        Identity::Multiple => line(false, "game", "Multiple clients. Run only the selected Forever client."),
        Identity::Unknown => line(false, "game", "Cannot verify the running Wow.exe against the selected folder."),
    }
    let session = crate::session::Session::now(addons).ok();
    match &session {
        None => line(false, "account", "Ambiguous or incomplete Link save. Log in and /reload, then restart the companion."),
        Some(s) if s.account.is_none() => line(true, "account", "First login. Use /reload to enable private mail."),
        Some(_) => line(true, "account", "Link save has a mailbox identity."),
    }
    let ready = crate::context::Account::sole(addons).is_ok() && crate::game::supported(addons).unwrap_or(false)
        && matches!(identity, Identity::Single { .. });
    line(ready, "optional progress stream", if ready { "Client matches. Check the stream log for bank readiness." }
        else { "Needs one saved Link account, one matching active Forever client and a prepared bank. Restart after install. Local browsing remains available." });
    // the lock the running companion holds
    let companion = crate::lifecycle::running();
    line(companion, "companion", if companion { "running" } else { "not running: start it with `start` (or `run`)" });
    let watcher = wow_companion_settings::platform::watcher_status();
    line(true, "watcher", &match &watcher {
        Some(status) if !status.is_empty() => format!("running ({status})"),
        Some(_) => "running".into(),
        None => "not running (`start`, or the setup window's Start with Windows)".into(),
    });
    // Blizzard's auction data: the watcher fetches it (src/auctions.rs), its failures
    // go to failures.log, the line below
    if wow_companion_settings::blizzard::is_set() {
        let fetcher = watcher.is_some();
        line(fetcher, "auction data", &format!("last fetched: {}{}", crate::auctions::last(),
            if fetcher { "" } else { "; nothing fetches without the watcher (`start`)" }));
    } else {
        line(true, "auction data", "no client set (the setup window's Auction data)");
    }
    // the unified data home (outside the program folder, off C: when configured)
    match wow_companion_settings::resolve_dir_with_source() {
        Err(err) => line(false, "data home", &err.to_string()),
        Ok((home, source)) => {
            let how = match source {
                wow_companion_settings::DataHomeSource::Env => wow_companion_settings::DATA_DIR,
                wow_companion_settings::DataHomeSource::Configured => wow_companion_settings::DATA_HOME_POINTER,
                wow_companion_settings::DataHomeSource::Default => "default",
            };
            line(true, "data home", &format!("{} ({how})", home.display()));
        }
    }
    // the player's data: committed after every agent run and by the watcher (src/data.rs)
    let data = crate::data::path()?;
    match crate::data::state(&data) {
        Err(err) => line(false, "player data", &err.to_string()),
        Ok(None) => line(false, "player data", &format!("{} is not a repository yet: the first agent run or the watcher makes it", data.display())),
        Ok(Some(state)) => line(state.since.is_some(), "player data", &format!("{}; {} file(s) changed since ({})",
            match state.since {
                Some(secs) => format!("last commit {} min ago", secs / 60),
                None => "no commit yet".to_string(),
            },
            state.changed, data.display())),
    }
    if let Some(legacy) = crate::data::legacy_dir() {
        line(
            false,
            "legacy player/",
            &format!(
                "{} is still inside the program folder; stop WoW and the companion, then run `wow-companion data-home <folder>` to move it",
                legacy.display()
            ),
        );
    }
    // the last line of each of our logs that is not this process's output
    for (name, what) in [(crate::logfile::CRASHES, "panics"), (crate::logfile::FAILURES, "failures")] {
        let Some(log) = wow_companion_settings::made_dir().ok().map(|dir| dir.join(name)).filter(|path| path.exists()) else { continue };
        let last = fs::read_to_string(&log)
            .unwrap_or_default()
            .lines()
            .rev()
            .find(|line| line.starts_with("20"))
            .map(|line| line.chars().take(120).collect::<String>())
            .unwrap_or_default();
        line(true, what, &format!("last: {last} ({})", log.display()));
    }
    // with none running, a request is only what the next start drops
    let pending = companion && wow_companion_settings::made_dir().map(|dir| dir.join("restart.request").exists()).unwrap_or(false);
    line(!pending, "restart", if pending { "a restart is waiting for the companion to go idle" } else { "none pending" });
    // every conversation line until the game has saved it, and every request's
    // state (src/ledger.rs); dictation only has no conversation, so no ledger
    let problems = crate::ledger::problems();
    if !problems.is_empty() { line(false, "delivery", &problems.join(" | ")); }
    let settings = wow_companion_settings::Settings::read()?;
    if settings.get("agent") == Some(wow_companion_settings::AGENT_OFF) {
        line(true, "ledger", "none: the agents are off");
        line(true, "agent", "off (dictation only)");
    } else {
        match crate::ledger::on_disk() {
            Err(err) => line(false, "ledger", &format!("could not be read: {err}")),
            Ok(book) => {
                let mailbox = crate::inbox::path(addons);
                if mailbox.exists() {
                    line(true, "ledger", &format!("{} line(s) not yet saved by the game", book.waiting()));
                } else {
                    line(false, "ledger", &format!("missing {}", mailbox.display()));
                }
                // the jobs a stopped companion left unended end at its next start
                let open = book.jobs().iter().filter(|(_, _, state)| !state.ended()).count();
                line(true, "agent", &match (companion, open) {
                    (true, 0) | (false, _) => "idle".to_string(),
                    (true, n) => format!("{n} request(s) not ended (hearing, queued or running)"),
                });
            }
        }
    }

    if let Some(session) = session.filter(|s| s.game.is_some() && s.account.is_some()) {
        match crate::inbox::sent(addons, &session) {
            Some((set, used)) => {
                let low = used + 16 >= crate::bells::SLOTS;
                line(!low, "inbox", &format!("{used} of {} writes this session{}", crate::bells::SLOTS,
                    if low { ", reload soon" } else { "" }));
                match crate::bells::check_set(&signals, set, used) {
                    Ok(()) => line(true, "bells", &format!("{used} complete signals, remaining slots empty")),
                    Err(e) => line(false, "bells", &e.to_string()),
                }
            }
            None => line(false, "inbox", "No verified journal for the active destination"),
        }
    }
    let mut leftover = Vec::new();
    if let Ok(entries) = fs::read_dir(&signals) {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.ends_with(".wav") && !current_bell(&name) { leftover.push(name); }
        }
    }
    line(true, "old bell files", &if leftover.is_empty() {
        "none".to_string()
    } else {
        format!("{} (names no longer used; nothing reads them, safe to delete)", leftover.join(", "))
    });

    // writable: ring and silence a bell nobody listens to
    let test = signals.join("doctor.wav");
    let writable = crate::bells::ring(&test).and_then(|()| crate::bells::silence(&test));
    line(writable.is_ok(), "bell files", &match &writable {
        Ok(()) => "can be rung and silenced".to_string(),
        Err(err) => err.to_string(),
    });

    // heartbeat: both pulse files always exist (one ringing, one the quiet bell)
    // and the ringing one swaps every 4 s (heartbeat.rs)
    let pulse = |at: &str| crate::bells::rung(&signals.join(at)).unwrap_or(false);
    // sampled twice a second for 9 s: two snapshots 9 s apart are two swaps
    // apart, and read the same as no swap at all
    let mut swaps = 0;
    let mut both = 0;
    let mut neither = 0;
    let mut last = (pulse("pulse-a.wav"), pulse("pulse-b.wav"));
    for _ in 0..18 {
        thread::sleep(Duration::from_millis(500));
        let now = (pulse("pulse-a.wav"), pulse("pulse-b.wav"));
        match now {
            (true, true) => both += 1,
            (false, false) => neither += 1,
            _ => {}
        }
        if now != last && now.0 != now.1 {
            swaps += 1;
        }
        last = now;
    }
    line(swaps >= 1 && both <= 2, "heartbeat", &if swaps == 0 {
        "not swapping: the companion is down, loading, or handing over".to_string()
    } else if both > 2 {
        format!("both pulse bells ringing in {both} of 18 samples: the mark will flap")
    } else {
        format!("{swaps} swaps in 9 s: the in-game mark should be in colour{}",
            if neither > 0 { format!(" ({neither} of 18 samples caught both quiet mid-swap)") } else { String::new() })
    });

    // speech off opens no mic: requests are typed
    let speech = wow_companion_voice::speech_of(&settings.options()).to_string();
    // the engine's model, where the setup window put it
    let (key, found): (&str, fn(&Path) -> bool) = match speech.as_str() {
        "whisper" => ("model", Path::is_file),
        "streaming" => ("stream_model", |path| wow_companion_settings::stream_model::missing(path).is_empty()),
        "none" => {
            line(true, "speech", "off: requests are typed in the game, and no mic is used");
            return Ok(());
        }
        other => {
            line(false, "speech", &format!("speech = {other:?}: it is whisper, streaming or none"));
            return Ok(());
        }
    };
    match settings.get(key) {
        Some(at) if found(Path::new(at)) => line(true, "speech", &format!("{speech}, on {at}")),
        Some(at) => line(false, "speech", &format!("{speech}: its model is missing ({at}); download it in the setup window")),
        None => line(false, "speech", &format!("{speech}: no {key} set; download it in the setup window")),
    }
    // the mic: is audio actually arriving?
    println!("checking the mic for 2 s (say nothing, or anything)...");
    // the mic the setup window chose (settings.toml), else the default input
    if let Err(err) = wow_companion_voice::miccheck(settings.get("mic"), None) {
        line(false, "mic", &err.to_string());
    }
    Ok(())
}

/// The bell names in use (bells.rs, channel.rs, heartbeat.rs, Status.lua).
/// Anything else in Signals was left by an earlier design.
fn current_bell(name: &str) -> bool {
    bell(name).is_some() || matches!(name, "doctor.wav" | "pulse-a.wav" | "pulse-b.wav")
        || (1..=crate::bells::STREAM_BELLS).any(|n| name == crate::bells::stream_name(n))
}

/// The set and write a channel bell's name stands for.
fn bell(name: &str) -> Option<(u64, u32)> {
    let (set, n) = name.strip_prefix('g')?.strip_suffix(".wav")?.split_once('-')?;
    let (set, n) = (set.parse::<u64>().ok()?, n.parse::<u32>().ok()?);
    (set < crate::bells::SETS && (1..=crate::bells::SLOTS).contains(&n) && crate::bells::bell_name(set, n) == name).then_some((set, n))
}

#[cfg(test)]
mod tests {
    use super::current_bell;

    #[test]
    fn only_todays_bell_names_are_current() {
        for name in ["g0-001.wav", "g2-512.wav", "s-16.wav", "pulse-a.wav", "doctor.wav"] {
            assert!(current_bell(name), "{name}");
        }
        for name in ["1.wav", "m1.wav", "c3.wav", "f5.wav", "g3-001.wav", "g0-513.wav", "s-17.wav", "g0-1.wav", "t0-001.wav", "alive-a.wav", "show.wav", "always.wav", "never.wav"] {
            assert!(!current_bell(name), "{name}");
        }
    }
}
