//! What one engine's thread has received. A run holds the proposed snapshot until
//! its stream succeeds. Replaying that run publishes the same snapshot again.

use std::{fs, io, path::PathBuf, time::SystemTime};
use serde::{Deserialize, Serialize};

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
