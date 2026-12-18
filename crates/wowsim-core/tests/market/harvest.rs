use super::{
    game::{Game, ROOT, function, read},
    random::Random,
    tools::{Temp, constant, patch, with_tools},
};
use pyo3::{
    exceptions::PyValueError,
    prelude::*,
    types::{PyBytes, PyDict, PyList},
};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
    process::Command,
};

fn model() -> Game {
    let mut g = Game::new();
    g.run("Harvest={}");
    g.run(&read("addon/Harvest/Model.lua"));
    g.run("M=Harvest.Model");
    g
}
fn value(obj: &Bound<'_, PyAny>) -> PyResult<Value> {
    let text = obj
        .py()
        .import("json")?
        .call_method1("dumps", (obj,))?
        .extract::<String>()?;
    Ok(serde_json::from_str(&text).unwrap())
}
fn records<'py>(h: &Bound<'py, PyModule>, chunks: &[&str]) -> PyResult<Bound<'py, PyAny>> {
    h.call_method1("records", (chunks.to_vec(),))
}
fn parse(h: &Bound<'_, PyModule>, line: &str) -> PyResult<Value> {
    value(&h.call_method1("parse_line", (line,))?)
}
fn manifest(g: &mut Game, chunks: &[String]) -> Value {
    g.call("local m={install='A',generation='g1',cut=0,bytes=0,roots={}} for i,text in ipairs(...) do M.Commit(m,i,#text,M.Digest(text)) end return m",&json!(chunks))
}

#[test]
fn archive() {
    with_tools(|py| {
        let c = py.import("wowsim.compendium")?;
        let h = py.import("harvest")?;
        let seed = 20261214;
        let planted = c
            .call_method1("inputs", (seed, true))?
            .extract::<[String; 1]>()?;
        let planted = &planted[0];
        let mut g = model();
        let extra = g.call(
            include_str!("archive.lua"),
            &json!(planted.lines().next().unwrap()),
        );
        let dt = planted
            .split('\n')
            .next_back()
            .unwrap()
            .split(' ')
            .next()
            .unwrap();
        let chunks = [
            format!("{planted}\n{dt} count"),
            extra[0].as_str().unwrap().to_owned(),
            extra[1].as_str().unwrap().to_owned(),
        ];
        let m = manifest(&mut g, &chunks);
        fn plain<'py>(x: &Bound<'py, PyAny>) -> PyResult<Bound<'py, PyAny>> {
            x.py()
                .import("wowsim.compendium")?
                .call_method1("snapshot", (x,))
        }
        let lua = c.call_method1(
            "world",
            (seed, Vec::<String>::new(), py.None(), py.None(), false),
        )?;
        let manifest = PyDict::new(py);
        for key in ["install", "generation", "cut", "bytes", "root"] {
            manifest.set_item(
                key,
                py.import("json")?
                    .call_method1("loads", (m[key].to_string(),))?,
            )?;
        }
        let roots = m["roots"]
            .as_array()
            .unwrap()
            .iter()
            .enumerate()
            .map(|(i, v)| (i + 1, v.as_u64().unwrap()))
            .collect::<BTreeMap<_, _>>();
        manifest.set_item("roots", roots)?;
        let world = |chunks: &[String], start: bool| {
            c.call_method1(
                "world",
                (seed, chunks.to_vec(), py.None(), &manifest, start),
            )
        };
        fn checkpoint<'py>(w: &Bound<'py, PyAny>) -> PyResult<Bound<'py, PyAny>> {
            plain(&w.call_method1("eval", ("HarvestChecklistDB.checkpoint",))?)
        }
        let full = world(&chunks, true)?;
        let expected = checkpoint(&full)?;
        full.call_method1(
            "execute",
            (
                r#"local items = unpackFold(HarvestChecklistDB.checkpoint).book.items
for id=5001,5008 do assert(items[id],id) end
assert(items[5003].opened and items[5004].loot and items[5005].vendors)
local n = 0
for _ in pairs(items[5001].loot) do n = n+1 end
assert(n == 3)"#,
            ),
        )?;
        let tmp = Temp::new("archive");
        let root = &tmp.0;
        let sv = tmp.saves("First").join("Harvest.lua");
        let link = sv.with_file_name("WowCompanion_Link.lua");
        fs::write(&link, "")?;
        fs::hard_link(&link, tmp.saves("Second").join(link.file_name().unwrap()))?;
        let _client = patch(py.import("game")?.as_any(), "client", &constant(py, root)?)?;
        let error = py
            .import("saves")?
            .call_method1("newest", ("WowCompanion_Link",))
            .unwrap_err();
        assert!(
            error.is_instance_of::<PyValueError>(py)
                && error.to_string().contains("ambiguous account")
        );
        let archive = root.join("harvest/A");
        let addons = root.join("AddOns");
        let target = addons.join("Harvest_Archive");
        fs::create_dir_all(&target)?;
        let old = target.join("Init.lua");
        fs::write(&old, "HarvestArchiveDB = {format=18}")?;
        let save = PyDict::new(py);
        save.set_item("install", "A")?;
        save.set_item("seq", 3)?;
        save.set_item("on", true)?;
        save.set_item("chunks", BTreeMap::from([(3, &chunks[2])]))?;
        save.set_item("manifest", &manifest)?;
        let save = format!("HarvestDB = {}", c.call_method1("literal", (save,))?);
        fs::write(&sv, &save)?;
        fs::create_dir_all(&archive)?;
        for (i, chunk) in chunks[..2].iter().enumerate() {
            fs::write(archive.join(format!("{}.txt", i + 1)), chunk)?;
        }
        let info = full.call_method1("eval", ("GetBuildInfo()",))?;
        let build = format!("{}.{}", info.get_item(0)?, info.get_item(1)?);
        let gd = root.join("gamedata").join(&build);
        fs::create_dir_all(&gd)?;
        fs::write(
            gd.join("UiMap.csv"),
            "Name_lang,ID,ParentUiMapID,Type\nTest Zone,7,1,3\n",
        )?;
        fs::write(
            gd.join("UiMapAssignment.csv"),
            "UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_3,Region_4,UiMapID,OrderIndex,MapID\n0,0,1,1,0,0,260,380,7,0,0\n",
        )?;
        let run = |mode: &str, ok: bool| {
            let out = Command::new(env!("CARGO_BIN_EXE_wowsim"))
                .args(["harvest-archive", mode])
                .arg(root)
                .arg(&addons)
                .arg(&sv)
                .arg(&build)
                .env("WOWSIM_ADDONS", Path::new(ROOT).join("addon"))
                .output()
                .unwrap();
            assert_eq!(
                out.status.success(),
                ok,
                "{}",
                String::from_utf8_lossy(&out.stderr)
            );
            String::from_utf8(if ok { out.stdout } else { out.stderr }).unwrap()
        };
        fn listed(root: &Path) -> BTreeSet<std::path::PathBuf> {
            let mut files = BTreeSet::new();
            for e in fs::read_dir(root).unwrap() {
                let p = e.unwrap().path();
                if p.is_dir() {
                    files.extend(listed(&p));
                }
                files.insert(p);
            }
            files
        }
        let before = listed(root);
        assert!(run("status", true).contains("copied_through=2"));
        assert_eq!(listed(root), before);
        let first = archive.join("1.txt");
        fs::write(&first, chunks[0].replace("character=c1", "character=c2"))?;
        assert!(run("build", false).contains("digest mismatch") && old.is_file());
        fs::write(first, &chunks[0])?;
        assert!(run("build", true).contains("cut=2,"));
        assert!(!old.exists());
        assert_eq!(fs::read_to_string(sv)?, save);
        assert!(!fs::read_to_string(target.join("Harvest_Archive.toc"))?.contains("LoadOnDemand"));
        let prefix = checkpoint(&world(&chunks[..2], true)?)?;
        let cold = PyDict::new(py);
        cold.set_item("checkpoint", &prefix)?;
        lua.call_method1(
            "execute",
            (format!(
                "HarvestChecklistDB = {}",
                c.call_method1("literal", (cold,))?
            ),),
        )?;
        let source = fs::read_to_string(target.join("Archive.lua"))?;
        lua.call_method1("execute", (&source,))?;
        let items=lua.call_method1("execute",(r#"local function decode(cp)
    assert(cp.format == K.FORMAT)
    return K.UnpackDir("book.items", cp.blocks["book.items"], cp.cut)
end
local a,b = HarvestChecklistDB.checkpoint, HarvestArchiveDB
assert(a.cut == b.cut and a.root == b.root and a.install == b.install and a.generation == b.generation)
return decode(a), decode(b)"#,))?;
        let before = plain(&items.get_item(0)?)?;
        assert!(before.is_truthy()? && before.eq(plain(&items.get_item(1)?)?)?);
        let _store = patch(&h, "store", &constant(py, archive.display().to_string())?)?;
        let journal = h.call_method0("Journal")?;
        journal.call_method0("refresh")?;
        assert_eq!(
            journal
                .getattr("chunks")?
                .call_method0("values")?
                .try_iter()?
                .map(|s| s?.extract::<String>())
                .collect::<PyResult<Vec<_>>>()?,
            chunks
        );
        assert!(journal.getattr("copied_through")?.eq(2)?);
        let db = journal.getattr("db")?;
        for (end, expected) in [(2, prefix), (3, expected)] {
            let w = world(&[], false)?;
            w.call_method1("execute", (&source,))?;
            let globals = w.call_method0("globals")?;
            let live = globals.getattr("HarvestDB")?;
            live.setattr("seq", end)?;
            if end > 2 {
                live.setattr(
                    "chunks",
                    w.call_method1("table_from", (db.get_item("chunks")?,))?,
                )?;
            }
            globals.setattr("EXPECTED", c.call_method1("to_lua", (&w, expected))?)?;
            w.call_method1(
                "execute",
                (
                    r#"HarvestChecklistDB.checkpoint = {format=C.Checkpoint.FORMAT-1}
C.journal.before = HarvestDB.seq
C.Read()
finish()
assert(C.LoadLog.read.restored == 2 and C.LoadLog.read.restoredFrom == "archive")
assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
compare(EXPECTED)"#,
                ),
            )?;
        }
        let w = c.call_method1(
            "world",
            (
                seed,
                Vec::<String>::new(),
                py.None(),
                db.get_item("manifest")?,
                false,
            ),
        )?;
        let live = w.call_method0("globals")?.getattr("HarvestDB")?;
        live.setattr("seq", 3)?;
        live.setattr(
            "chunks",
            w.call_method1(
                "table_from",
                (h.call_method1("numbered", (db.get_item("chunks")?,))?,),
            )?,
        )?;
        w.call_method1(
            "execute",
            (r#"local original = {format=19}
HarvestChecklistDB.checkpoint = original
HarvestArchiveDB = {format=18, blocks={}}
local problems = 0
WC.Problem = function() problems = problems + 1 end
C.journal.before = HarvestDB.seq
C.Read()
finish()
assert(problems == 1 and C.LoadLog.read.missing == HarvestDB.seq - 1)
assert(not C.LoadLog.read.restored and HarvestChecklistDB.checkpoint == original)"#,),
        )?;
        Ok(())
    })
}

#[path = "journal.rs"]
mod journal;

#[path = "records.rs"]
mod history;

#[path = "collector.rs"]
mod collector;

#[path = "measure.rs"]
mod measure;

#[path = "lives.rs"]
mod lives;
