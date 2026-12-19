use crate::{
    Command,
    addons::{Parsed, Sources},
    bindings, globals, rules, source,
    ui::Names,
};
use anyhow::{Context, Result};
use rayon::prelude::*;
use std::{
    collections::{BTreeMap, HashSet},
    fs,
    path::{Path, PathBuf},
};

mod inbox;

fn compile(path: &Path, bytes: &[u8]) -> Option<String> {
    thread_local! { static VM: mlua::Lua = mlua::Lua::new(); }
    let err = VM.with(|vm| {
        vm.load(bytes)
            .set_name(format!("@{}", path.display()))
            .into_function()
            .err()
    })?;
    Some(match err {
        mlua::Error::SyntaxError { message, .. } => message,
        e => e.to_string(),
    })
}

pub type Analyses<'a> = BTreeMap<&'a PathBuf, bindings::File<'a>>;

pub fn analyze<'a>(code: &Parsed<'a>) -> Result<Analyses<'a>> {
    code.par_iter()
        .map(|(&p, c)| {
            Ok((
                p,
                bindings::analyze(&c.tokens).with_context(|| p.display().to_string())?,
            ))
        })
        .collect()
}

pub struct Lua {
    modules: PathBuf,
    pub raw: Sources,
    targets: Vec<PathBuf>,
    every: HashSet<PathBuf>,
    errors: BTreeMap<PathBuf, String>,
    digest: Option<[u8; 32]>,
}

impl Lua {
    pub fn load(cmd: &Command, inventory: &crate::addons::Inventory) -> Result<Self> {
        let paths = cmd.paths();
        let data = if Path::new("player").is_dir() {
            PathBuf::from("player")
        } else {
            source::checkout()?.join("player")
        };
        let modules = data.join("modules");
        let compile_all = cmd.compile();
        let syntax = matches!(cmd, Command::Luacheck { .. });
        let explicit: Vec<_> = paths.iter().map(PathBuf::from).collect();
        let mut all = Vec::new();
        if !syntax || paths.is_empty() {
            all.extend(inventory.lua.iter().cloned());
            all.extend(source::files(&modules, "lua")?);
            if compile_all {
                all.extend(source::files(data.join("addons"), "lua")?);
            }
        }
        let every: HashSet<_> = all
            .iter()
            .filter(|p| {
                (p.starts_with("addon") || p.parent() == Some(&modules))
                    && p.as_path() != Path::new("addon/WowCompanion_Agent/Modules.lua")
            })
            .filter(|p| cmd.rules() || p.parent() != Some(Path::new("addon")))
            .cloned()
            .collect();
        if !compile_all {
            all.retain(|p| every.contains(p));
        }
        if paths.is_empty() {
            all.sort_unstable_by(|a, b| a.as_os_str().cmp(b.as_os_str()));
        } else if syntax {
            all = explicit.clone();
        }
        let targets = if paths.is_empty() {
            all.clone()
        } else if syntax {
            explicit
        } else {
            explicit.iter().map(|p| source::relative(p)).collect::<Result<_>>()?
        };
        if !compile_all {
            all.extend(targets.clone());
        }
        all.sort_unstable();
        all.dedup();
        let key = (compile_all && paths.is_empty()).then(crate::memo::binary).flatten();
        let compiled: HashSet<[u8; 32]> = key.and_then(|k| crate::memo::load("compiled", &k)).unwrap_or_default();
        let files: Vec<_> = all
            .into_par_iter()
            .map(|p| -> Result<_> {
                let bytes = fs::read(&p).with_context(|| p.display().to_string())?;
                let hash = key.map(|_| *blake3::hash(&bytes).as_bytes());
                let error = if compile_all && !hash.is_some_and(|h| compiled.contains(&h)) {
                    compile(&p, &bytes)
                } else {
                    None
                };
                let text = if syntax || compile_all && !every.contains(&p) {
                    String::new()
                } else {
                    source::normalize(
                        String::from_utf8(bytes).unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned()),
                    )
                };
                Ok((p, text, error, hash))
            })
            .collect::<Result<_>>()?;
        let mut raw = Sources::new();
        let mut errors = BTreeMap::new();
        let mut passed = HashSet::new();
        let mut digest = key.map(|k| blake3::Hasher::new_keyed(&k));
        for (path, text, error, hash) in files {
            if error.is_none() {
                passed.extend(hash);
            }
            if let Some(e) = error {
                errors.insert(path.clone(), e);
            }
            if !syntax && (!compile_all || every.contains(&path)) {
                if let (Some(hasher), Some(hash)) = (&mut digest, hash) {
                    hasher
                        .update(path.as_os_str().as_encoded_bytes())
                        .update(&[0])
                        .update(&hash);
                }
                raw.insert(path, text);
            }
        }
        if let Some(key) = key {
            if compiled != passed {
                crate::memo::save("compiled", &key, &passed);
            }
        }
        Ok(Self {
            modules,
            raw,
            targets,
            every,
            errors,
            digest: digest.map(|h| *h.finalize().as_bytes()),
        })
    }

    pub fn compiled(&self) -> bool {
        let mut n = 0;
        for p in &self.targets {
            if let Some(e) = self.errors.get(p) {
                n += 1;
                println!("{e}");
            }
        }
        if n == 0 {
            println!("{} file(s) compile under Lua 5.1", self.targets.len());
        } else {
            println!("{n} problem(s)");
        }
        n == 0
    }

    pub fn check(&self, cmd: &Command, mut names: Names, code: &Parsed, parsed: &Analyses) -> Result<bool> {
        let probe = matches!(cmd, Command::Lint { .. } | Command::Luarules { self_test: true, .. })
            .then(|| source::read("tools/luarules_control.lua"))
            .transpose()?;
        // Only lint compiles and checks the entire tree. Reuse a clean run
        // only for identical source, UI definitions, saves and control.
        let key = self.digest.map(|seed| names.key(seed, probe.as_deref().unwrap()));
        if key.is_some_and(|k| crate::memo::load::<()>("rules-globals", &k).is_some()) {
            println!("rules, control and globals passed (unchanged)");
            return Ok(true);
        }
        let notes = matches!(cmd, Command::Luaglobals { notes: true, .. });
        let control = matches!(cmd, Command::Luarules { self_test: true, .. });
        let mut targets = self.targets.clone();
        if matches!(cmd, Command::Lint { .. }) {
            targets.retain(|p| self.every.contains(p));
            inbox::check(code)?;
        }
        let globals_known = std::mem::take(&mut names.globals);

        let mut ok = true;
        if cmd.rules() {
            let ours: Vec<_> = code
                .par_iter()
                .filter(|(p, _)| self.every.contains(**p))
                .map(|(p, c)| rules::definitions(&self.raw[*p], &c.text))
                .collect();
            names.ours.extend(ours.into_iter().flatten().map(String::from));
            if !control {
                let results: Vec<_> = targets
                    .par_iter()
                    .map(|p| {
                        let rel = source::slash(p);
                        let reads = (rel.starts_with("addon/Harvest_Checklist/")
                            && rel != "addon/Harvest_Checklist/Game.lua")
                            || rel.starts_with("addon/WowCompanion_Compendium/");
                        let ds = rules::check(
                            &rel,
                            &self.raw[p],
                            &code[p],
                            p.parent() == Some(&self.modules),
                            reads,
                            &names,
                        );
                        (rel, ds)
                    })
                    .collect();
                let mut n = 0;
                for (rel, ds) in results {
                    for rules::Diagnostic(line, rule, msg) in ds {
                        println!("{rel}:{line}: error {rule}: {msg}");
                        n += 1;
                    }
                }
                if n == 0 {
                    println!("no rule broken");
                } else {
                    println!("{n} error(s), 0 warning(s)");
                    ok = false;
                }
            }
            if let Some(probe) = probe {
                ok &= rules::control(&mut names, &probe);
            }
        }
        if cmd.globals() {
            let mut known: HashSet<_> = globals_known.iter().map(String::as_str).collect();
            for name in globals::builtins() {
                known.insert(name);
            }
            known.extend(parsed.values().flat_map(|a| a.globals.assigned.iter().copied()));
            let mut n = 0;
            for (p, analysis) in targets.iter().filter_map(|p| parsed.get(p).map(|a| (p, a))) {
                n += globals::report(&p.to_string_lossy(), &analysis.globals, &known, notes);
            }
            if n == 0 {
                println!("no undefined globals");
            } else {
                println!("{n} undefined global(s)");
                ok = false;
            }
        }
        if let Some(k) = key.filter(|_| ok) {
            crate::memo::save("rules-globals", &k, &());
        }
        Ok(ok)
    }
}

#[test]
fn lua51_limits_and_syntax() {
    let check = |s: &str| compile(Path::new("probe.lua"), s.as_bytes());
    assert!(check("error('never execute')").is_none());
    assert!(check("local =").unwrap().starts_with("probe.lua:1:"));
    let vars = |n| (0..n).map(|i| format!("v{i}")).collect::<Vec<_>>().join(",");
    assert!(check(&format!("local {}", vars(201))).unwrap().contains("200"));
    let v = vars(61);
    assert!(
        check(&format!("local {v}\nreturn function() return {v} end"))
            .unwrap()
            .contains("60")
    );
}
