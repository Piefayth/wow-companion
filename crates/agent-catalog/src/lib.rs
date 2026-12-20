//! The agent CLIs (engines) and the models each offers, for the companion's conversations and the
//! orchestrator's cards alike.

/// A model whose selectable variants encode effort in the model ID.

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

#[derive(Clone, Copy)]
pub struct Variants {
    pub label: &'static str,
    pub preferred: &'static str,
    pub choices: &'static [(&'static str, &'static str, u8)],
}

/// Empty model IDs inherit the engine's default. Efforts are ordered from low to high.
#[derive(Clone, Copy)]
pub struct Catalog {
    pub cli: &'static str,
    pub label: &'static str,
    pub icon: &'static str,
    pub models: &'static [(&'static str, &'static str)],
    pub variants: &'static [Variants],
    pub efforts: &'static [&'static str],
    pub default_effort: Option<&'static str>,
    /// Tool names this engine emits when editing or writing files.
    pub edit_tools: &'static [&'static str],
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

    /// Every model it offers, `("", "Default")` first, as `(id, label)`.
    pub fn choices(&self) -> impl Iterator<Item = (&'static str, String)> {
        let models = self.models.iter().map(|&(id, label)| (id, label.to_string()));
        let variants = self.variants.iter().flat_map(|g| g.choices.iter().map(move |&(id, label, _)| (id, format!("{} {label}", g.label))));
        models.chain(variants)
    }
}

pub const DEFAULT_CLI: &str = "claude";
pub const DEFAULT_MODEL: &str = "opus";

pub const CATALOGS: &[Catalog] = &[
    Catalog {
        cli: DEFAULT_CLI,
        label: "Claude",
        icon: "Model-Claude-1",
        models: &[("", "Default"), ("sonnet", "Sonnet"), ("opus", "Opus")],
        variants: &[],
        efforts: &["low", "medium", "high"],
        default_effort: Some("medium"),
        edit_tools: &["Edit", "Write", "MultiEdit"],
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
        edit_tools: &["edit_file", "write_file"],
    },
    Catalog {
        cli: "codex",
        label: "Codex",
        icon: "Model-OpenAI-1",
        models: &[("", "Default"), ("gpt-6.3-astra", "Astra 6.3"), ("gpt-6.2-astra", "Astra 6.2")],
        variants: &[],
        efforts: &["low", "medium", "high"],
        default_effort: None,
        edit_tools: &[],
    },
];

pub fn catalogs() -> impl Iterator<Item = &'static Catalog> {
    CATALOGS.iter()
}

/// The engine running `cli`, if it is one.
pub fn find(cli: &str) -> Option<&'static Catalog> {
    CATALOGS.iter().find(|c| c.cli == cli)
}

/// Whether `name` is one of `cli`'s file-editing tools.
pub fn is_edit_tool(cli: &str, name: &str) -> bool {
    find(cli).is_some_and(|c| c.edit_tools.contains(&name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn choices_list_models_then_each_variant() {
        let agy: Vec<_> = find("agy").unwrap().choices().collect();
        assert_eq!(agy, [("", "Default".into()), ("gemini-4-neon-low", "Neon Low".into()), ("gemini-4-neon-high", "Neon High".into())]);
        assert!(find("astra").is_none());
        assert!(is_edit_tool("agy", "edit_file") && is_edit_tool("agy", "write_file") && !is_edit_tool("agy", "run_command"));
        assert!(is_edit_tool("claude", "Edit") && is_edit_tool("claude", "MultiEdit") && !is_edit_tool("claude", "Bash"));
    }
}
