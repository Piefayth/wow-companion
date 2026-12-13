//! The game's settings page, the companion's half
//! (docs/proposals/settings-in-game.md). The companion is the one truth for its
//! settings: `status` shows the page what this companion runs with and the mics
//! there are. The command sink in requests.rs handles `bind` and `set`
//! when an uplink delivers them. A change is written to
//! settings.toml and handed to the voice loop, which takes it between presses
//! (`voice::change`): no restart, so a request in flight never holds one up.
//! Conversation edits are saved directly. The page receives their
//! new status immediately, and each request reads its conversation's settings.

use std::path::Path;

use wow_companion_settings::Settings;

use crate::{agent::engine, message::Msg};
use wow_companion_pad as pad;
use wow_companion_voice as voice;

const FEEDBACK: [&str; 3] = ["rumble", "beep", "both"];
const SPEECH: [&str; 3] = ["whisper", "streaming", "none"];

struct Conversation {
    slot: &'static str,
    default: &'static str,
    name: &'static str,
    wire: &'static str,
    dev_load: &'static str,
}

macro_rules! conversation {
    ($slot:literal, $wire:literal, $default:literal) => {
        Conversation {
            slot: $slot,
            default: $default,
            name: concat!("name_", $wire),
            wire: $wire,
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
    agent: String,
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
        agent: option(&options, "agent").unwrap_or_default().to_owned(),
    }
}

fn agent_status(file: &Settings, wire: &str, fallback: &str) -> Msg {
    let saved = engine::selection(file, wire);
    let model = saved.model.unwrap_or_default();
    let mut agent = Msg::table().text("slot", wire).text("cli", saved.cli)
        .text("model", model).text("full", saved.model_or(fallback).unwrap_or_default());
    if let Some(e) = engine::catalogs().find(|e| e.cli == saved.cli) {
        let (_, short, tier) = e.models.iter().copied().find(|(id, ..)| *id == model).unwrap_or((model, model, 0));
        let effort = saved.effort.or(e.default_effort).unwrap_or_default();
        let rank = e.efforts.iter().position(|s| *s == effort).map_or(tier, |i| (i + 1) as u8);
        agent = agent.text("label", e.label).text("icon", e.icon).text("short", short).int("rank", rank);
        if !e.efforts.is_empty() { agent = agent.text("effort", effort); }
    }
    agent
}

/// The catalog describes the choices once. Each slot also carries its raw model
/// (including a custom ID) and the effective model when the default is known.
fn conversations(mut settings: Msg, file: &Settings, fallback: &str) -> Msg {
    let catalog = engine::catalogs().map(|e| {
        let models = e.models.iter().map(|(id, short, _)| Msg::table().text("id", id).text("short", short)).collect();
        let mut efforts: Vec<_> = e.efforts.iter().map(|s| s.to_string()).collect();
        if !efforts.is_empty() && e.default_effort.is_none() { efforts.insert(0, String::new()); }
        Msg::table().text("cli", e.cli).text("label", e.label).list("models", models)
            .texts("efforts", efforts)
    }).collect();
    let mut agents = Vec::new();
    for c in CONVERSATIONS {
        settings = settings.text(c.dev_load, if dev_load(file, c.slot) { "on" } else { "off" });
        if let Some(name) = file.get(c.name) {
            settings = settings.text(c.name, name);
        }
        agents.push(agent_status(file, c.wire, fallback));
    }
    settings.list("catalog", catalog).list("agents", agents)
}

/// Sent on connection, when settings or inputs change, and in reply to edits.
pub(crate) fn status(mic: bool, mics: &[String]) -> Msg {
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
    let settings = conversations(settings, &Settings::load(), &running.agent);
    let mut msg = Msg::new("status").flag("mic", mic).msg("settings", settings);
    if let Some(binding) = voice::active_capture() {
        msg = msg.text("binding", &binding);
    }
    msg
}

/// `status` as it stands now.
fn current() -> Msg {
    status(!voice::MIC_GONE.load(std::sync::atomic::Ordering::Relaxed), &voice::input_names())
}

/// `status` with what went wrong in the row of `key`: `bind` or `set`.
fn refuse(field: &'static str, key: &str, why: &str) -> Msg {
    println!("  settings page: {field} {key} refused: {why}");
    current().msg(field, Msg::table().text("key", key).text("error", why))
}

/// `bind <key> <capture> start|cancel|<NAME>+...`: a key set by pressing its buttons (a
/// pad's, the keyboard's or the mouse's) on the page, every button that went
/// down named as WoW names it. Returns the `status` to send the page, if any.
pub(crate) fn bind(key: &str, id: &str, what: &str) -> Option<Msg> {
    let refused = |why: &str| current().msg("bind", Msg::table().text("key", key).text("capture", id).text("error", why));
    let Some(key) = pad::KEYS.iter().find(|each| **each == key).copied() else {
        return Some(refused("The companion has no such button."));
    };
    match what {
        "start" => {
            voice::start_capture(key, id);
            println!("  settings page: waiting for the {key} press");
            Some(current())
        }
        "cancel" => {
            voice::finish_capture(key, id);
            None
        }
        names => {
            let Some(presses) = voice::finish_capture(key, id) else {
                return Some(refused("The companion was not waiting for that press. Try again."));
            };
            let names: Vec<String> = names.split('+').map(str::to_string).collect();
            let result = if presses.is_empty() {
                Err("No press of a button reached the companion. Press it again.".to_string())
            } else if presses.len() != names.len() {
                Err(format!("The companion saw {} buttons go down and the game {}. Press it again.", presses.len(), names.len()))
            } else {
                bound(key, pad::Bound { presses, names })
            };
            Some(match result {
                Ok(()) => current(),
                Err(why) => refused(&why),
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

    #[test]
    fn a_late_binding_response_returns_a_refusal() {
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            tx.send(bind("talk", "expired", "PAD1").unwrap().lua()).unwrap();
        });
        let answer = rx.recv_timeout(std::time::Duration::from_secs(3)).expect("late response stalled");
        assert!(answer.contains("not waiting"), "{answer}");
    }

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
        assert_eq!(named(&Settings::parse(&file.render()).unwrap(), "l2"), "Trading house");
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
            let saved = Settings::parse(&file.render()).unwrap();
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
    fn agent_choices_round_trip_without_crossing_conversations() {
        let mut file = Settings::default();
        file.set("agent_model_l1", "my-custom-model");
        for e in engine::catalogs() {
            set_conversation(&mut file, "agent_cli_main", e.cli).unwrap();
            for &(model, short, _) in e.models {
                set_conversation(&mut file, "agent_model_main", model).unwrap();
                for &effort in e.efforts.iter().chain([""].iter()) {
                    set_conversation(&mut file, "agent_effort_main", effort).unwrap();
                    let saved = Settings::parse(&file.render()).unwrap();
                    let choice = engine::selection(&saved, "main");
                    assert_eq!((choice.cli, choice.model.unwrap_or_default(), choice.effort.unwrap_or_default()), (e.cli, model, effort));
                    let status = conversations(Msg::table(), &saved, "fallback").lua();
                    let active = agent_status(&saved, "main", "fallback").lua();
                    assert!(status.contains(&active));
                    for (key, value) in [("cli", e.cli), ("model", model), ("short", short), ("icon", e.icon)] {
                        assert!(active.contains(&format!("{key} = {value:?}")), "{active}");
                    }
                    if !e.efforts.is_empty() {
                        let effective = choice.effort.or(e.default_effort).unwrap_or_default();
                        assert!(active.contains(&format!("effort = {effective:?}")), "{active}");
                    }
                    assert!(status.contains("model = \"my-custom-model\""));
                }
            }
            if e.efforts.is_empty() {
                assert!(set_conversation(&mut file, "agent_effort_main", "high").is_err());
            }
        }
        assert_eq!(file.get("agent_model_l1"), Some("my-custom-model"));
    }

    #[test]
    fn switching_engines_is_atomic_and_rejects_unknown_values() {
        let mut file = Settings::default();
        file.set("agent_model_quick", "custom");
        set_conversation(&mut file, "agent_effort_quick", "high").unwrap();
        assert_eq!(file.get("agent_model_quick"), Some("custom"));
        for (field, value) in [("cli", "unknown"), ("model", "unknown"), ("effort", "unknown"), ("other", "on")] {
            assert!(set_conversation(&mut file, &format!("agent_{field}_quick"), value).is_err());
        }
        assert!(set_conversation(&mut file, "agent_model_say", "").is_err());
        let original = engine::selection(&file, "quick").cli.to_owned();
        for e in engine::catalogs().filter(|e| e.cli != original) {
            let before = file.render();
            assert!(set_conversation(&mut file, "agent_cli_quick", &format!("{} unknown", e.cli)).is_err());
            assert_eq!(file.render(), before);
            let model = e.models.iter().find(|(id, ..)| !id.is_empty()).unwrap().0;
            set_conversation(&mut file, "agent_cli_quick", &format!("{} {model}", e.cli)).unwrap();
            let saved = Settings::parse(&file.render()).unwrap();
            assert_eq!(saved.get("agent_cli_quick"), Some(e.cli));
            assert_eq!(saved.get("agent_model_quick"), Some(model));
            assert_eq!(saved.get("agent_effort_quick"), None);
        }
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

/// A model under a different CLI is one edit: `set agent_cli_<slot> <cli> [model]`.
/// Validate the entire change before dropping the old engine's overrides.
fn set_agent(file: &mut Settings, key: &str, value: &str) -> Result<(), String> {
    let invalid = || format!("{key} cannot be {value:?}.");
    let (field, wire) = key.strip_prefix("agent_").and_then(|s| s.split_once('_')).ok_or_else(invalid)?;
    if !CONVERSATIONS.iter().any(|c| c.wire == wire) { return Err(invalid()); }
    let saved = engine::selection(file, wire);
    let (cli, model) = match field {
        "cli" => value.split_once(' ').unwrap_or((value, "")),
        "model" => (saved.cli, value),
        "effort" => {
            let e = engine::catalogs().find(|e| e.cli == saved.cli).ok_or_else(invalid)?;
            if !value.is_empty() && !e.efforts.contains(&value) { return Err(invalid()); }
            file.set(key, value);
            return Ok(());
        }
        _ => return Err(invalid()),
    };
    let e = engine::catalogs().find(|e| e.cli == cli).ok_or_else(invalid)?;
    if cli == saved.cli && (saved.model == Some(model) || field == "cli" && model.is_empty()) { return Ok(()); }
    if !e.models.iter().any(|(id, ..)| *id == model) { return Err(invalid()); }
    if cli != saved.cli {
        file.set(key, e.cli);
        file.set(&format!("agent_effort_{wire}"), "");
    }
    file.set(&format!("agent_model_{wire}"), model);
    Ok(())
}

fn set_conversation(file: &mut Settings, key: &str, value: &str) -> Result<(), String> {
    if key.starts_with("agent_") { return set_agent(file, key, value); }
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
pub(crate) fn set(key: &str, value: &str) -> Option<Msg> {
    let value = value.trim();
    if key.starts_with("name_") || key.starts_with("dev_load_") || key.starts_with("agent_") {
        let saved = Settings::update(|file| set_conversation(file, key, value).map_err(std::io::Error::other));
        return Some(match saved {
            Ok(_) => {
                println!("  settings page: {key} = {value:?}");
                current()
            }
            Err(why) => refuse("set", key, &why.to_string()),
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
        Err(why) => Some(refuse("set", key, &why)),
        Ok(()) => None,
    }
}

/// Write `key = value` and hand it to the voice loop, unless it already runs
/// with it. The loop's taking it sends `status` again (heartbeat.rs).
fn apply(key: &str, value: &str, running: Option<&str>) -> Result<(), String> {
    Settings::update(|file| { file.set(key, value); Ok(()) })
        .map_err(|err| format!("The settings file could not be written: {err}"))?;
    if running == Some(value) {
        return Ok(());
    }
    println!("  settings page: {key} = {value}");
    voice::change(key, value);
    Ok(())
}
