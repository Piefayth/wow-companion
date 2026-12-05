//! Typed requests: what another process (Dev's `tell`, an agent's `strip --then`, the
//! companion's own tools) leaves for the running companion, a file each in
//! `%LOCALAPPDATA%\wow-companion	yped`, and the conversation a name means.

use std::{fs, io, path::PathBuf, time::{SystemTime, UNIX_EPOCH}};

use wow_companion_voice as voice;

use crate::jobs::Sender;

/// A typed request's file: its sender, its conversation, its words.
fn typed_file(from: Sender, slot: &str, words: &str) -> String {
    format!("{}\n{slot}\n{words}\n", from.name())
}

/// A typed request's file read back: None for one with no words.
pub(crate) fn typed_request(file: &str) -> Option<(Sender, String, String)> {
    let mut parts = file.splitn(3, '\n');
    let from = Sender::named(parts.next()?.trim())?;
    let (slot, words) = (parts.next()?.trim(), parts.next()?.trim());
    Some((from, slot.to_string(), words.to_string())).filter(|_| !words.is_empty())
}

#[cfg(test)]
mod typed_tests {
    use super::*;

    #[test]
    fn a_typed_request_reads_back_as_written() {
        for from in [Sender::Player, Sender::Dev, Sender::Companion] {
            for slot in ["", "l2"] {
                let back = typed_request(&typed_file(from, slot, "sell the ore\nthen mail it"));
                assert_eq!(back, Some((from, slot.to_string(), "sell the ore\nthen mail it".to_string())));
            }
        }
        assert_eq!(typed_request(&typed_file(Sender::Dev, "l2", "  ")), None);
        assert_eq!(typed_request("l2\nhello\n"), None, "no sender");
    }
}

/// Where typed requests wait for the running companion.
pub(crate) fn typed_dir() -> Option<PathBuf> {
    let dir = wow_companion_settings::dir()?.join("typed");
    fs::create_dir_all(&dir).ok()?;
    Some(dir)
}

/// A conversation by its name ("main" for the main one), as `voice::Slot` keys it.
pub(crate) fn conversation(named: &str) -> Option<&'static str> {
    let named = named.to_lowercase();
    voice::Slot::CONVERSATIONS.iter().map(|slot| slot.key()).find(|key| *key == named || (key.is_empty() && named == "main"))
}

/// An `ask` command's words: the line after "WCCMD <nonce> ask <slot> ", trimmed;
/// None when there are none.
pub(crate) fn asked(line: &str) -> Option<&str> {
    Some(line.splitn(5, ' ').nth(4)?.trim()).filter(|words| !words.is_empty())
}

#[cfg(test)]
mod command_tests {
    use super::*;

    #[test]
    fn a_typed_ask_names_its_conversation_and_keeps_its_words_whole() {
        assert_eq!(conversation("main"), Some(""));
        assert_eq!(conversation("L2"), Some("l2"));
        assert_eq!(conversation("quick"), Some("quick"));
        assert_eq!(conversation("say"), None, "dictation is no conversation");
        assert_eq!(asked("WCCMD 17943 ask l2 sell the ore  then mail it "), Some("sell the ore  then mail it"));
        assert_eq!(asked("WCCMD 17943 ask main   "), None);
        assert_eq!(asked("WCCMD 17943 ask main"), None);
    }
}

/// `tell <conversation> <words>` (Dev's) and an agent's `strip --then` (the
/// companion's): a typed request for the running companion, from another
/// process. The conversation is one of `voice::Slot`'s, by its name ("main" for
/// the main one).
pub(crate) fn tell(from: Sender, slot: &str, words: &str) -> io::Result<()> {
    let slot = conversation(slot)
        .ok_or_else(|| io::Error::other(format!("no conversation {:?}: main, l1, l2, r1, r2 or quick", slot.to_lowercase())))?;
    let dir = typed_dir().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|at| at.as_millis()).unwrap_or_default();
    // written whole under another name, then renamed: never read half-written
    let part = dir.join(format!("{stamp}.part"));
    fs::write(&part, typed_file(from, slot, words))?;
    fs::rename(&part, dir.join(format!("{stamp}.txt")))?;
    println!("left for the companion: [{}] {words}", if slot.is_empty() { "main" } else { slot });
    Ok(())
}
