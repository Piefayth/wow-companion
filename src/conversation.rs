//! What one engine's thread has received, plus the static engine catalog and
//! per-conversation CLI/model/effort selection. A run holds the proposed snapshot
//! until its stream succeeds. Replaying that run publishes the same snapshot again.

use std::{fs, io, path::PathBuf, time::SystemTime};
use serde::{Deserialize, Serialize};
use wow_companion_settings::Settings;

/// A model whose selectable variants encode effort in the model ID.
#[derive(Clone, Copy)]
pub(crate) struct Variants {
    pub label: &'static str,
    pub preferred: &'static str,
    pub choices: &'static [(&'static str, &'static str, u8)],
}

/// Empty model IDs inherit the engine's default. Efforts are ordered from low to high.
#[derive(Clone, Copy)]
pub(crate) struct Catalog {
    pub cli: &'static str,
    pub label: &'static str,
    pub icon: &'static str,
    pub models: &'static [(&'static str, &'static str)],
    pub variants: &'static [Variants],
    pub efforts: &'static [&'static str],
    pub default_effort: Option<&'static str>,
}

impl Catalog {
    pub fn model(&self, id: &str) -> Option<(String, u8)> {
        if let Some((_, label)) = self.models.iter().find(|(model, _)| *model == id) {
            return Some((label.to_string(), 0));
        }
        self.variants.iter().find_map(|group| {
            let (_, label, tier) = group.choices.iter().find(|(model, ..)| *model == id)?;
            Some((format!("{} {label}", group.label), *tier))
        })
    }
}

pub(crate) const DEFAULT_CLI: &str = "claude";
pub(crate) const DEFAULT_MODEL: &str = "opus";

pub(crate) const CATALOGS: &[Catalog] = &[
    Catalog {
        cli: DEFAULT_CLI,
        label: "Claude",
        icon: "Model-Claude-1",
        models: &[("", "Default"), ("sonnet", "Sonnet"), ("opus", "Opus")],
        variants: &[],
        efforts: &["low", "medium", "high"],
        default_effort: Some("medium"),
    },
    Catalog {
        cli: "agy",
        label: "Gemini",
        icon: "Model-Gemini-1",
        models: &[("", "Default")],
        variants: &[Variants {
            label: "Neon",
            preferred: "gemini-4-neon-high",
            choices: &[("gemini-4-neon-low", "Low", 1), ("gemini-4-neon-high", "High", 3)],
        }],
        efforts: &[],
        default_effort: None,
    },
    Catalog {
        cli: "codex",
        label: "Codex",
        icon: "Model-OpenAI-1",
        models: &[("", "Default"), ("gpt-6.3-astra", "Astra 6.3"), ("gpt-6.2-astra", "Astra 6.2")],
        variants: &[],
        efforts: &["low", "medium", "high"],
        default_effort: None,
    },
];

pub(crate) fn catalogs() -> impl Iterator<Item = &'static Catalog> {
    CATALOGS.iter()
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
