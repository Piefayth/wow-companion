use crate::atomic_file::MAX_STEM_LEN;
use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};
use std::{borrow::Borrow, fmt, str::FromStr};

/// One canonical spelling per Windows path component and Git branch suffix.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(try_from = "String")]
pub struct CardId(String);

fn is_device(s: &str) -> bool {
    matches!(s, "con" | "prn" | "aux" | "nul")
        || matches!(s.as_bytes(), [b'c', b'o', b'm', b'0'..=b'9'] | [b'l', b'p', b't', b'0'..=b'9'])
}

impl TryFrom<String> for CardId {
    type Error = anyhow::Error;

    fn try_from(s: String) -> Result<Self> {
        let word = |w: &str| !w.is_empty() && w.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit());
        if is_device(&s) || s.len() > MAX_STEM_LEN || !s.split('-').all(word) {
            bail!("invalid card id {s:?}: expected a non-reserved lowercase ASCII slug of at most {MAX_STEM_LEN} characters");
        }
        Ok(Self(s))
    }
}

impl FromStr for CardId {
    type Err = anyhow::Error;

    fn from_str(s: &str) -> Result<Self> {
        Self::try_from(s.to_owned())
    }
}

impl CardId {
    pub(crate) fn allocate(title: &str, taken: impl Fn(&Self) -> Result<bool>) -> Result<Self> {
        let mut stem = title
            .split(|c: char| !c.is_ascii_alphanumeric())
            .filter(|word| !word.is_empty())
            .take(6)
            .collect::<Vec<_>>()
            .join("-")
            .to_ascii_lowercase();
        if stem.is_empty() {
            stem.push_str("card");
        }
        let mut n = if is_device(&stem) { 2usize } else { 1 };
        loop {
            let suffix = if n == 1 { String::new() } else { format!("-{n}") };
            stem.truncate(MAX_STEM_LEN - suffix.len());
            let id = Self::try_from(format!("{}{suffix}", stem.trim_end_matches('-')))?;
            if !taken(&id)? {
                return Ok(id);
            }
            n += 1;
        }
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl Borrow<str> for CardId {
    fn borrow(&self) -> &str {
        self.as_str()
    }
}

impl fmt::Display for CardId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        self.0.fmt(f)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn card_ids_leave_room_for_collision_suffixes() -> Result<()> {
        let prefix = "a".repeat(MAX_STEM_LEN - 3);
        let title = format!("{prefix} bb");
        let first = CardId::allocate(&title, |_| Ok(false))?;
        assert_eq!(first.as_str(), format!("{prefix}-bb"));
        let second = CardId::allocate(&title, |id| Ok(id == &first))?;
        assert_eq!(second.as_str(), format!("{prefix}-2"));
        Ok(())
    }

    #[test]
    fn card_ids_keep_usable_title_text() -> Result<()> {
        let prefix = "a".repeat(MAX_STEM_LEN - 1);
        let title = format!("{prefix} two three four five six");
        assert_eq!(CardId::allocate(&title, |_| Ok(false))?.as_str(), prefix);
        let long = "b".repeat(MAX_STEM_LEN + 1);
        assert!(long.parse::<CardId>().is_err());
        assert_eq!(CardId::allocate(&long, |_| Ok(false))?.as_str(), &long[..MAX_STEM_LEN]);
        assert_eq!(CardId::allocate("CON", |_| Ok(false))?.as_str(), "con-2");
        assert_eq!(CardId::allocate("修正", |_| Ok(false))?.as_str(), "card");
        Ok(())
    }
}
