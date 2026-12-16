//! A heartbeat the game can see, so the player knows whether the companion is
//! up before they speak or type to it.
//!
//! The only thing an addon can learn from the PC is whether a sound file plays.
//! So while the companion is up, exactly one of two bells rings (the other is
//! the quiet bell), and which one swaps every few seconds. The addon (Status.lua) checks both: a swap
//! seen recently means up; no swap for a while, or neither file, means down. A
//! crash freezes the swapping, so it reads as down within seconds.
//!
//! The bells follow bells.rs: `ring` and `silence`, never deleted.

use std::{
    fs,
    path::{Path, PathBuf},
    sync::atomic::Ordering,
    thread,
    time::{Duration, Instant},
};

/// Seconds between swaps; Status.lua calls it down after three missed swaps.
const EVERY: Duration = Duration::from_secs(4);
/// How soon a changed mic or setting is held as `status`: a quarter second, so
/// the settings page's "applying" ends about as soon as the change is taken.
const TICK: Duration = Duration::from_millis(250);

fn bells(addons: &Path) -> [PathBuf; 2] {
    let signals = addons.join(crate::context::LINK).join("Signals");
    [signals.join("pulse-a.wav"), signals.join("pulse-b.wav")]
}

/// Beat while `ready()` says the companion is up, for as long as it runs.
pub fn start(addons: &Path, ready: fn() -> bool) {
    let addons = addons.to_path_buf();
    thread::spawn(move || {
        let [a, b] = bells(&addons);
        let mut on_a = true;
        // the mic state, settings and mics last held as `status` (the settings
        // count up as the voice loop takes a change): channel::hold keeps it, and
        // the game reads it at every load and slot, so nothing here knows or asks
        // whether the game has it
        let mut held = None;
        // the mics are looked up at each beat (listing them is slow)
        let mut mics = Vec::new();
        let mut settings_mtime = None;
        let mut beat_at = Instant::now();
        loop {
            // nothing until this copy has taken over (the ledger, the channel)
            // and nothing once it is leaving: the other copy has them then
            if !ready() {
                thread::sleep(TICK);
                continue;
            }
            let beat = Instant::now() >= beat_at;
            if beat {
                mics = wow_companion_voice::input_names();
                settings_mtime = wow_companion_settings::Settings::path()
                    .and_then(|path| fs::metadata(path).ok()?.modified().ok());
            }
            let now = (!wow_companion_voice::MIC_GONE.load(Ordering::Relaxed), wow_companion_voice::APPLIED.load(Ordering::SeqCst), mics.clone(), settings_mtime);
            if held.as_ref() != Some(&now) {
                let (status, rev) = crate::settings_page::snapshot(now.0, &now.2);
                crate::channel::hold("status", status, rev);
                held = Some(now);
            }
            if !beat {
                thread::sleep(TICK);
                continue;
            }
            beat_at = Instant::now() + EVERY;
            let (show, hide) = if on_a { (&a, &b) } else { (&b, &a) };
            // both bells at once is what made the mark flap: report, don't hide it
            if let Err(err) = crate::bells::ring(show).and_then(|()| crate::bells::silence(hide)) {
                eprintln!("heartbeat: {err}");
            }
            on_a = !on_a;
            thread::sleep(TICK);
        }
    });
}
