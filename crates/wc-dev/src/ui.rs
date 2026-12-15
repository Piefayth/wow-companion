//! Blizzard interface names and combat restrictions for this checkout's build.
use crate::{addons::Sources, source};
use anyhow::{Context, Result};
use rayon::prelude::*;
use std::{collections::HashSet, path::Path};

pub fn interface() -> Result<std::path::PathBuf> {
    let main = source::checkout()?;
    let missing = "Blizzard's UI source is not cloned: git clone --depth 1 -b forever https://github.com/Gethe/wow-ui-source docs/wow-ui-source (in the main checkout)";
    [Path::new(""), main.as_path()]
        .map(|r| r.join("docs/wow-ui-source/Interface"))
        .into_iter()
        .find(|p| p.is_dir())
        .context(missing)
}

#[derive(Default, serde::Serialize, serde::Deserialize)]
pub struct Names {
    pub globals: HashSet<String>,
    pub ours: HashSet<String>,
    pub locked: HashSet<String>,
    pub methods: HashSet<String>,
    pub api: HashSet<String>,
}

impl Names {
    pub fn key(&self, seed: [u8; 32], control: &str) -> [u8; 32] {
        let mut hash = blake3::Hasher::new_keyed(&seed);
        for set in [&self.globals, &self.ours, &self.locked, &self.methods, &self.api] {
            let mut names: Vec<_> = set.iter().collect();
            names.sort_unstable();
            hash.update(&bincode::serialize(&names).unwrap());
        }
        *hash.update(control.as_bytes()).finalize().as_bytes()
    }

    fn collect(&mut self, src: &str, xml: bool, addon: bool) {
        if xml {
            self.globals.extend(
                re!(r#"\bname="([A-Za-z_]\w*)""#)
                    .captures_iter(src)
                    .map(|m| m[1].to_owned()),
            );
            return;
        }
        for re in [
            re!(r"(?m)^\s*function\s+([A-Za-z_]\w*)\s*[.:(]"),
            re!(r"(?m)^([A-Za-z_]\w*)\s*=[^=]"),
        ] {
            self.globals.extend(re.captures_iter(src).map(|m| m[1].to_owned()));
        }
        if !addon {
            return;
        }
        self.api.extend(
            re!(r"(?m)^function ([A-Za-z_]\w*)\(")
                .captures_iter(src)
                .map(|m| m[1].to_owned()),
        );
        self.methods.extend(
            re!(r"(?m)^\w+\.(\w+)\s*=\s*SecureHelper:WrapFunction\(")
                .captures_iter(src)
                .map(|m| m[1].to_owned()),
        );
        if src.contains("SecureHelper:SetSecureValue") || src.contains("CheckProtectedFunctionsAllowed()") {
            for m in re!(r"(?ms)^function ([A-Za-z_]\w*)\(.*?^end").captures_iter(src) {
                if m[0].contains("SecureHelper:SetSecureValue") || m[0].contains("CheckProtectedFunctionsAllowed()") {
                    self.locked.insert(m[1].into());
                }
            }
        }
    }
    pub fn load() -> Result<Self> {
        let dir = interface()?;
        let addons = dir.join("AddOns");
        let paths = source::files(&dir, "")?
            .into_iter()
            .filter(|p| matches!(p.extension().and_then(|s| s.to_str()), Some("lua" | "xml")))
            .collect();
        let mut names = crate::memo::batch("ui", paths, |files| {
            Ok(files
                .par_iter()
                .fold(Self::default, |mut n, (p, s)| {
                    n.collect(s, p.extension().unwrap() == "xml", p.starts_with(&addons));
                    n
                })
                .reduce(Self::default, |mut a, b| {
                    a.globals.extend(b.globals);
                    a.api.extend(b.api);
                    a.methods.extend(b.methods);
                    a.locked.extend(b.locked);
                    a
                }))
        })?;
        let api = source::read("docs/api-1.60.1.txt")?;
        names.api = api
            .split_whitespace()
            .filter(|s| !names.api.contains(*s))
            .map(String::from)
            .collect();
        names.globals.extend(
            api.lines()
                .map(str::trim)
                .filter(|s| !s.is_empty() && !s.starts_with("--"))
                .map(|s| s.split('.').next().unwrap().to_owned()),
        );
        for path in source::files("integrations", "md")?
            .into_iter()
            .filter(|p| p.components().count() == 2)
        {
            names.globals.extend(
                re!(r"`([A-Z][A-Za-z_]\w*)[.:(]")
                    .captures_iter(&source::read(path)?)
                    .map(|m| m[1].to_owned()),
            );
        }
        Ok(names)
    }
    pub fn saves(&mut self, tocs: &Sources) {
        for text in tocs.values() {
            for line in text.lines() {
                if let Some(m) = re!(r"^##\s*SavedVariables(?:PerCharacter)?\s*:\s*(.+)").captures(line) {
                    self.ours.extend(
                        m[1].split(',')
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(String::from),
                    );
                }
            }
        }
        self.globals.extend(self.ours.iter().cloned());
        self.ours.insert("WC".into());
    }
}

#[test]
fn combat_and_xml() {
    let mut n = Names::default();
    n.collect(
        "function Blocked()\n CheckProtectedFunctionsAllowed()\nend\nF.Open = SecureHelper:WrapFunction(x)\n",
        false,
        true,
    );
    n.collect("<Frame name=\"TestFrame\"/>", true, false);
    assert!(n.locked.contains("Blocked") && n.methods.contains("Open") && n.globals.contains("TestFrame"));
}
