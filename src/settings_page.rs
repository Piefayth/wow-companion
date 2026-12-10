//! The game's settings page, the companion's half
//! (docs/proposals/settings-in-game.md). The companion is the one truth for its
//! settings: `status` shows the page what this companion runs with and the mics
//! there are, and the page's `bind` and `set` commands, read off the strip
//! (requests.rs `watch_commands`), change them. A change is written to
//! settings.toml and handed to the voice loop, which takes it between presses
//! (`voice::change`): no restart, so a request in flight never holds one up.
//! Conversation names and permissions are saved directly. The page receives their
//! new status immediately, and each request reads its conversation's settings.

use std::{path::Path, time::Instant};

use wow_companion_settings::Settings;

use crate::message::Msg;
use wow_companion_pad as pad;
use wow_companion_voice as voice;

const FEEDBACK: [&str; 3] = ["rumble", "beep", "both"];
const SPEECH: [&str; 3] = ["whisper", "streaming", "none"];

struct Conversation {
    slot: &'static str,
    default: &'static str,
    name: &'static str,
    cli: &'static str,
    label: &'static str,
    dev_load: &'static str,
}

macro_rules! conversation {
    ($slot:literal, $wire:literal, $default:literal) => {
        Conversation {
            slot: $slot,
            default: $default,
            name: concat!("name_", $wire),
            cli: concat!("agent_cli_", $wire),
            label: concat!("agent_label_", $wire),
            dev_load: concat!("dev_load_", $wire),
        }
    };
}

const CONVERSATIONS: &[Conversation] = &[
    conversation!("", "main", "Main"),
    conversation!("l1", "l1", "Two"),
    conversation!("l2", "l2", "Three"),
    conversation!("r1", "r1", "Four"),
    conversation!("r2", "r2", "Five"),
    conversation!("quick", "quick", "Six"),
];
const NAME_MAX: usize = 16;

/// A conversation's name: the player's (renamed from its menu in the game), else its default.
pub(crate) fn name(slot: &str) -> String {
    named(&Settings::load(), slot)
}

pub(crate) fn named(file: &Settings, slot: &str) -> String {
    CONVERSATIONS.iter().find(|c| c.slot == slot).map_or(slot, |c| file.get(c.name).unwrap_or(c.default)).to_owned()
}

pub(crate) fn dev_load(file: &Settings, slot: &str) -> bool {
    CONVERSATIONS.iter().any(|c| c.slot == slot && file.get(c.dev_load) == Some("on"))
}

/// A name as kept: letters, digits and a little punctuation (it goes into TOML,
/// Lua and the game's text, where `|` is an escape), spaces collapsed, at most
/// NAME_MAX characters.
fn clean(raw: &str) -> String {
    let kept: String = raw.chars().map(|c| if c.is_alphanumeric() || "-'.&!?+#".contains(c) { c } else { ' ' }).collect();
    let name: String = kept.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(NAME_MAX).collect();
    name.trim_end().to_string()
}

/// `name_<conversation> <name>` written into `file`; empty, or the default,
/// gives back the default. No two conversations share a name.
fn rename(file: &mut Settings, key: &str, value: &str) -> Result<(), String> {
    let Some(c) = CONVERSATIONS.iter().find(|c| c.name == key) else {
        return Err("There is no such conversation.".to_string());
    };
    let name = clean(value);
    let name = if name.is_empty() { c.default.to_string() } else { name };
    if CONVERSATIONS.iter().any(|other| other.slot != c.slot && named(file, other.slot).to_lowercase() == name.to_lowercase()) {
        return Err(format!("Another conversation is already called {name}."));
    }
    file.set(key, if name == c.default { "" } else { &name });
    Ok(())
}

fn option<'a>(options: &'a [String], key: &str) -> Option<&'a str> {
    options.iter().find_map(|each| each.strip_prefix(key)?.strip_prefix('='))
}

/// What the voice loop runs with now: the keys, feedback, the engine and the
/// mic, and the engines there are to pick: each whose model is on this PC, and
/// none, which needs nothing.
struct Running {
    keys: Vec<(&'static str, pad::Bound)>,
    feedback: String,
    speech: String,
    mic: Option<String>,
    engines: Vec<String>,
}

fn now() -> Running {
    let options = voice::running();
    let (vid, pid) = option(&options, "pad").and_then(|id| pad::split(id).ok()).unwrap_or((0, 0));
    let keys = pad::KEYS
        .iter()
        .filter_map(|key| pad::bound(key, option(&options, key), vid, pid).ok().flatten().map(|bound| (*key, bound)))
        .collect();
    let mut engines = Vec::new();
    if option(&options, "model").is_some_and(|model| Path::new(model).is_file()) {
        engines.push("whisper".to_string());
    }
    if option(&options, "stream_model").is_some_and(|folder| Path::new(folder).is_dir()) {
        engines.push("streaming".to_string());
    }
    engines.push("none".to_string());
    Running {
        keys,
        feedback: voice::feedback_of(&options).to_string(),
        speech: voice::speech_of(&options).to_string(),
        mic: option(&options, "mic").map(str::to_string),
        engines,
    }
}

/// `{ kind = "status", mic = ..., settings = {...}, binding = "<key>" }`: false
/// while the speech engine's mic is gone, the settings this companion runs with (each key's buttons
/// as WoW names joined with `+`, and the names the player gave conversations) with the mics Windows lists (`mics`), and the
/// key being set while the page waits for its press. Sent again when the mics
/// listed change (heartbeat.rs).
pub(crate) fn status(mic: bool, mics: &[String], engine_label: fn(&str) -> Option<&'static str>) -> Msg {
    let running = now();
    let mut settings = Msg::table();
    for (key, bound) in &running.keys {
        settings = settings.text(key, &bound.name());
    }
    settings = settings.text("feedback", &running.feedback).text("speech", &running.speech);
    if let Some(mic) = &running.mic {
        settings = settings.text("mic", mic);
    }
    settings = settings.texts("engines", running.engines).texts("mics", mics.to_vec());
    let file = Settings::load();
    for c in CONVERSATIONS {
        settings = settings.text(c.dev_load, if dev_load(&file, c.slot) { "on" } else { "off" });
        if let Some(name) = file.get(c.name) {
            settings = settings.text(c.name, name);
        }
        if let Some(cli) = file.get(c.cli) {
            settings = settings.text(c.cli, cli);
            if let Some(label) = engine_label(cli) {
                settings = settings.text(c.label, label);
            }
        }
    }
    let mut msg = Msg::new("status").flag("mic", mic).msg("settings", settings);
    if let Some(binding) = voice::BINDING.lock().unwrap().as_ref() {
        msg = msg.text("binding", &binding.key);
    }
    msg
}

/// `status` as it stands now.
fn current(engine_label: fn(&str) -> Option<&'static str>) -> Msg {
    status(!voice::MIC_GONE.load(std::sync::atomic::Ordering::Relaxed), &voice::input_names(), engine_label)
}

/// `status` with what went wrong in the row of `key`: `bind` or `set`.
fn refuse(field: &'static str, key: &str, why: &str, engine_label: fn(&str) -> Option<&'static str>) -> Msg {
    println!("  settings page: {field} {key} refused: {why}");
    current(engine_label).msg(field, Msg::table().text("key", key).text("error", why))
}

/// `bind <key> start|cancel|<NAME>+...`: a key set by pressing its buttons (a
/// pad's, the keyboard's or the mouse's) on the page, every button that went
/// down named as WoW names it. Returns the `status` to send the page, if any.
pub(crate) fn bind(key: &str, what: &str, engine_label: fn(&str) -> Option<&'static str>) -> Option<Msg> {
    let Some(key) = pad::KEYS.iter().find(|each| **each == key).copied() else {
        return Some(refuse("bind", key, "The companion has no such button.", engine_label));
    };
    match what {
        "start" => {
            *voice::BINDING.lock().unwrap() = Some(voice::Binding { key: key.to_string(), since: Instant::now(), pressed: Vec::new() });
            println!("  settings page: waiting for the {key} press");
            Some(current(engine_label))
        }
        "cancel" => {
            let mut binding = voice::BINDING.lock().unwrap();
            if binding.as_ref().is_some_and(|each| each.key == key) {
                *binding = None;
            }
            None
        }
        names => {
            let pressed = {
                let mut binding = voice::BINDING.lock().unwrap();
                match binding.take() {
                    Some(each) if each.key == key => each.pressed,
                    other => {
                        *binding = other;
                        return Some(refuse("bind", key, "The companion was not waiting for that press. Try again.", engine_label));
                    }
                }
            };
            let mut presses: Vec<pad::Button> = Vec::new();
            for press in pressed {
                if !presses.contains(&press) {
                    presses.push(press);
                }
            }
            let names: Vec<String> = names.split('+').map(str::to_string).collect();
            let result = if presses.is_empty() {
                Err("No press of a button reached the companion. Press it again.".to_string())
            } else if presses.len() != names.len() {
                Err(format!("The companion saw {} buttons go down and the game {}. Press it again.", presses.len(), names.len()))
            } else {
                bound(key, pad::Bound { presses, names })
            };
            Some(match result {
                Ok(()) => current(engine_label),
                Err(why) => refuse("bind", key, &why, engine_label),
            })
        }
    }
}

/// The talk button and the keys running now: `key` may hold `bound`, or why not.
/// The talk button is one button, or one key held with Shift, Ctrl or Alt
/// (Ctrl+P); no chord holds any of its buttons, a modifier of it too, since
/// holding the talk button would then always pick that conversation; a chord is
/// no other key's.
fn allowed(key: &str, bound: &pad::Bound, keys: &[(&'static str, pad::Bound)]) -> Result<(), String> {
    // names go between `+` and after one space (`Bound::spec`)
    if let Some(name) = bound.names.iter().find(|name| name.is_empty() || name.contains('+') || name.contains(char::is_whitespace)) {
        return Err(format!("{name:?} is not a WoW button name."));
    }
    let shared = |a: &pad::Bound, b: &pad::Bound| a.presses.iter().any(|press| b.presses.contains(press));
    if key == "talk" {
        let modifier = |press: &pad::Button| matches!(press, pad::Button::Key(vk) if pad::keyboard::modifier(*vk));
        if bound.presses.iter().filter(|press| !modifier(press)).count() > 1 {
            return Err("The talk button is one button, or one key with Shift, Ctrl or Alt. Press only those.".to_string());
        }
        if let Some((other, _)) = keys.iter().find(|(each, chord)| *each != "talk" && shared(chord, bound)) {
            return Err(format!("That holds a button of the {other} chord: talking would always pick {other}. Change that chord first."));
        }
    } else {
        if keys.iter().any(|(each, talk)| *each == "talk" && shared(talk, bound)) {
            return Err("That holds a button of the talk button: talking would always pick it.".to_string());
        }
        if let Some((other, _)) = keys.iter().find(|(each, chord)| *each != key && chord.same_buttons(bound)) {
            return Err(format!("That is already the {other} chord."));
        }
    }
    Ok(())
}

fn bound(key: &'static str, bound: pad::Bound) -> Result<(), String> {
    let running = now();
    allowed(key, &bound, &running.keys)?;
    let now = running.keys.iter().find(|(each, _)| *each == key).map(|(_, held)| held.spec());
    apply(key, &bound.spec(), now.as_deref())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn keys(specs: &[(&'static str, &str)]) -> Vec<(&'static str, pad::Bound)> {
        specs.iter().map(|(key, spec)| (*key, pad::Bound::parse(spec).unwrap())).collect()
    }

    #[test]
    fn the_talk_button_may_be_a_key_with_its_modifiers_and_no_chord_holds_them() {
        let ctrl_p = pad::Bound::parse("vk:0xa2+vk:0x50 LCTRL+P").unwrap();
        let none = keys(&[]);
        assert_eq!(allowed("talk", &ctrl_p, &none), Ok(()));
        assert_eq!(allowed("talk", &pad::Bound::parse("vk:0xa2+vk:0xa0 LCTRL+LSHIFT").unwrap(), &none), Ok(()));
        assert!(allowed("talk", &pad::Bound::parse("vk:0x4f+vk:0x50 O+P").unwrap(), &none).is_err(), "two keys");
        assert!(allowed("talk", &pad::Bound::parse("9:0x10+9:0x01 PADSOCIAL+PADLSHOULDER").unwrap(), &none).is_err(), "two pad buttons");
        assert_eq!(allowed("talk", &pad::Bound::parse("9:0x10 PADSOCIAL").unwrap(), &none), Ok(()));
        // a chord holding its modifier: either way round, refused
        let with_ctrl = keys(&[("l1", "vk:0xa2 LCTRL")]);
        assert!(allowed("talk", &ctrl_p, &with_ctrl).is_err());
        let talking = keys(&[("talk", "vk:0xa2+vk:0x50 LCTRL+P")]);
        assert!(allowed("l1", &pad::Bound::parse("vk:0xa2 LCTRL").unwrap(), &talking).is_err());
        assert!(allowed("l1", &pad::Bound::parse("vk:0xa2+vk:0xa0 LCTRL+LSHIFT").unwrap(), &talking).is_err());
        assert_eq!(allowed("l1", &pad::Bound::parse("vk:0xa0 LSHIFT").unwrap(), &talking), Ok(()));
        // a chord is no other key's
        let l1 = keys(&[("l1", "vk:0xa0 LSHIFT")]);
        assert!(allowed("l2", &pad::Bound::parse("vk:0xa0 LSHIFT").unwrap(), &l1).is_err());
    }

    #[test]
    fn a_name_is_kept_clean_short_and_its_own_and_round_trips_the_file() {
        let mut file = Settings::default();
        assert_eq!(named(&file, ""), "Main");
        assert_eq!(named(&file, "l2"), "Three");
        assert_eq!(named(&file, "quick"), "Six");
        rename(&mut file, "name_l2", "  Trading \"| \"house\"\n").unwrap();
        assert_eq!(named(&Settings::parse(&file.render()), "l2"), "Trading house");
        rename(&mut file, "name_r1", "A name far too long for a tab").unwrap();
        assert_eq!(named(&file, "r1"), "A name far too l");
        assert!(rename(&mut file, "name_main", "trading HOUSE").is_err(), "another's name");
        assert!(rename(&mut file, "name_l1", "Six").is_err(), "another's default");
        assert!(rename(&mut file, "name_say", "Chat").is_err(), "dictation is no conversation");
        // empty, or the default, gives the default back and leaves nothing in the file
        rename(&mut file, "name_l2", "").unwrap();
        rename(&mut file, "name_r1", "Four").unwrap();
        assert_eq!((file.get("name_l2"), file.get("name_r1")), (None, None));
        assert_eq!(named(&file, "l2"), "Three");
    }

    #[test]
    fn permission_round_trips_for_only_the_selected_conversation() {
        let mut file = Settings::default();
        for slot in voice::Slot::CONVERSATIONS {
            let key = format!("dev_load_{}", voice::Slot::named(slot.key()));
            assert!(!dev_load(&file, slot.key()));
            set_conversation(&mut file, &key, "on").unwrap();
            let saved = Settings::parse(&file.render());
            for other in voice::Slot::CONVERSATIONS {
                assert_eq!(dev_load(&saved, other.key()), slot == other);
            }
            assert!(set_conversation(&mut file, &key, "yes").is_err());
            set_conversation(&mut file, &key, "off").unwrap();
            assert_eq!(file.get(&key), None);
        }
        assert!(set_conversation(&mut file, "dev_load_say", "on").is_err());
    }

    #[test]
    fn every_conversation_has_a_name_and_the_game_the_same_defaults() {
        let slots: Vec<&str> = voice::Slot::CONVERSATIONS.iter().map(|slot| slot.key()).collect();
        assert_eq!(CONVERSATIONS.iter().map(|c| c.slot).collect::<Vec<_>>(), slots);
        let lua = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("addon/WowCompanion_Link/Conversations.lua");
        let lua = std::fs::read_to_string(lua).unwrap();
        let line = lua.lines().find(|line| line.starts_with("local DEFAULTS")).expect("Conversations.lua's DEFAULTS");
        for c in CONVERSATIONS {
            let (slot, default) = (c.slot, c.default);
            let key = if slot.is_empty() { "[\"\"]".to_string() } else { slot.to_string() };
            assert!(line.contains(&format!("{key} = \"{default}\"")), "{line} lacks {key} = {default:?}");
        }
    }
}

fn set_conversation(file: &mut Settings, key: &str, value: &str) -> Result<(), String> {
    if key.starts_with("name_") {
        return rename(file, key, value);
    }
    if CONVERSATIONS.iter().any(|c| c.dev_load == key) && matches!(value, "on" | "off") {
        file.set(key, if value == "on" { value } else { "" });
        return Ok(());
    }
    Err(format!("{key} cannot be {value:?}."))
}

/// Save conversation settings immediately. Voice changes are acknowledged by the voice loop.
pub(crate) fn set(key: &str, value: &str, engine_label: fn(&str) -> Option<&'static str>) -> Option<Msg> {
    let value = value.trim();
    if key.starts_with("name_") || key.starts_with("dev_load_") {
        let mut file = Settings::load();
        let saved = set_conversation(&mut file, key, value)
            .and_then(|()| file.save().map_err(|err| format!("The settings file could not be written: {err}")));
        return Some(match saved {
            Ok(_) => {
                println!("  settings page: {key} = {value:?}");
                current(engine_label)
            }
            Err(why) => refuse("set", key, &why, engine_label),
        });
    }
    let running = now();
    let result = match key {
        "feedback" if FEEDBACK.contains(&value) => apply("feedback", value, Some(&running.feedback)),
        "speech" if SPEECH.contains(&value) => {
            if running.engines.iter().any(|each| each == value) {
                apply("speech", value, Some(&running.speech))
            } else {
                Err(format!("The {value} engine's model is not downloaded: download it in the setup window."))
            }
        }
        "mic" if !value.is_empty() => apply("mic", value, running.mic.as_deref()),
        _ => Err(format!("{key} cannot be {value:?}.")),
    };
    match result {
        Err(why) => Some(refuse("set", key, &why, engine_label)),
        Ok(()) => None,
    }
}

/// Write `key = value` and hand it to the voice loop, unless it already runs
/// with it. The loop's taking it sends `status` again (heartbeat.rs).
fn apply(key: &str, value: &str, running: Option<&str>) -> Result<(), String> {
    let mut file = Settings::load();
    if file.get(key) != Some(value) {
        file.set(key, value);
        file.save().map_err(|err| format!("The settings file could not be written: {err}"))?;
    }
    if running == Some(value) {
        return Ok(());
    }
    println!("  settings page: {key} = {value}");
    voice::change(key, value);
    Ok(())
}
