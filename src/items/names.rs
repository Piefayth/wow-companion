//! Items' names alone, for whoever needs no more of the census: a projection of it,
//! `items/<build>.names`, that names the inputs it was made from and is made again when one changes.

use std::{collections::HashMap, fs, io};

use super::{Census, Item, file_stamp_meta, gamedata, key_digest_hex, settings};

/// Raised when what is written here changes.
const SCHEMA: u32 = 1;

pub(crate) struct Names {
    by_id: HashMap<u32, String>,
    by_name: HashMap<String, Vec<u32>>,
}

/// Each named item, a live one before others that share its name.
fn preferred<'a>(rows: impl IntoIterator<Item = (&'a u32, &'a Item)>) -> Vec<(u32, String)> {
    let mut named: Vec<_> = rows.into_iter().filter_map(|(&id, it)| Some((it.state != "live", id, it.name.as_ref()?))).collect();
    named.sort_unstable();
    named.into_iter().map(|(_, id, name)| (id, name.clone())).collect()
}

impl Names {
    pub(super) fn of<'a>(rows: impl IntoIterator<Item = (&'a u32, &'a Item)>) -> Self {
        Self::from(preferred(rows))
    }

    pub(crate) fn name(&self, id: u32) -> Option<&str> {
        self.by_id.get(&id).map(String::as_str)
    }

    pub(crate) fn named(&self, text: &str) -> Vec<u32> {
        self.by_name.get(&text.trim().to_lowercase()).cloned().unwrap_or_default()
    }

    /// The item of an ID, or the first of that name.
    pub(crate) fn id_or_named(&self, text: &str) -> Option<u32> {
        if !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit()) {
            return text.parse().ok();
        }
        self.named(text).into_iter().next()
    }

    pub(super) fn by_name(&self) -> &HashMap<String, Vec<u32>> {
        &self.by_name
    }
}

impl From<Vec<(u32, String)>> for Names {
    fn from(preferred: Vec<(u32, String)>) -> Self {
        let mut by_name: HashMap<String, Vec<u32>> = HashMap::with_capacity(preferred.len());
        for (id, name) in &preferred {
            by_name.entry(name.to_lowercase()).or_default().push(*id);
        }
        Names { by_id: preferred.into_iter().collect(), by_name }
    }
}

pub(crate) fn names() -> io::Result<Names> {
    let build = gamedata::game_build()?;
    let home = settings::resolve_dir()?;
    // Sizes and write times tell a change here. The census itself compares contents.
    let key = super::base_cache_key(&home, settings::configured_client_dir().as_deref(), &build, file_stamp_meta)?;
    kept(&home.join("items").join(format!("{build}.names")), &format!("{SCHEMA} {}", key_digest_hex(&key)?), super::load)
}

fn kept(path: &std::path::Path, key: &str, census: impl FnOnce() -> io::Result<std::sync::Arc<Census>>) -> io::Result<Names> {
    if let Ok(bytes) = fs::read(path)
        && let Ok((of, preferred)) = serde_json::from_slice::<(String, Vec<(u32, String)>)>(&bytes)
        && of == key
    {
        return Ok(preferred.into());
    }
    let preferred = preferred(&census()?.rows);
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    settings::replace_file(path, serde_json::to_vec(&(key, &preferred))?)?;
    Ok(preferred.into())
}

#[test]
fn names_are_kept_until_an_input_changes() {
    let dir = std::env::temp_dir().join(format!("wc-names-{}", std::process::id()));
    let path = dir.join("1.names");
    let census = |name: &'static str| move || Ok(std::sync::Arc::new(super::test_synthetic_census(7, name)));
    assert_eq!(kept(&path, "a", census("Copper Ore")).unwrap().id_or_named("copper ORE"), Some(7));
    let again = kept(&path, "a", || panic!("the census is not read again")).unwrap();
    assert_eq!((again.name(7), again.id_or_named("7"), again.id_or_named("Tin Ore")), (Some("Copper Ore"), Some(7), None));
    assert_eq!(kept(&path, "b", census("Tin Ore")).unwrap().name(7), Some("Tin Ore"));
    fs::remove_dir_all(dir).unwrap();
}
