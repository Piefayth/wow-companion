//! The agent CLIs (engines) and the models each offers, for the companion's conversations and the
//! orchestrator's cards alike. Every engine is configured the same way: a model and an effort.

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

/// Every effort any engine takes, low to high; an effort's rank is its place here (1-based).
pub const EFFORTS: &[&str] = &["low", "medium", "high"];

#[derive(Clone, Copy)]
pub struct Catalog {
    pub cli: &'static str,
    pub label: &'static str,
    pub icon: &'static str,
    /// Its models as `(id, label)`.
    pub models: &'static [(&'static str, &'static str)],
    /// The model an unset choice runs; `""` is the CLI's own default.
    pub default_model: &'static str,
    /// The efforts it takes, low to high (a subset of `EFFORTS`).
    pub efforts: &'static [&'static str],
    /// The effort a model that takes efforts runs at when none is chosen; `None` leaves it to the CLI.
    pub default_effort: Option<&'static str>,
    /// Whether the CLI takes an effort as part of the model ID (`<model>-<effort>`), so only the
    /// catalog's own models take one, rather than as its own setting for any model.
    pub effort_in_model: bool,
    /// Tool names this engine emits when editing or writing files.
    pub edit_tools: &'static [&'static str],
}

impl Catalog {
    /// The label of one of its models.
    pub fn model(&self, id: &str) -> Option<&'static str> {
        self.models.iter().find(|(model, _)| *model == id).map(|(_, label)| *label)
    }

    /// The model a choice runs (unset or empty for the default).
    pub fn resolve<'a>(&self, model: Option<&'a str>) -> &'a str {
        model.filter(|m| !m.is_empty()).unwrap_or(self.default_model)
    }

    /// The efforts a chosen model takes.
    pub fn efforts(&self, model: Option<&str>) -> &'static [&'static str] {
        if self.model(self.resolve(model)).is_some() { self.efforts } else { self.custom_efforts() }
    }

    /// The efforts a model outside the catalog takes: none when the effort is part of the model ID.
    pub fn custom_efforts(&self) -> &'static [&'static str] {
        if self.effort_in_model { &[] } else { self.efforts }
    }

    /// The effort a chosen model runs at (unset or empty for the default), if it takes one.
    pub fn effort<'a>(&self, model: Option<&str>, effort: Option<&'a str>) -> Option<&'a str> {
        let takes = self.efforts(model);
        if takes.is_empty() { None } else { effort.filter(|e| !e.is_empty()).or(self.default_effort) }
    }

    /// Whether a chosen model takes a chosen effort (unset or empty always).
    pub fn check(&self, model: Option<&str>, effort: Option<&str>) -> Result<(), String> {
        match effort.filter(|e| !e.is_empty()) {
            Some(e) if !self.efforts(model).contains(&e) => Err(format!(
                "{} {:?} takes no effort {e:?}; it takes {:?}", self.cli, self.resolve(model), self.efforts(model))),
            _ => Ok(()),
        }
    }

    /// What the CLI is given for a chosen model and effort: the model ID (none for the CLI's
    /// default) and the effort as its own setting.
    pub fn args(&self, model: Option<&str>, effort: Option<&str>) -> (Option<String>, Option<String>) {
        let id = Some(self.resolve(model)).filter(|m| !m.is_empty());
        match self.effort(model, effort) {
            Some(e) if self.effort_in_model => (id.map(|m| format!("{m}-{e}")), None),
            e => (id.map(String::from), e.map(String::from)),
        }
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
        default_model: "",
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
        default_model: "gemini-4-neon",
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
        default_model: "",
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
            assert!(c.default_model.is_empty() || c.model(c.default_model).is_some(), "{}", c.cli);
        }
        let (claude, agy, codex) = (find("claude").unwrap(), find("agy").unwrap(), find("codex").unwrap());
        let some = |m: &str, e: Option<&str>| (Some(m.to_string()), e.map(String::from));
        assert_eq!(claude.args(Some("opus"), Some("high")), some("opus", Some("high")));
        assert_eq!(claude.args(None, None), (None, Some("medium".into())));
        assert_eq!(claude.args(Some("custom"), Some("low")), some("custom", Some("low")));
        assert_eq!(codex.args(Some(""), Some("")), (None, None));
        assert_eq!(codex.args(Some("gpt-6.3-astra"), Some("low")), some("gpt-6.3-astra", Some("low")));
        assert_eq!(agy.args(Some("gemini-4-neon"), Some("low")), some("gemini-4-neon-low", None));
        assert_eq!(agy.args(None, Some("low")), some("gemini-4-neon-low", None));
        assert_eq!(agy.args(None, None), some("gemini-4-neon-high", None));
        // A model outside the catalog takes no effort on agy, so none is offered, accepted or shown.
        assert_eq!(agy.args(Some("custom-think"), None), some("custom-think", None));
        assert!(agy.efforts(Some("custom-think")).is_empty() && agy.effort(Some("custom-think"), Some("low")).is_none());
        assert!(agy.check(Some("custom-think"), Some("low")).is_err() && agy.check(Some("custom-think"), Some("")).is_ok());
        assert!(agy.check(None, Some("medium")).is_err() && agy.check(None, Some("low")).is_ok());
        assert_eq!(claude.efforts(Some("custom")), claude.efforts);
        assert_eq!((rank("low"), rank("high"), rank("")), (1, 3, 0));
        assert!(find("astra").is_none());
        assert!(is_edit_tool("agy", "edit_file") && is_edit_tool("agy", "write_file") && !is_edit_tool("agy", "run_command"));
        assert!(is_edit_tool("claude", "Edit") && is_edit_tool("claude", "MultiEdit") && !is_edit_tool("claude", "Bash"));
    }
}
