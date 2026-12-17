//! A heartbeat the game can see, so the player knows whether the companion is
//! up before they speak or type to it.
//!
//! Status.lua watches two alternating pulses. Leave the mark offline
//! while Mail cannot reach the loaded Link, including older clients.

use std::{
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
        let mut sampled = None;
        let mut last = None;
        let mut beat_at = Instant::now();
        loop {
            // nothing until this copy has taken over (the ledger, the channel)
            // and nothing once it is leaving: the other copy has them then
            if !ready() {
                thread::sleep(TICK);
                continue;
            }
            let beat = Instant::now() >= beat_at;
            let now = (wow_companion_voice::MIC_GONE.load(Ordering::Relaxed), wow_companion_voice::APPLIED.load(Ordering::SeqCst));
            if beat || sampled != Some(now) {
                let (status, rev) = crate::settings_page::current();
                if last != Some(rev) {
                    crate::channel::hold("status", status, rev, crate::channel::Delivery::Wake);
                    last = Some(rev);
                }
                sampled = Some(now);
            }
            if !beat {
                thread::sleep(TICK);
                continue;
            }
            beat_at = Instant::now() + EVERY;
            if crate::ledger::delivery_paused() { continue }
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
