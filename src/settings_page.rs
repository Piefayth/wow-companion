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

use crate::{conversation, message::Msg, typed::{default_name, named}};
use wow_companion_pad as pad;
use wow_companion_voice::{self as voice, Roster, Slot};

const FEEDBACK: [&str; 3] = ["rumble", "beep", "both"];
const SPEECH: [&str; 3] = ["whisper", "streaming", "none"];

const NAME_MAX: usize = 16;

pub(crate) fn dev_load(file: &Settings, slot: &str) -> bool {
    file.get(&format!("dev_load_{}", Slot::named(slot))) == Some("on")
        && Roster::read(file).active.iter().any(|s| s.key() == slot)
}

/// No slot marker in a developer's terminal. A present, empty marker is Main.
pub(crate) fn dev_permission(file: &Settings) -> std::io::Result<()> {
    if let Some(slot) = std::env::var_os(wow_companion_settings::AGENT_SLOT) {
        let slot = slot.to_string_lossy();
        if !dev_load(file, &slot) {
            let name = named(file, &slot);
            return Err(std::io::Error::new(
                std::io::ErrorKind::PermissionDenied,
                format!("Live addon edits are off for the {name} conversation."),
            ));
        }
    }
    Ok(())
}

fn active(file: &Settings, wire: &str) -> Result<Slot, String> {
    Roster::read(file).active.into_iter().find(|s| s.wire() == wire)
        .ok_or_else(|| "There is no such open conversation.".into())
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
    let slot = active(file, key.strip_prefix("name_").unwrap())?;
    assign_name(file, &Roster::read(file), slot, value)
}

fn assign_name(file: &mut Settings, roster: &Roster, slot: Slot, value: &str) -> Result<(), String> {
    let used: std::collections::HashSet<_> = roster.active.iter().chain(&roster.archived)
        .filter(|s| **s != slot).map(|s| named(file, s.key()).to_lowercase()).collect();
    let default = default_name(slot.key());
    let mut name = clean(value);
    if name.is_empty() {
        name = default.clone();
        if slot.key().starts_with('c') && used.contains(&name.to_lowercase()) {
            let n = (1..).find(|i| !used.contains(&format!("chat {i}"))).unwrap();
            name = format!("Chat {n}");
        }
    }
    if used.contains(&name.to_lowercase()) {
        return Err(format!("Another conversation is already called {name}."));
    }
    file.set(&format!("name_{}", slot.wire()), if name == default { "" } else { &name });
    Ok(())
}

fn tab(file: &mut Settings, action: &str, value: &str) -> Result<(), String> {
    let mut roster = Roster::read(file);
    let (wire, arg) = value.split_once(' ').unwrap_or((value, ""));
    let missing = || "There is no such conversation.".to_string();
    match action {
        "new" => {
            let slot = roster.next().ok_or("All conversation IDs are in use. Restore an archived chat.")?;
            if slot.wire() != wire { return Err("The conversation list has changed. Try again.".into()); }
            assign_name(file, &roster, slot, arg)?;
            roster.active.push(slot);
        }
        "restore" => {
            let i = roster.archived.iter().position(|s| s.wire() == wire).ok_or_else(missing)?;
            roster.active.push(roster.archived.remove(i));
        }
        _ => {
            let i = roster.active.iter().position(|s| s.wire() == wire).ok_or_else(missing)?;
            let slot = roster.active[i];
            match action {
                "archive" if slot != Slot::MAIN => {
                    roster.archived.push(roster.active.remove(i));
                }
                "left" if i > 0 => roster.active.swap(i, i - 1),
                "right" if i + 1 < roster.active.len() => roster.active.swap(i, i + 1),
                "pin" if slot != Slot::MAIN && (arg == "off" || pad::KEYS[1..6].contains(&arg)) => {
                    for (key, pinned) in roster.pins {
                        if slot == pinned { file.set(&format!("pin_{key}"), "off"); }
                    }
                    if arg != "off" { file.set(&format!("pin_{arg}"), wire); }
                    return Ok(());
                }
                _ => return Err("That conversation change is unavailable.".into()),
            }
        }
    }
    roster.save(file);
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
    if option(&options, "stream_model").is_some_and(|folder| wow_companion_settings::stream_model::missing(Path::new(folder)).is_empty()) {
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
    let saved = conversation::selection(file, wire);
    let model = saved.model.unwrap_or_default();
    let mut agent = Msg::table().text("slot", wire).text("cli", saved.cli)
        .text("model", model).text("full", saved.model_or(fallback).unwrap_or_default());
    if let Some(e) = conversation::catalogs().find(|e| e.cli == saved.cli) {
        let (short, tier) = e.model(model).unwrap_or_else(|| (model.to_owned(), 0));
        let effort = saved.effort.or(e.default_effort).unwrap_or_default();
        let rank = e.efforts.iter().position(|s| *s == effort).map_or(tier, |i| (i + 1) as u8);
        agent = agent.text("label", e.label).text("icon", e.icon).text("short", &short).int("rank", rank);
        if !e.efforts.is_empty() { agent = agent.text("effort", effort); }
    }
    agent
}

/// The catalog describes the choices once. Each slot also carries its raw model
/// (including a custom ID) and the effective model when the default is known.
fn conversations(settings: Msg, file: &Settings, roster: &Roster, fallback: &str) -> Msg {
    let catalog = conversation::catalogs().map(|e| {
        let models = e.models.iter().map(|(id, short)| Msg::table().text("id", id).text("short", short))
            .chain(e.variants.iter().map(|group| {
                let choices = group.choices.iter().map(|(id, label, tier)|
                    Msg::table().text("id", id).text("label", label).int("tier", *tier)).collect();
                Msg::table().text("short", group.label).text("preferred", group.preferred).list("variants", choices)
            })).collect();
        let mut efforts: Vec<_> = e.efforts.iter().map(|s| s.to_string()).collect();
        if !efforts.is_empty() && e.default_effort.is_none() { efforts.insert(0, String::new()); }
        Msg::table().text("cli", e.cli).text("label", e.label).list("models", models)
            .text("preferred", e.default_effort.unwrap_or_default()).texts("efforts", efforts)
    }).collect();
    let agents = roster.active.iter().map(|&slot| {
        let pin = roster.pins.iter().find(|p| p.1 == slot).map_or("", |p| p.0);
        agent_status(file, slot.wire(), fallback).text("name", &named(file, slot.key())).text("pin", pin)
            .text("devLoad", if file.get(&format!("dev_load_{}", slot.wire())) == Some("on") { "on" } else { "off" })
    }).collect();
    let archived = roster.archived.iter().map(|s| Msg::table().text("slot", s.wire()).text("name", &named(file, s.key()))).collect();
    let settings = if let Some(next) = roster.next() { settings.text("nextSlot", next.wire()) } else { settings };
    settings.list("catalog", catalog).list("agents", agents).list("archived", archived)
}

/// Sent on connection, when settings or inputs change, and in reply to edits.
fn status(mic: bool, mics: &[voice::Input]) -> Msg {
    let running = now();
    let mut settings = Msg::table();
    for (key, bound) in &running.keys {
        settings = settings.text(key, &bound.name());
    }
    settings = settings.text("feedback", &running.feedback).text("speech", &running.speech);
    if let Some(mic) = &running.mic {
        let label = voice::Input::selected(mics, mic);
        settings = settings.text("mic", label.map_or("Unavailable", |i| mics[i].label.as_str()));
    }
    settings = settings.texts("engines", running.engines).texts("mics", mics.iter().map(|d| d.label.clone()).collect());
    let file = match Settings::read() {
        Ok(file) => file,
        Err(err) => {
            eprintln!("settings.toml: {err}");
            return Msg::new("status").flag("mic", mic).text("error", &err.to_string());
        }
    };
    let roster = Roster::read(&file);
    let settings = conversations(settings, &file, &roster, &running.agent);
    Msg::new("status").flag("mic", mic).msg("settings", settings)
}

/// Serialize sampling (including device enumeration) and revision assignment.
pub(crate) fn current() -> (Msg, u64) {
    static LAST: std::sync::Mutex<Option<(Msg, u64)>> = std::sync::Mutex::new(None);
    let mut last = LAST.lock().unwrap_or_else(|p| p.into_inner());
    let msg = status(!voice::MIC_GONE.load(std::sync::atomic::Ordering::Relaxed), &voice::input_names());
    if let Some((previous, v)) = last.as_ref() && *previous == msg { return (msg, *v) }
    let v = crate::channel::revision();
    *last = Some((msg.clone(), v));
    (msg, v)
}

/// The answer saying what went wrong in the row of `key`: `bind` or `set`.
fn refuse(field: &'static str, key: &str, why: &str) -> Msg {
    println!("  settings page: {field} {key} refused: {why}");
    Msg::new("answer").msg(field, Msg::table().text("key", key).text("error", why))
}

/// `bind <key> <capture> start|cancel|<NAME>+...`: a key set by pressing its buttons (a
/// pad's, the keyboard's or the mouse's) on the page, every button that went
/// down named as WoW names it. Returns the `status` to send the page, if any.
pub(crate) fn bind(key: &str, id: &str, what: &str) -> Option<Msg> {
    let refused = |why: &str| Msg::new("answer").msg("bind", Msg::table().text("key", key).text("capture", id).text("error", why));
    let Some(key) = pad::KEYS.iter().find(|each| **each == key).copied() else {
        return Some(refused("The companion has no such button."));
    };
    match what {
        "start" => {
            voice::start_capture(key, id);
            println!("  settings page: waiting for the {key} press");
            Some(Msg::new("answer").text("binding", id))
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
            // taken: answered at once (an edit that changes nothing is done now);
            // the held status shows the new binding once the voice loop has it
            Some(match result {
                Ok(()) => Msg::new("answer"),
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
        for slot in Roster::read(&file).active {
            let key = format!("dev_load_{}", slot.wire());
            assert!(!dev_load(&file, slot.key()));
            set_conversation(&mut file, &key, "on").unwrap();
            let saved = Settings::parse(&file.render()).unwrap();
            for other in Roster::read(&file).active {
                assert_eq!(dev_load(&saved, other.key()), slot == other);
            }
            assert!(set_conversation(&mut file, &key, "yes").is_err());
            set_conversation(&mut file, &key, "off").unwrap();
            assert_eq!(file.get(&key), None);
        }
        assert!(set_conversation(&mut file, "dev_load_say", "on").is_err());
        for invalid in ["main", "say", "c1", "other"] {
            file.set(&format!("dev_load_{invalid}"), "on");
            assert!(!dev_load(&file, invalid));
        }
    }

    #[test]
    fn agent_choices_round_trip_without_crossing_conversations() {
        let mut file = Settings::default();
        file.set("agent_model_l1", "my-custom-model");
        for e in conversation::catalogs() {
            for &(model, short) in e.models {
                for &effort in e.efforts.iter().chain([""].iter()) {
                    let id = if model.is_empty() { "-" } else { model };
                    let value = if e.efforts.is_empty() { format!("{} {id}", e.cli) }
                        else { format!("{} {id} {}", e.cli, if effort.is_empty() { "-" } else { effort }) };
                    set_conversation(&mut file, "agent_cli_main", &value).unwrap();
                    let saved = Settings::parse(&file.render()).unwrap();
                    let choice = conversation::selection(&saved, "main");
                    assert_eq!((choice.cli, choice.model.unwrap_or_default(), choice.effort.unwrap_or_default()), (e.cli, model, effort));
                    let status = conversations(Msg::table(), &saved, &Roster::read(&saved), "fallback").lua();
                    let active = agent_status(&saved, "main", "fallback").lua();
                    assert!(status.contains(active.trim_end_matches(" }")));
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
            for group in e.variants {
                for (id, _, tier) in group.choices {
                    set_conversation(&mut file, "agent_cli_main", &format!("{} {id}", e.cli)).unwrap();
                    assert_eq!(conversation::selection(&file, "main").model, Some(*id));
                    let status = conversations(Msg::table(), &file, &Roster::read(&file), "").lua();
                    assert!(status.contains(&format!("preferred = {:?}", group.preferred)));
                    assert!(status.contains(&format!("tier = {tier}")));
                    set_conversation(&mut file, "agent_cli_main", &format!("{} -", e.cli)).unwrap();
                    assert_eq!(conversation::selection(&file, "main").model, None);
                }
            }
        }
        assert_eq!(file.get("agent_model_l1"), Some("my-custom-model"));
        // Atomic 3-part cli + model + effort switches in one write and rejects invalid effort cleanly.
        let with_eff = conversation::catalogs().find(|e| !e.efforts.is_empty()).unwrap();
        let non_empty_model = with_eff.models.iter().find(|m| !m.0.is_empty()).unwrap().0;
        let before = file.clone();
        assert!(set_conversation(&mut file, "agent_cli_main", &format!("{} {} bogus", with_eff.cli, non_empty_model)).is_err());
        assert_eq!(file, before);
        let eff = with_eff.efforts[with_eff.efforts.len() - 1];
        set_conversation(&mut file, "agent_cli_main", &format!("{} {} {}", with_eff.cli, non_empty_model, eff)).unwrap();
        let saved = Settings::parse(&file.render()).unwrap();
        let choice = conversation::selection(&saved, "main");
        assert_eq!((choice.cli, choice.model, choice.effort), (with_eff.cli, Some(non_empty_model), Some(eff)));
        assert_eq!(saved.get("agent_model_l1"), Some("my-custom-model"));
    }

    #[test]
    fn switching_engines_is_atomic_and_rejects_unknown_values() {
        let mut file = Settings::default();
        file.set("agent_model_quick", "custom");
        file.set("think_quick", "custom-think");
        let original = conversation::selection(&file, "quick").cli.to_owned();
        set_conversation(&mut file, "agent_cli_quick", &format!("{original} custom high")).unwrap();
        assert_eq!(file.get("agent_model_quick"), Some("custom"));
        assert_eq!(file.get("think_quick"), Some("custom-think"));
        for (field, value) in [("cli", "unknown"), ("model", "unknown"), ("effort", "unknown"), ("other", "on")] {
            assert!(set_conversation(&mut file, &format!("agent_{field}_quick"), value).is_err());
        }
        assert!(set_conversation(&mut file, "agent_model_say", "").is_err());
        for e in conversation::catalogs().filter(|e| e.cli != original) {
            let before = file.render();
            assert!(set_conversation(&mut file, "agent_cli_quick", &format!("{} unknown -", e.cli)).is_err());
            assert_eq!(file.render(), before);
            let model = e.models.iter().find(|(id, ..)| !id.is_empty()).map(|m| m.0)
                .unwrap_or_else(|| e.variants[0].preferred);
            let tail = if e.efforts.is_empty() { "" } else { " -" };
            set_conversation(&mut file, "agent_cli_quick", &format!("{} {model}{tail}", e.cli)).unwrap();
            let saved = Settings::parse(&file.render()).unwrap();
            assert_eq!(saved.get("agent_cli_quick"), Some(e.cli));
            assert_eq!(saved.get("agent_model_quick"), Some(model));
            assert_eq!(saved.get("agent_effort_quick"), None);
            assert_eq!(saved.get("think_quick"), None);
        }
    }

    #[test]
    fn only_main_must_stay_open_and_full_rosters_never_recycle_archives() {
        let mut file = Settings::default();
        for wire in ["l1", "l2", "r1", "r2", "quick"] { tab(&mut file, "archive", wire).unwrap(); }
        assert!(tab(&mut file, "archive", "main").is_err());
        assert_eq!(Roster::read(&file).active, [Slot::MAIN]);
        file.set("conversations", "main -c249");
        assert!(tab(&mut file, "new", "c250").is_err());
        tab(&mut file, "restore", "c249").unwrap();
        assert_eq!(Roster::read(&file).active[1].index(), 254);
    }

    #[test]
    fn generated_names_do_not_block_creation_or_overwrite_an_existing_name() {
        let mut file = Settings::default();
        file.set("name_main", "CHAT 1");
        assert!(tab(&mut file, "new", "c1 Chat 1").is_err());
        assert_eq!(file.get("conversations"), None);
        tab(&mut file, "new", "c1").unwrap();
        tab(&mut file, "new", "c2").unwrap();
        assert_eq!((named(&file, "c1"), named(&file, "c2")), ("Chat 2".into(), "Chat 3".into()));
    }

    #[test]
    fn upgraded_tabs_keep_their_keys_settings_and_archived_history_owners() {
        let mut file = Settings::parse(r#"
            name_l1 = "Addons"
            name_l2 = "Trade"
            name_r1 = "Misc"
            name_r2 = "Guide"
            agent_model_l2 = "custom"
        "#).unwrap();
        let names = |f: &Settings| Roster::read(f).active.iter().map(|s| named(f, s.key())).collect::<Vec<_>>();
        assert_eq!(names(&file), ["Main", "Addons", "Trade", "Misc", "Guide", "Six"]);
        for i in 1..=10 {
            set_conversation(&mut file, "tab_new", &format!("c{i}")).unwrap();
        }
        assert_eq!(names(&file)[15], "Chat 10");
        set_conversation(&mut file, "name_c10", "Raids").unwrap();
        set_conversation(&mut file, "tab_left", "c10").unwrap();
        set_conversation(&mut file, "tab_pin", "c10 l1").unwrap();
        set_conversation(&mut file, "dev_load_c10", "on").unwrap();
        let e = conversation::catalogs().find(|e| !e.efforts.is_empty()).unwrap();
        let model = e.models.iter().find(|m| !m.0.is_empty()).unwrap().0;
        set_conversation(&mut file, "agent_cli_c10", &format!("{} {model} {}", e.cli, e.efforts[0])).unwrap();
        for (key, value) in [("tab_archive","main"), ("tab_new","c10"), ("tab_pin","c10 say"), ("agent_model_c11",""), ("name_c9","raids")] {
            let before = file.clone();
            assert!(set_conversation(&mut file, key, value).is_err());
            assert_eq!(file, before);
        }
        set_conversation(&mut file, "tab_archive", "c10").unwrap();
        let mut file = Settings::parse(&file.render()).unwrap();
        assert!(!names(&file).contains(&"Raids".into()));
        assert!(!dev_load(&file, "c10"));
        assert!(set_conversation(&mut file, "name_c10", "Other").is_err());
        assert_eq!(Roster::read(&file).next().unwrap().wire(), "c11");
        set_conversation(&mut file, "tab_restore", "c10").unwrap();
        let saved = Settings::parse(&file.render()).unwrap();
        assert_eq!(names(&saved)[15], "Raids");
        let agent = conversation::selection(&saved, "c10");
        assert_eq!((agent.cli, agent.model, agent.effort), (e.cli, Some(model), Some(e.efforts[0])));
        assert_eq!(conversation::selection(&saved, "l2").model, Some("custom"));
        assert!(dev_load(&saved, "c10"));
        assert_eq!(Roster::read(&saved).pins[0].1.key(), "c10");
        assert_eq!(crate::stream::conversation("c10"), Some(15));
    }

    #[test]
    fn conversation_save_never_holds_the_pad_roster_lock() {
        let (entered, in_save) = std::sync::mpsc::channel();
        let (release, done) = std::sync::mpsc::channel();
        let saving = std::thread::spawn(move || {
            save_conversation("name_l1", "Raids", |edit| {
                entered.send(()).unwrap();
                done.recv().unwrap();
                let mut file = Settings::default();
                edit(&mut file, "name_l1", "Raids")?;
                Ok(file)
            })
        });
        in_save.recv_timeout(std::time::Duration::from_secs(2)).unwrap();
        let (published, saw) = std::sync::mpsc::channel();
        let pad = std::thread::spawn(move || {
            Roster::read(&Settings::default()).publish();
            published.send(()).unwrap();
        });
        let unlocked = saw.recv_timeout(std::time::Duration::from_secs(2));
        release.send(()).unwrap();
        pad.join().unwrap();
        let saved = saving.join().unwrap().unwrap();
        unlocked.expect("settings save held the pad roster lock");
        assert_eq!(named(&saved, "l1"), "Raids");
    }

    #[test]
    fn every_conversation_has_a_name_and_the_game_the_same_defaults() {
        let lua = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("addon/WowCompanion_Link/Conversations.lua");
        let lua = std::fs::read_to_string(lua).unwrap();
        let line = lua.lines().find(|line| line.starts_with("local DEFAULTS")).expect("Conversations.lua's DEFAULTS");
        for c in Roster::read(&Settings::default()).active {
            let (slot, default) = (c.key(), default_name(c.key()));
            let key = if slot.is_empty() { "[\"\"]".to_string() } else { slot.to_string() };
            assert!(line.contains(&format!("{key} = \"{default}\"")), "{line} lacks {key} = {default:?}");
        }
    }
}

/// A selection replaces all three saved fields in one validated write.
fn set_agent(file: &mut Settings, key: &str, value: &str) -> Result<(), String> {
    let invalid = || format!("{key} cannot be {value:?}.");
    let wire = key.strip_prefix("agent_cli_").ok_or_else(invalid)?;
    active(file, wire)?;
    let (cli, rest) = value.split_once(' ').ok_or_else(invalid)?;
    let e = conversation::catalogs().find(|e| e.cli == cli).ok_or_else(invalid)?;
    let (model, effort) = if e.efforts.is_empty() { (rest, "") }
        else { rest.rsplit_once(' ').ok_or_else(invalid)? };
    if model.is_empty() || (!e.efforts.is_empty() && effort.is_empty()) { return Err(invalid()); }
    let model = if model == "-" { "" } else { model };
    let effort = if effort == "-" { "" } else { effort };
    let saved = conversation::selection(file, wire);
    if !(saved.cli == cli && saved.model == Some(model)) && e.model(model).is_none() { return Err(invalid()); }
    if !effort.is_empty() && !e.efforts.contains(&effort) { return Err(invalid()); }
    let switching = saved.cli != cli;
    file.set(key, cli);
    file.set(&format!("agent_model_{wire}"), model);
    file.set(&format!("agent_effort_{wire}"), effort);
    if switching {
        file.set(&format!("think_{wire}"), "");
    }
    Ok(())
}

fn set_conversation(file: &mut Settings, key: &str, value: &str) -> Result<(), String> {
    if let Some(action) = key.strip_prefix("tab_") { return tab(file, action, value); }
    if key.starts_with("agent_") { return set_agent(file, key, value); }
    if key.starts_with("name_") {
        return rename(file, key, value);
    }
    if let Some(wire) = key.strip_prefix("dev_load_").filter(|_| matches!(value, "on" | "off")) {
        active(file, wire)?;
        file.set(key, if value == "on" { value } else { "" });
        return Ok(());
    }
    Err(format!("{key} cannot be {value:?}."))
}

fn apply_conversation(file: &mut Settings, key: &str, value: &str) -> std::io::Result<()> {
    set_conversation(file, key, value).map_err(std::io::Error::other)
}

fn save_conversation(
    key: &str,
    value: &str,
    persist: impl FnOnce(fn(&mut Settings, &str, &str) -> std::io::Result<()>) -> std::io::Result<Settings>,
) -> std::io::Result<Settings> {
    let wire = value.split_whitespace().next().unwrap_or("");
    let archive = (key == "tab_archive").then(|| Slot::conversation(wire).filter(|&slot| slot != Slot::MAIN)).flatten();
    let saved = match archive {
        Some(slot) => crate::ledger::when_idle(slot.key(), || persist(apply_conversation))?,
        None => persist(apply_conversation)?,
    };
    Roster::read(&saved).publish();
    Ok(saved)
}

/// Save conversation settings immediately. Voice changes are acknowledged by the voice loop.
pub(crate) fn set(key: &str, value: &str) -> Option<Msg> {
    let value = value.trim();
    if key.starts_with("tab_") || key.starts_with("name_") || key.starts_with("dev_load_") || key.starts_with("agent_") {
        let saved = save_conversation(key, value, |edit| Settings::update(|file| edit(file, key, value)));
        return Some(match saved {
            Ok(_) => {
                println!("  settings page: {key} = {value:?}");
                let msg = Msg::new("answer");
                if matches!(key, "tab_new" | "tab_restore") {
                    let field = if key == "tab_new" { "created" } else { "restored" };
                    msg.text(field, value.split_whitespace().next().unwrap())
                } else { msg }
            }
            Err(why) => refuse("set", key, &why.to_string()),
        });
    }
    let running = now();
    let result = match key {
        "feedback" if FEEDBACK.contains(&value) => apply("feedback", value, Some(&running.feedback)),
        "speech" if SPEECH.contains(&value) => {
            if running.engines.iter().any(|each| each == value) {
                voice::change("speech", value);
                Ok(())
            } else {
                Err(format!("The {value} engine's model is not downloaded: download it in the setup window."))
            }
        }
        "mic" if !value.is_empty() => {
            let inputs = voice::input_names();
            let mut matches = inputs.iter().filter(|d| d.label == value);
            match (matches.next(), matches.next()) {
                (Some(input), None) => apply("mic", input.setting(), running.mic.as_deref()),
                _ => Err("Microphone disconnected or ambiguous. Select a listed input.".into()),
            }
        }
        _ => Err(format!("{key} cannot be {value:?}.")),
    };
    Some(match result {
        Err(why) => refuse("set", key, &why),
        // taken: the held status shows it once the voice loop has it
        Ok(()) => Msg::new("answer"),
    })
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
