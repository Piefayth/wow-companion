use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};
use std::{borrow::Borrow, fmt, str::FromStr};

/// One canonical spelling per Windows path component and Git branch suffix.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(try_from = "String")]
pub struct CardId(String);

// Leave room for the longest extension, used by atomic spec writes.
const MAX_LEN: usize = 255 - ".tmp4294967295".len();

impl TryFrom<String> for CardId {
    type Error = anyhow::Error;

    fn try_from(s: String) -> Result<Self> {
        let device = matches!(s.as_str(), "con" | "prn" | "aux" | "nul")
            || matches!(s.as_bytes(), [b'c', b'o', b'm', b'0'..=b'9'] | [b'l', b'p', b't', b'0'..=b'9']);
        let word = |w: &str| !w.is_empty() && w.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit());
        if device || s.len() > MAX_LEN || !s.split('-').all(word) {
            bail!("invalid card id {s:?}: expected a non-reserved lowercase ASCII slug of at most {MAX_LEN} characters");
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
    pub(crate) fn allocate(title: &str, taken: impl Fn(&Self) -> bool) -> Result<Self> {
        let slug = title
            .split(|c: char| !c.is_ascii_alphanumeric())
            .filter(|word| !word.is_empty())
            .take(6)
            .collect::<Vec<_>>()
            .join("-")
            .to_ascii_lowercase();
        let stem = Self::try_from(slug).or_else(|_| "card".parse())?;
        let mut id = stem.clone();
        let mut n = 1usize;
        while taken(&id) {
            n += 1;
            let suffix = format!("-{n}");
            let prefix = &stem.0[..stem.0.len().min(MAX_LEN - suffix.len())];
            id = Self::try_from(format!("{}{suffix}", prefix.trim_end_matches('-')))?;
        }
        Ok(id)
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
        let prefix = "a".repeat(MAX_LEN - 3);
        let title = format!("{prefix} bb");
        let first = CardId::allocate(&title, |_| false)?;
        assert_eq!(first.as_str(), format!("{prefix}-bb"));
        let second = CardId::allocate(&title, |id| id == &first)?;
        assert_eq!(second.as_str(), format!("{prefix}-2"));
        Ok(())
    }
}
