//! One byte identifies a destination for its entire lifetime. Order and voice
//! shortcuts may change, including while a previous clip is being transcribed.
use std::sync::{LazyLock, Mutex};
use wow_companion_settings::Settings;

const ORIGINAL: [&str; 6] = ["", "l1", "l2", "r1", "r2", "quick"];
static KEYS: LazyLock<Vec<String>> = LazyLock::new(|| {
    ORIGINAL.map(String::from).into_iter()
        .chain((1..=Slot::COUNT - ORIGINAL.len()).map(|i| format!("c{i}")))
        .chain(["say".into()]).collect()
});

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Slot(u8);

impl Slot {
    pub const MAIN: Self = Self(0);
    pub const DICTATION: Self = Self(u8::MAX);
    pub const COUNT: usize = u8::MAX as usize;

    pub fn conversations() -> impl Iterator<Item = Self> {
        (0..Self::DICTATION.0).map(Self)
    }

    pub fn conversation(name: &str) -> Option<Self> {
        let name = if name.eq_ignore_ascii_case("main") { "" } else { name };
        KEYS[..Self::COUNT].iter().position(|k| k.eq_ignore_ascii_case(name)).map(|i| Self(i as u8))
    }

    pub fn index(self) -> u8 { self.0 }
    pub fn key(self) -> &'static str { &KEYS[self.0 as usize] }
    pub fn named(key: &str) -> &str { if key.is_empty() { "main" } else { key } }
    pub fn wire(self) -> &'static str { Self::named(self.key()) }
}

#[derive(Clone)]
pub struct Roster {
    pub active: Vec<Slot>,
    pub archived: Vec<Slot>,
    pub pins: Vec<(&'static str, Slot)>,
}

impl Roster {
    pub fn read(file: &Settings) -> Self {
        let mut active = vec![];
        let mut archived = vec![];
        for word in file.get("conversations").unwrap_or("main l1 l2 r1 r2 quick").split_whitespace() {
            let Some(slot) = Slot::conversation(word.trim_start_matches('-')) else { continue };
            if active.contains(&slot) || archived.contains(&slot) { continue }
            if word.starts_with('-') && slot != Slot::MAIN { archived.push(slot) } else { active.push(slot) }
        }
        if !active.contains(&Slot::MAIN) { active.insert(0, Slot::MAIN); }
        let pins = ORIGINAL[1..].iter().copied().filter_map(|key| {
            let slot = Slot::conversation(file.get(&format!("pin_{key}")).unwrap_or(key))?;
            active.contains(&slot).then_some((key, slot))
        }).collect();
        Self { active, archived, pins }
    }

    pub fn save(&self, file: &mut Settings) {
        let names = self.active.iter().map(|s| s.wire().to_owned())
            .chain(self.archived.iter().map(|s| format!("-{}", s.wire()))).collect::<Vec<_>>();
        file.set("conversations", &names.join(" "));
    }

    pub fn next(&self) -> Option<Slot> {
        let last = self.active.iter().chain(&self.archived).map(|s| s.index()).max()?.max(ORIGINAL.len() as u8 - 1);
        (last < Slot::DICTATION.index() - 1).then(|| Slot(last + 1))
    }

    pub fn publish(self) { *CURRENT.lock().unwrap() = self; }

    pub fn update(save: impl FnOnce() -> std::io::Result<Settings>) -> std::io::Result<()> {
        Self::read(&save()?).publish();
        Ok(())
    }

    fn pick(self, chord: Option<&str>) -> Picker {
        let mut pick = Picker { roster: self, slot: Slot::MAIN, browsing: false };
        if let Some(key) = chord { pick.press(key); }
        pick
    }
}

static CURRENT: LazyLock<Mutex<Roster>> = LazyLock::new(|| Mutex::new(Roster::read(&Settings::default())));

pub(super) struct Picker {
    roster: Roster,
    pub slot: Slot,
    browsing: bool,
}

impl Picker {
    pub fn start(chord: Option<&str>) -> Self {
        let roster = CURRENT.lock().unwrap().clone();
        roster.pick(chord)
    }

    // First shoulder jumps to its pin. Repeat to browse, then either shoulder
    // steps. A trigger or dictation ends browsing. Releasing never repicks.
    pub fn press(&mut self, key: &str) -> bool {
        let before = self.slot;
        let pin = self.roster.pins.iter().find(|p| p.0 == key).map(|p| p.1);
        self.browsing = matches!(key, "l1" | "r1") && (self.browsing || pin.is_none() || pin == Some(before));
        self.slot = if self.browsing {
            let list = &self.roster.active;
            let i = list.iter().position(|s| *s == before).unwrap_or(0);
            list[(i + if key == "l1" { list.len() - 1 } else { 1 }) % list.len()]
        } else if key == "say" {
            Slot::DICTATION
        } else {
            pin.unwrap_or(Slot::MAIN)
        };
        self.slot != before
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn presses_use_the_last_commit_during_a_save() {
        let mut file = Settings::default();
        file.set("conversations", "main -l2");
        let mut before = Vec::new();
        Roster::update(|| {
            for chord in [None, Some("say"), Some("l2")] {
                before.push(Picker::start(chord).slot);
            }
            Ok(file)
        }).unwrap();
        let after = Picker::start(Some("l2")).slot;
        assert!(Roster::update(|| Err(std::io::Error::other("save failed"))).is_err());
        assert_eq!(Picker::start(Some("l2")).slot, after);
        Roster::read(&Settings::default()).publish();
        assert_eq!(before, [Slot::MAIN, Slot::DICTATION, Slot::conversation("l2").unwrap()]);
        assert_eq!(after, Slot::MAIN);
    }

    #[test]
    fn favorites_then_both_directions_wrap_without_changing_the_released_clip() {
        let mut file = Settings::default();
        let original = Roster::read(&file);
        for &(key, slot) in &original.pins {
            assert_eq!(original.clone().pick(Some(key)).slot.key(), key);
            assert_eq!(slot.wire(), key);
        }
        file.set("conversations", "main l1 l2 r1 r2 quick c1 c2 c3 c4 c5 c6 c7 c8 c9 -c10");
        file.set("pin_r1", "c9");
        let roster = Roster::read(&file);
        let mut p = roster.clone().pick(None);
        assert_eq!(p.slot, Slot::MAIN);
        assert!(p.press("r1"));
        assert_eq!(p.slot.key(), "c9");
        for &slot in &roster.active {
            assert!(p.press("r1"));
            assert_eq!(p.slot, slot);
        }
        assert!(p.press("l1"));
        let released = p.slot;
        assert!(p.press("say"));
        assert_eq!(p.slot, Slot::DICTATION);
        assert!(p.press("quick"));
        assert_eq!(p.slot.key(), "quick");
        assert_eq!(released.key(), "c8");
        file.set("conversations", "main c8 -l1 -l2 -r1 -r2 -quick -c9");
        let mut two = Roster::read(&file).pick(None);
        assert!(two.press("l1"));
        assert_eq!(two.slot, released);
        assert!(two.press("r1"));
        assert_eq!(two.slot, Slot::MAIN);
    }
}
