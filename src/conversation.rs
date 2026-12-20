//! What one engine's thread has received, and per-conversation CLI/model/effort selection over
//! the engine catalog (`agent-catalog`). A run holds the proposed snapshot
//! until its stream succeeds. Replaying that run publishes the same snapshot again.

use std::{fs, io, path::PathBuf, time::SystemTime};
use serde::{Deserialize, Serialize};
use wow_companion_settings::Settings;
use wow_companion_voice::{Roster, Slot};

pub(crate) use agent_catalog::{CATALOGS, Catalog, DEFAULT_CLI, DEFAULT_MODEL, catalogs};

/// The same ordered setting controls prompt contents, tool discovery and execution.
#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub(crate) enum Mode { Player, Dev, Live }

impl Mode {
    pub fn name(self) -> &'static str {
        match self { Self::Player => "player", Self::Dev => "dev", Self::Live => "live" }
    }

    pub fn parse(value: &str) -> Option<Self> {
        [Self::Player, Self::Dev, Self::Live].into_iter().find(|mode| mode.name() == value)
    }

    pub fn saved(file: &Settings, slot: Slot) -> Self {
        file.get(&format!("mode_{}", slot.wire())).and_then(Self::parse).unwrap_or(Self::Player)
    }

    pub fn for_slot(file: &Settings, key: &str) -> Self {
        Roster::read(file).active.into_iter().find(|s| s.key() == key)
            .map_or(Self::Player, |slot| Self::saved(file, slot))
    }

    /// An external developer has no slot marker. An empty marker means Main.
    pub fn caller(file: &Settings) -> Self {
        std::env::var_os(wow_companion_settings::AGENT_SLOT)
            .map_or(Self::Live, |key| Self::for_slot(file, &key.to_string_lossy()))
    }

    pub fn require(self, file: &Settings) -> io::Result<()> {
        if Self::caller(file) >= self { return Ok(()) }
        let key = std::env::var(wow_companion_settings::AGENT_SLOT).unwrap_or_default();
        let name = crate::typed::named(file, &key);
        let access = if self == Self::Live { "Live addon edits" } else { "Developer tools" };
        Err(io::Error::new(io::ErrorKind::PermissionDenied, format!("{access} are off for the {name} conversation.")))
    }
}

/// Raw per-conversation overrides, including custom model IDs from the file.
pub(crate) struct Selection<'a> {
    pub cli: &'a str,
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
}

pub(crate) fn selection<'a>(file: &'a Settings, wire: &str) -> Selection<'a> {
    Selection {
        cli: file.get(&format!("agent_cli_{wire}")).unwrap_or(DEFAULT_CLI),
        model: file.get(&format!("agent_model_{wire}")),
        effort: file.get(&format!("agent_effort_{wire}")),
    }
}

impl<'a> Selection<'a> {
    pub fn model_or(&self, fallback: &'a str) -> Option<&'a str> {
        let default = if fallback.is_empty() { DEFAULT_MODEL } else { fallback };
        self.model.or((self.cli == DEFAULT_CLI).then_some(default))
    }
}

#[derive(Clone, Default, Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct Conversation {
    pub thread: Option<String>,
    pub rules_seen: Option<SystemTime>,
    pub notes: Option<Notes>,
    pub agy_prompt: Option<(Mode, String, String)>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct Notes {
    pub written: SystemTime,
    pub requests: u64,
}

impl Conversation {
    /// Both the companion and reflect must own this slot while using its saved thread.
    pub fn lock_file(slot: &str) -> io::Result<fs::File> {
        let key = wow_companion_voice::Slot::named(slot);
        fs::File::options().read(true).write(true).create(true).truncate(false)
            .open(wow_companion_settings::made_dir()?.join(format!("conversation-{key}.lock")))
    }

    pub fn path(engine: &str, slot: &str) -> io::Result<PathBuf> {
        let key = wow_companion_voice::Slot::named(slot);
        Ok(wow_companion_settings::made_dir()?.join(format!("conversation-{engine}-{key}.json")))
    }

    pub fn load(engine: &str, slot: &str) -> io::Result<Self> {
        match fs::read(Self::path(engine, slot)?) {
            Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(Self::default()),
            Err(err) => Err(err),
        }
    }

    pub fn save(&self, engine: &str, slot: &str) -> io::Result<()> {
        wow_companion_settings::replace_file(&Self::path(engine, slot)?, &serde_json::to_vec(self)?)
    }
}
