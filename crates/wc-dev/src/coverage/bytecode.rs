//! Lua 5.1 ldump.c. Give each (prototype, line) a distinct negative line event.
//! Changing only debug metadata keeps the VM's line transitions and instruction counts intact.
use crate::source;
use anyhow::{Result, ensure};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, fs, path::Path};

#[derive(Serialize, Deserialize, Debug, PartialEq)]
pub(crate) struct Function {
    #[serde(skip)]
    pub hash: [u8; 32],
    pub parent: Option<u32>,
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

    fn function(
        &mut self,
        parent: Option<u32>,
        functions: &mut Vec<Function>,
        next: &mut u32,
    ) -> Result<()> {
        self.string();
        let body = self.at;
        let index = functions.len();
        functions.push(Function {
            hash: [0; 32],
            parent,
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
        let mut hash = blake3::Hasher::new();
        hash.update(&self.data[body..self.at]);
        for _ in 0..self.int() {
            self.function(Some(index as u32), functions, next)?;
        }
        // Lua exposes each prototype's original debug data. Hash it before
        // replacing the line numbers with coverage event IDs.
        let debug = self.at;
        let count = self.int() as usize;
        let lines = self.at..self.at + count * 4;
        self.at = lines.end;
        for _ in 0..self.int() {
            self.string();
            self.at += 8;
        }
        for _ in 0..self.int() {
            self.string();
        }
        hash.update(&self.data[debug..self.at]);
        functions[index].hash = hash.finalize().into();
        for bytes in self.data[lines].chunks_exact_mut(4) {
            let line = u32::from_le_bytes(bytes[..].try_into().unwrap());
            if line > 0 {
                let id = functions[index].lines.entry(line).or_insert_with(|| {
                    *next += 1;
                    *next
                });
                bytes.copy_from_slice(&(-(*id as i32)).to_le_bytes());
            }
        }
        Ok(())
    }
}

pub(crate) fn compile(source: &[u8]) -> Result<Vec<Function>> {
    let lua = mlua::Lua::new();
    let src = source.strip_prefix(b"\xef\xbb\xbf").unwrap_or(source);
    let mut dump = lua.load(src).set_mode(mlua::ChunkMode::Text).into_function()
        .map_err(|e| anyhow::anyhow!("{e}"))?.dump(false);
    tag(&mut dump, &mut 0)
}

fn tag(bytes: &mut [u8], next: &mut u32) -> Result<Vec<Function>> {
    ensure!(
        &bytes[..12] == b"\x1bLua\x51\0\x01\x04\x08\x04\x08\0",
        "expected x64 Lua 5.1"
    );
    let mut dump = Dump {
        data: bytes,
        at: 12,
    };
    let mut functions = Vec::new();
    dump.function(None, &mut functions, next)?;
    ensure!(dump.at == dump.data.len(), "invalid prototype boundary");
    Ok(functions)
}

pub(super) type Catalog = BTreeMap<String, Vec<Function>>;

pub(super) fn prepare(root: &Path) -> Result<u32> {
    use rayon::prelude::*;
    let dir = Path::new("addon");
    let mut paths = source::files(dir, "lua")?;
    paths.sort();
    // Compile all repo addon Lua files in parallel, then assign deterministic line IDs in path order.
    let compiled: Vec<(String, Vec<u8>)> = paths
        .par_iter()
        .map(|path| -> Result<(String, Vec<u8>)> {
            let rel = source::slash(path.strip_prefix(dir)?);
            let code = source::read(path)?;
            let code = code.trim_start_matches('\u{feff}');
            let instrumented = super::probes::instrument(&rel, code)?;
            let lua = mlua::Lua::new();
            let bytes = lua
                .load(&instrumented)
                .set_name(format!("@{rel}"))
                .into_function()
                .map_err(|e| anyhow::anyhow!("{rel}: {e}"))?
                .dump(false);
            if instrumented != code {
                let mut probe_check = bytes.clone();
                let functions = tag(&mut probe_check, &mut 0)?;
                let mut original = lua.load(code).into_function().unwrap().dump(false);
                let unmodified = tag(&mut original, &mut 0)?;
                ensure!(
                    functions.len() == unmodified.len()
                        && functions
                            .iter()
                            .zip(&unmodified)
                            .all(|(a, b)| (a.start, a.end) == (b.start, b.end)
                                && a.lines.keys().eq(b.lines.keys())),
                    "probe changed line table in {rel}"
                );
            }
            Ok((rel, bytes))
        })
        .collect::<Result<_>>()?;
    let mut catalog = Catalog::new();
    let mut next = 0;
    for (rel, mut bytes) in compiled {
        let functions = tag(&mut bytes, &mut next)?;
        ensure!(
            catalog.insert(rel.clone(), functions).is_none(),
            "duplicate addon path {rel}"
        );
        let file = root.join("chunks").join(&rel);
        if fs::read(&file).ok().as_deref() != Some(bytes.as_slice()) {
            fs::create_dir_all(file.parent().unwrap())?;
            fs::write(file, bytes)?;
        }
    }
    fs::write(root.join("lines.json"), serde_json::to_vec(&catalog)?)?;
    println!("{} files, {next} function lines", catalog.len());
    Ok(next)
}

#[test]
fn debug_tables_belong_to_their_own_prototype() -> Result<()> {
    let original = compile(b"local x=1\nreturn function()\nreturn x\n\nend")?;
    let moved = compile(b"local x=1\nreturn function()\n\nreturn x\nend")?;
    let renamed = compile(b"local y=1\nreturn function()\nreturn y\n\nend")?;
    assert_eq!(original[0].hash, moved[0].hash);
    assert_ne!(original[1].hash, moved[1].hash);
    assert_ne!(original[0].hash, renamed[0].hash);
    assert_ne!(original[1].hash, renamed[1].hash);
    Ok(())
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
