//! Every bell file, and the rules for them, in one place.
//!
//! A bell is the only signal the PC can give the game: the addon plays a sound
//! file and asks whether it is playing. The game's own handling of sound files
//! decides what works, and each of these rules was learned by breaking it (the
//! stories are in docs/history.md):
//!
//! 1. **The game holds a sound file open while it plays it**, a long one for its
//!    whole length, streamed: a long bell polled every second is never free to
//!    replace or delete. So a bell is short: half a second.
//! 2. **Below 174,762 bytes the game caches a sound** and holds the cached file:
//!    a small bell polled constantly is locked for good. So a bell is never
//!    small: 192,044 bytes, at 96 kHz stereo.
//! 3. **Never delete a bell the game polls**: it remembers a missing sound, so a
//!    bell created later is never heard.
//! 3b. **A valid sound the game polls constantly is held open constantly**, a
//!    short sound padded to size too: it cannot be emptied again. An *empty* file
//!    holds nothing, which is why idle slot bells are empty. But it fails to play
//!    only when the game's background open of it fails, and until then it reads
//!    as playing: within a frame at most moments, for a few frames at a busy one
//!    (0.15 s and more, 2026-11-13). No other file read in the same frame tells
//!    the two apart (docs/proposals/reliable-channel.md).
//! 4. **Every write and delete is retried and checked**, and a failure names the
//!    file: a retry that gives up quietly makes a stuck bell look like nothing.
//! 5. **A long sound is streamed, and not playing a frame after it starts**; the
//!    half-second `bell` plays 2 ms after. Asked every frame, a long bell is never
//!    heard, so it is never let go and can never be emptied.
//! 6. **Asked every frame, any bell makes the game hold its sound files**, an
//!    empty one too, for seconds. At 10 asks a second it does not.
//!
//! What this means in practice: the channel's bells
//! (docs/proposals/reliable-channel.md) use `ring` / `empty`; the heartbeat's
//! pulse bells `ring` / `silence`. See CLAUDE.md, "Changing the channel", before
//! touching either.

use std::{
    fs, io,
    path::Path,
    sync::LazyLock, thread,
    time::{Duration, Instant},
};
use wow_companion_settings::platform::transient;

const RATE: u32 = 96_000;
const CHANNELS: u16 = 2;
const MILLIS: u32 = 500;
// how long to keep at a locked bell before calling it stuck
const PATIENCE: Duration = Duration::from_secs(3);

/// The bell's bytes: half a second of silence, over the cache threshold.
static BELL: LazyLock<Vec<u8>> = LazyLock::new(|| {
    let bits = 16u16;
    let block = u32::from(CHANNELS) * u32::from(bits / 8);
    let data = RATE * block * MILLIS / 1000;
    let mut wav = Vec::with_capacity(44 + data as usize);
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&(36 + data).to_le_bytes());
    wav.extend_from_slice(b"WAVEfmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes()); // PCM
    wav.extend_from_slice(&CHANNELS.to_le_bytes());
    wav.extend_from_slice(&RATE.to_le_bytes());
    wav.extend_from_slice(&(RATE * block).to_le_bytes());
    wav.extend_from_slice(&(block as u16).to_le_bytes());
    wav.extend_from_slice(&bits.to_le_bytes());
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data.to_le_bytes());
    wav.resize(44 + data as usize, 0);
    wav
});

pub fn bell() -> &'static [u8] {
    &BELL
}

/// The silent bell: 10 ms of sound, finished long before the addon asks at
/// 0.15 s, padded with a `JUNK` chunk to the same size as a ringing bell so it is
/// never cached and never missing.
pub fn quiet() -> Vec<u8> {
    let bits = 16u16;
    let block = u32::from(CHANNELS) * u32::from(bits / 8);
    let data = RATE * block / 100;
    // RIFF header 12, fmt chunk 24, JUNK header 8 + padding, data header 8 + data
    let padding = 192_044u32.saturating_sub(12 + 24 + 8 + 8 + data) & !1;
    let mut wav = Vec::with_capacity(192_044);
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&(4 + 24 + 8 + padding + 8 + data).to_le_bytes());
    wav.extend_from_slice(b"WAVEfmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&CHANNELS.to_le_bytes());
    wav.extend_from_slice(&RATE.to_le_bytes());
    wav.extend_from_slice(&(RATE * block).to_le_bytes());
    wav.extend_from_slice(&(block as u16).to_le_bytes());
    wav.extend_from_slice(&bits.to_le_bytes());
    wav.extend_from_slice(b"JUNK");
    wav.extend_from_slice(&padding.to_le_bytes());
    wav.resize(wav.len() + padding as usize, 0);
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data.to_le_bytes());
    wav.resize(wav.len() + data as usize, 0);
    wav
}

/// Empty a slot bell: its idle state (an empty file fails to play and holds
/// nothing; rule 3b).
pub fn empty(path: &Path) -> io::Result<()> {
    patiently(path, "silence", || fs::write(path, []))
}

/// The writer verifies the whole signal on takeover. A partial file, the
/// quiet WAV (same length), and a read error cannot certify a completed ring.
pub(crate) fn rung(path: &Path) -> io::Result<bool> {
    Ok(fs::metadata(path)?.len() == bell().len() as u64 && fs::read(path)? == bell())
}

/// Ring: half a second of sound, still playing when the addon checks.
pub fn ring(path: &Path) -> io::Result<()> {
    patiently(path, "ring", || fs::write(path, bell()))
}

/// Silence: the quiet bell, never a missing or empty file (rule 3).
pub fn silence(path: &Path) -> io::Result<()> {
    patiently(path, "silence", || fs::write(path, quiet()))
}

/// `attempt` retried while the game holds `path` (rule 4), as `what` in what it
/// reports.
pub(crate) fn patiently(path: &Path, what: &str, mut attempt: impl FnMut() -> io::Result<()>) -> io::Result<()> {
    let start = Instant::now();
    let mut tries = 0;
    loop {
        tries += 1;
        match attempt() {
            Ok(()) => {
                if tries > 1 {
                    println!("  {} was held; {what} after {tries} tries ({:?})", path.display(), start.elapsed());
                }
                return Ok(());
            }
            Err(err) if transient(&err) && start.elapsed() < PATIENCE => {
                thread::sleep(Duration::from_millis(25));
            }
            Err(err) => {
                let kind = if transient(&err) { io::ErrorKind::WouldBlock } else { err.kind() };
                return Err(io::Error::new(kind, format!("could not {what} {}: {err}", path.display())));
            }
        }
    }
}

/// Slots, and bells per set: a session has sent up to 100 batches
/// (2026-11-11..13), and a false ring spends a slot too. New folders need one
/// full game restart to be seen.
pub(crate) const SLOTS: u32 = 512;

// The last publication can still wake a reader, the current one delivers
// writes, and its successor must already be quiet at the next UI load.
pub(crate) const SETS: u64 = 3;

pub(crate) const STREAM_BELLS: u16 = 16;

pub(crate) fn stream_name(j: u16) -> String {
    assert!((1..=STREAM_BELLS).contains(&j));
    format!("s-{j:02}.wav")
}

pub(crate) fn bell_name(set: u64, n: u32) -> String {
    format!("g{set}-{n:03}.wav")
}

pub(crate) fn clear_suffix(signals: &Path, set: u64, count: u32) -> io::Result<()> {
    for n in count + 1..=SLOTS {
        let name = bell_name(set, n);
        let path = signals.join(&name);
        if fs::metadata(&path)?.len() > 0 {
            empty(&path)?;
            crate::audit::note("bell", "", &format!("emptied {name}"));
        }
    }
    Ok(())
}

pub(crate) fn check_set(signals: &Path, set: u64, count: u32) -> io::Result<()> {
    for n in 1..=SLOTS {
        let path = signals.join(bell_name(set, n));
        let valid = if n <= count { rung(&path) } else { fs::metadata(&path).map(|m| m.len() == 0) };
        match valid {
            Ok(true) => {}
            Ok(false) => return Err(io::Error::other(format!("{} disagrees with write count {count}", path.display()))),
            Err(e) => return Err(io::Error::new(e.kind(), format!("{}: {e}", path.display()))),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{bell, bell_name, SETS, SLOTS};

    #[test]
    fn only_a_complete_ring_proves_publication() {
        let path = std::env::temp_dir().join(format!("wc-check-bell-{}.wav", std::process::id()));
        for bytes in [Vec::new(), bell()[..12].to_vec(), super::quiet()] {
            std::fs::write(&path, bytes).unwrap();
            assert!(!super::rung(&path).unwrap());
        }
        super::ring(&path).unwrap();
        assert!(super::rung(&path).unwrap());
        std::fs::remove_file(&path).unwrap();
        assert!(super::rung(&path).is_err());
    }

    #[test]
    fn a_reused_set_preserves_its_prefix_and_ignores_other_sets() {
        let dir = std::env::temp_dir().join(format!("wc-bell-set-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for n in 1..=SLOTS { super::empty(&dir.join(bell_name(0, n))).unwrap(); }
        let first = dir.join(bell_name(0, 1));
        let idle = dir.join(bell_name(1, 1));
        for path in [&first, &idle, &dir.join(bell_name(0, SLOTS))] { super::ring(path).unwrap(); }
        assert!(super::check_set(&dir, 0, 1).is_err());
        super::clear_suffix(&dir, 0, 1).unwrap();
        super::check_set(&dir, 0, 1).unwrap();
        assert!(super::rung(&idle).unwrap());
        super::empty(&first).unwrap();
        assert!(super::check_set(&dir, 0, 1).is_err());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn every_write_has_its_own_bell_in_each_set() {
        assert_eq!(bell_name(0, 1), "g0-001.wav");
        assert_eq!(bell_name(2, 512), "g2-512.wav");
        let names: std::collections::HashSet<String> =
            (0..SETS).flat_map(|set| (1..=SLOTS).map(move |n| bell_name(set, n))).collect();
        assert_eq!(names.len(), (SETS * SLOTS as u64) as usize);
    }

    #[test]
    fn the_quiet_bell_is_big_short_and_well_formed() {
        let wav = super::quiet();
        assert!(wav.len() > 174_762, "{} bytes would be cached", wav.len());
        assert_eq!(&wav[..4], b"RIFF");
        let riff = u32::from_le_bytes(wav[4..8].try_into().unwrap()) as usize;
        assert_eq!(riff + 8, wav.len(), "RIFF size must match the file");
        // 10 ms of 16-bit stereo at RATE, after its data header
        let data = (super::RATE * 2 * 2 / 100) as usize;
        assert_eq!(&wav[wav.len() - data - 8..wav.len() - data - 4], b"data");
    }

    #[test]
    fn a_bell_is_over_the_cache_threshold_and_short() {
        let wav = bell();
        assert!(wav.len() > 174_762, "{} bytes would be cached", wav.len());
        assert_eq!(wav.len(), 192_044);
        assert_eq!(&wav[..4], b"RIFF");
    }
}
