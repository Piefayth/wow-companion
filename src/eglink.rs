//! The raw observations behind the installed Compendium's EG Link generation.
use crate::items::gamedata;
use std::{fs, io, path::Path};

pub(crate) struct Generation {
    files: Vec<(String, std::path::PathBuf)>,
    revision: String,
    builds: Vec<String>,
}

impl Generation {
    pub(crate) fn load() -> io::Result<Self> {
        let root = wow_companion_settings::home().join("addon/Compendium_EGLink");
        let toc = fs::read_to_string(root.join("Compendium_EGLink.toc"))?;
        let files: Vec<_> = toc
            .lines()
            .map(str::trim)
            .filter_map(|file| {
                let (key, _) = file.strip_suffix(".lua")?.strip_prefix("Data_")?.split_once('_')?;
                Some((key.to_owned(), root.join(file)))
            })
            .collect();
        let invalid = || io::Error::other("invalid EG Link generation");
        let (_, init) = files.iter().find(|(k, _)| k == "Init").ok_or_else(invalid)?;
        let data = fs::read_to_string(init)?;
        let revision = data
            .split_once("commit=\"")
            .and_then(|(_, s)| s.split_once('"'))
            .map(|(s, _)| s)
            .filter(|s| s.len() == 40 && s.bytes().all(|b| b.is_ascii_hexdigit()))
            .ok_or_else(invalid)?;
        let (list, _) = data
            .split_once("builds={")
            .and_then(|(_, s)| s.split_once('}'))
            .ok_or_else(invalid)?;
        let builds: Vec<String> = serde_json::from_str(&format!("[{list}]"))?;
        for build in &builds {
            gamedata::validate_build(build)?;
        }
        Ok(Self {
            files,
            revision: revision.into(),
            builds,
        })
    }

    pub(crate) fn build(&self, index: &str) -> io::Result<&str> {
        index
            .parse::<usize>()
            .ok()
            .and_then(|n| n.checked_sub(1))
            .and_then(|i| self.builds.get(i))
            .map(String::as_str)
            .ok_or_else(|| io::Error::other("invalid EG Link build index"))
    }

    pub(crate) fn tables(&self, tables: &[&str], mut row: impl FnMut(&str, &str, &str) -> io::Result<()>) -> io::Result<()> {
        for &key in tables {
            let mut found = false;
            for (_, file) in self.files.iter().filter(|(k, _)| k == key) {
                found = true;
                for line in fs::read_to_string(file)?.lines().filter_map(|s| s.strip_prefix("d[")) {
                    let (index, value) = crate::compendium::pack_row(line)?;
                    row(key, index.trim_matches('"'), &value)?;
                }
            }
            if !found {
                return Err(io::Error::other(format!("missing EG Link table {key}")));
            }
        }
        Ok(())
    }

    pub(crate) fn quest_ids(&self, title: &str) -> io::Result<Vec<u32>> {
        let title = title.to_lowercase();
        let mut ids = Vec::new();
        self.tables(&["quest"], |_, id, row| {
            if row.split('\t').next().unwrap().to_lowercase().contains(&title) {
                ids.push(id.parse().map_err(io::Error::other)?);
            }
            Ok(())
        })?;
        ids.sort_unstable();
        Ok(ids)
    }

    pub(crate) fn datasets(
        &self,
        base: &Path,
        names: &[&str],
        mut visit: impl FnMut(&str, &str, &[u8]) -> io::Result<()>,
    ) -> io::Result<()> {
        let revision = &self.revision;
        let read = |path: &str| {
            let file = base.join("data/eglink").join(revision).join(path);
            gamedata::produce_file(&file, || {
                gamedata::fetch_url(&format!(
                    "https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/{revision}/{path}"
                ))
            })?;
            fs::read(file)
        };
        let index: serde_json::Value = serde_json::from_slice(&read("data/index.json")?)?;
        let builds = index["products"]["wowf"]
            .as_object()
            .filter(|m| !m.is_empty())
            .ok_or_else(|| io::Error::other("missing Forever index"))?;
        for (build, sets) in builds {
            gamedata::validate_build(build)?;
            for &name in names {
                if sets.get(name).is_some() {
                    visit(build, name, &read(&format!("data/wowf/{build}/{name}.json"))?)?;
                }
            }
        }
        Ok(())
    }
}
