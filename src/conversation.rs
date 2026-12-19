//! What one engine's thread has received, and per-conversation CLI/model/effort selection over
//! the engine catalog (`agent-catalog`). A run holds the proposed snapshot
//! until its stream succeeds. Replaying that run publishes the same snapshot again.

use std::{fs, io, path::PathBuf, time::SystemTime};
use serde::{Deserialize, Serialize};
use wow_companion_settings::Settings;

pub(crate) use agent_catalog::{CATALOGS, Catalog, DEFAULT_CLI, DEFAULT_MODEL, catalogs};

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
    pub prompt_hashes: Option<[String; 2]>,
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
