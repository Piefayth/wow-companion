//! The agent CLIs (engines) and the models each offers, for the companion's conversations and the
//! orchestrator's cards alike. Every engine is configured the same way: a model and an effort.

/// Every effort any engine takes, low to high; an effort's rank is its place here (1-based).
pub const EFFORTS: &[&str] = &["low", "medium", "high"];

#[derive(Clone, Copy)]
pub struct Catalog {
    pub cli: &'static str,
    pub label: &'static str,
    pub icon: &'static str,
    /// Its models as `(id, label)`; an empty ID is the CLI's own default.
    pub models: &'static [(&'static str, &'static str)],
    /// The efforts it takes, low to high (a subset of `EFFORTS`).
    pub efforts: &'static [&'static str],
    /// The effort it runs at when none is chosen; `None` leaves it to the CLI.
    pub default_effort: Option<&'static str>,
    /// Whether the CLI takes an effort as part of the model ID (`<model>-<effort>`, for the
    /// catalog's own models) rather than as its own setting.
    pub effort_in_model: bool,
    /// Tool names this engine emits when editing or writing files.
    pub edit_tools: &'static [&'static str],
}

impl Catalog {
    /// The label of one of its models.
    pub fn model(&self, id: &str) -> Option<&'static str> {
        self.models.iter().find(|(model, _)| *model == id).map(|(_, label)| *label)
    }

    /// What the CLI is given for a chosen model and effort (unset or empty for its default): the
    /// model ID and the effort as its own setting.
    pub fn args<'a>(&self, model: Option<&'a str>, effort: Option<&'a str>) -> (Option<String>, Option<&'a str>) {
        let model = model.filter(|m| !m.is_empty());
        let effort = effort.filter(|e| !e.is_empty()).or(self.default_effort);
        if !self.effort_in_model {
            return (model.map(String::from), effort);
        }
        let id = match (model, effort) {
            (Some(m), Some(e)) if self.model(m).is_some() => format!("{m}-{e}"),
            (m, _) => return (m.map(String::from), None),
        };
        (Some(id), None)
    }
}

/// An effort's place among `EFFORTS` (1 for low); 0 for none.
pub fn rank(effort: &str) -> u8 {
    EFFORTS.iter().position(|e| *e == effort).map_or(0, |i| i as u8 + 1)
}

pub const DEFAULT_CLI: &str = "claude";
pub const DEFAULT_MODEL: &str = "opus";

pub const CATALOGS: &[Catalog] = &[
    Catalog {
        cli: DEFAULT_CLI,
        label: "Claude",
        icon: "Model-Claude-1",
        models: &[("", "Default"), ("sonnet", "Sonnet"), ("opus", "Opus")],
        efforts: &["low", "medium", "high"],
        default_effort: Some("medium"),
        effort_in_model: false,
        edit_tools: &["Edit", "Write", "MultiEdit"],
    },
    Catalog {
        cli: "agy",
        label: "Gemini",
        icon: "Model-Gemini-1",
        models: &[("gemini-4-neon", "Neon")],
        efforts: &["low", "high"],
        default_effort: Some("high"),
        effort_in_model: true,
        edit_tools: &["edit_file", "write_file"],
    },
    Catalog {
        cli: "codex",
        label: "Codex",
        icon: "Model-OpenAI-1",
        models: &[("", "Default"), ("gpt-6.3-astra", "Astra 6.3"), ("gpt-6.2-astra", "Astra 6.2")],
        efforts: &["low", "medium", "high"],
        default_effort: None,
        effort_in_model: false,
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
    fn every_engine_takes_a_model_and_an_effort() {
        for c in catalogs() {
            assert!(c.efforts.iter().all(|e| EFFORTS.contains(e)), "{}", c.cli);
            assert!(c.efforts.is_sorted_by_key(|e| rank(e)), "{}", c.cli);
            assert!(c.default_effort.is_none_or(|e| c.efforts.contains(&e)), "{}", c.cli);
        }
        let (claude, agy, codex) = (find("claude").unwrap(), find("agy").unwrap(), find("codex").unwrap());
        assert_eq!(claude.args(Some("opus"), Some("high")), (Some("opus".into()), Some("high")));
        assert_eq!(claude.args(None, None), (None, Some("medium")));
        assert_eq!(codex.args(Some(""), Some("")), (None, None));
        assert_eq!(codex.args(Some("gpt-6.3-astra"), Some("low")), (Some("gpt-6.3-astra".into()), Some("low")));
        assert_eq!(agy.args(Some("gemini-4-neon"), Some("low")), (Some("gemini-4-neon-low".into()), None));
        assert_eq!(agy.args(Some("gemini-4-neon"), None), (Some("gemini-4-neon-high".into()), None));
        assert_eq!(agy.args(Some("custom-think"), Some("low")), (Some("custom-think".into()), None));
        assert_eq!(agy.args(None, Some("low")), (None, None));
        assert_eq!((rank("low"), rank("high"), rank("")), (1, 3, 0));
        assert!(find("astra").is_none());
        assert!(is_edit_tool("agy", "edit_file") && is_edit_tool("agy", "write_file") && !is_edit_tool("agy", "run_command"));
        assert!(is_edit_tool("claude", "Edit") && is_edit_tool("claude", "MultiEdit") && !is_edit_tool("claude", "Bash"));
    }
}
