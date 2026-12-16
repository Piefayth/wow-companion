//! Lua 5.1 ldump.c. Give each (prototype, line) a distinct negative line event.
//! Changing only debug metadata keeps the VM's line transitions and instruction counts intact.
use crate::source;
use anyhow::{Result, ensure};
use serde::{Deserialize, Serialize};
use sha1::{Digest, Sha1};
use std::{collections::BTreeMap, fs, path::Path};

#[derive(Serialize, Deserialize, Debug, PartialEq)]
pub(super) struct Function {
    pub start: u32,
    pub end: u32,
    pub lines: BTreeMap<u32, u32>,
}

struct Dump<'a> {
    data: &'a mut [u8],
    at: usize,
}

impl Dump<'_> {
    fn int(&mut self) -> u32 {
        self.at += 4;
        u32::from_le_bytes(self.data[self.at - 4..self.at].try_into().unwrap())
    }

    fn string(&mut self) {
        let len = u64::from_le_bytes(self.data[self.at..self.at + 8].try_into().unwrap());
        self.at += 8 + len as usize;
    }

    fn function(&mut self, functions: &mut Vec<Function>, next: &mut u32) -> Result<()> {
        self.string();
        let index = functions.len();
        functions.push(Function {
            start: self.int(),
            end: self.int(),
            lines: BTreeMap::new(),
        });
        self.at += 4;
        self.at += self.int() as usize * 4;
        for _ in 0..self.int() {
            self.at += 1;
            match self.data[self.at - 1] {
                0 => (),
                1 => self.at += 1,
                3 => self.at += 8,
                4 => self.string(),
                tag => anyhow::bail!("unknown Lua constant {tag}"),
            }
        }
        for _ in 0..self.int() {
            self.function(functions, next)?;
        }
        for _ in 0..self.int() {
            let line = self.int();
            if line > 0 {
                let id = functions[index].lines.entry(line).or_insert_with(|| {
                    *next += 1;
                    *next
                });
                self.data[self.at - 4..self.at].copy_from_slice(&(-(*id as i32)).to_le_bytes());
            }
        }
        for _ in 0..self.int() {
            self.string();
            self.at += 8;
        }
        for _ in 0..self.int() {
            self.string();
        }
        Ok(())
    }
}

fn tag(bytes: &mut [u8], next: &mut u32) -> Result<Vec<Function>> {
    ensure!(
        &bytes[..12] == b"\x1bLua\x51\0\x01\x04\x08\x04\x08\0",
        "expected x64 Lua 5.1"
    );
    let mut dump = Dump { data: bytes, at: 12 };
    let mut functions = Vec::new();
    dump.function(&mut functions, next)?;
    ensure!(dump.at == dump.data.len(), "invalid prototype boundary");
    Ok(functions)
}

pub(super) type Catalog = BTreeMap<String, Vec<Function>>;

fn digest(code: &str) -> String {
    Sha1::digest(code.as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

pub(super) fn prepare(root: &Path, player: &Path) -> Result<u32> {
    let lua = mlua::Lua::new();
    let mut catalog = Catalog::new();
    let mut next = 0;
    let mut forced: BTreeMap<String, String> = serde_json::from_slice(&fs::read(root.join("forced.json"))?)?;
    let mut sources = BTreeMap::<String, Vec<String>>::new();
    for dir in [Path::new("addon"), player] {
        for path in source::files(dir, "lua")? {
            let rel = source::slash(path.strip_prefix(dir)?);
            let code = source::read(&path)?;
            let code = code.trim_start_matches('\u{feff}');
            sources.entry(digest(code)).or_default().push(rel.clone());
            let mut first = next;
            let instrumented = super::probes::instrument(&rel, code)?;
            let mut bytes = lua
                .load(&instrumented)
                .set_name(format!("@{rel}"))
                .into_function()
                .map_err(|e| anyhow::anyhow!("{rel}: {e}"))?
                .dump(false);
            let functions = tag(&mut bytes, &mut next)?;
            if let Some(variant) = forced.remove(&rel) {
                let name = format!("forced/{rel}");
                let mut forced_bytes = lua
                    .load(&variant)
                    .set_name(format!("@{rel}"))
                    .into_function()
                    .map_err(|e| anyhow::anyhow!("{rel}: {e}"))?
                    .dump(false);
                ensure!(
                    tag(&mut forced_bytes, &mut first)? == functions,
                    "forced yields changed line IDs in {rel}"
                );
                let file = root.join("chunks").join(&name);
                fs::create_dir_all(file.parent().unwrap())?;
                fs::write(file, forced_bytes)?;
                sources.entry(digest(&variant)).or_default().push(name);
            }
            if instrumented != code {
                let mut original = lua.load(code).into_function().unwrap().dump(false);
                let unmodified = tag(&mut original, &mut 0)?;
                ensure!(
                    functions.len() == unmodified.len()
                        && functions
                            .iter()
                            .zip(&unmodified)
                            .all(|(a, b)| (a.start, a.end) == (b.start, b.end) && a.lines.keys().eq(b.lines.keys())),
                    "probe changed line table in {rel}"
                );
            }
            ensure!(
                catalog.insert(rel.clone(), functions).is_none(),
                "duplicate addon path {rel}"
            );
            let file = root.join("chunks").join(rel);
            fs::create_dir_all(file.parent().unwrap())?;
            fs::write(file, bytes)?;
        }
    }
    ensure!(forced.is_empty(), "unmatched forced yield files");
    fs::write(root.join("sources.json"), serde_json::to_vec(&sources)?)?;
    fs::write(root.join("lines.json"), serde_json::to_vec(&catalog)?)?;
    println!("{} files, {next} function lines", catalog.len());
    Ok(next)
}

#[test]
fn nested_functions_and_same_line_closures_are_distinct() -> Result<()> {
    let lua = mlua::Lua::new();
    let mut bytes = lua
        .load("-- comment\nlocal a,b=function() return 1 end,function() return 2 end\nreturn b()")
        .into_function()
        .unwrap()
        .dump(false);
    let funcs = tag(&mut bytes, &mut 0)?;
    assert_eq!(funcs.len(), 3);
    assert!(!funcs[0].lines.contains_key(&1));
    assert_ne!(funcs[1].lines[&2], funcs[2].lines[&2]);
    assert_eq!(lua.load(bytes).call::<i32>(()).unwrap(), 2);
    Ok(())
}
