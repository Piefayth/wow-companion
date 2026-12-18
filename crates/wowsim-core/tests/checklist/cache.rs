use super::*;
#[path = "../shared/journal.rs"]
mod verified;

fn world(chunks: Value) -> Game {
    let mut g = Game::setup(Input::Journal(chunks, 71346), true);
    g.fixture("boot");
    g.fixture("spatial");
    g.fixture("literal");
    g.fixture("cache");
    g.exec("HarvestDB.install='A'");
    g
}
fn planted() -> Value {
    static CHUNKS: LazyLock<Value> =
        LazyLock::new(|| Game::setup(Input::Planted, false).eval("return HarvestDB.chunks"));
    CHUNKS.clone()
}
fn save(g: &mut Game) -> String {
    g.eval("return 'HarvestChecklistDB='..SAVE_LITERAL(HarvestChecklistDB)..' HarvestDB.manifest='..SAVE_LITERAL(HarvestDB.manifest)").as_str().unwrap().to_owned()
}
fn checkpoint() -> &'static str {
    static SAVED: LazyLock<String> = LazyLock::new(|| {
        let mut g = world(planted());
        g.exec("commit() cold() budget()");
        save(&mut g)
    });
    &SAVED
}
#[test]
fn writer() {
    let mut g = world(json!([]));
    g.exec("startWriter()");
    g.files("Harvest", "Journal");
    g.exec("writer()");
}
#[test]
fn traversal() {
    world(json!(["x".repeat(16384)])).exec("traversal()");
    world(json!([])).exec("yielding()");
}
#[test]
fn warm() {
    let mut cold = world(planted());
    cold.exec("commit() cold() budget()");
    let mut g = world(planted());
    g.exec(&save(&mut cold));
    g.exec("useClock() OLD=HarvestDB.seq trap() restore() warm()");
    g.set("expected", &cold.eval("return SAVE_LITERAL(destinations())"));
    g.exec("same(assert(loadstring('return '..expected))(),destinations(),'sorted destinations')");
}
fn extended() -> Value {
    let mut chunks = planted();
    let head = chunks[0].as_str().unwrap().lines().next().unwrap().to_owned();
    chunks.as_array_mut().unwrap().push(json!(head));
    chunks
}
#[test]
fn suffix() {
    let mut chunks = extended();
    let tail = chunks.as_array_mut().unwrap().last_mut().unwrap();
    *tail = json!(
        tail.as_str()
            .unwrap()
            .replace("character=c1", "character=c2")
            .replace("time=1000", "time=9000")
    );
    let mut g = world(chunks);
    g.exec(checkpoint());
    g.exec("commit() suffix()");
    let mut full = world(g.eval("return HarvestDB.chunks"));
    full.exec("C.Read() finish()");
    g.set(
        "expected",
        &full.eval("return SAVE_LITERAL(HarvestChecklistDB.checkpoint)"),
    );
    g.exec("EXPECTED=assert(loadstring('return '..expected))() trap() incremental()");
}
#[test]
fn failures() {
    let mut g = world(planted());
    g.exec(checkpoint());
    let base = g.0.snapshot();
    for broken in [
        "db.format=14",
        "db.format=15",
        "db.format=17",
        "db.format=18",
        "db.format=20",
        "db.head='broken'",
        "db.blocks['places.rev']=nil",
        "local h=K.Decode('head',db.cut,db.head) h.fields.book.flights=nil db.head=K.Encode('head',db.cut,h,db.cut,0)",
        "db.root=db.root+1",
        "db.cut=db.cut+1",
        "db.install='other'",
        "db.build='old'",
        "HarvestDB.manifest.generation='replacement'",
    ] {
        g.0.restore(&base);
        g.exec(&format!(
            "local db=HarvestChecklistDB.checkpoint; {broken} reject()"
        ));
    }
    for test in [
        "corruptNpc()",
        "corruptStretch()",
        "C.Read() finish() rehash()",
        "pressure()",
    ] {
        g.0.restore(&base);
        g.exec(test);
    }
    let mut altered = planted();
    let head = altered[0].as_str().unwrap();
    let changed = head.replace("character=c1", "character=c2");
    assert_ne!(changed, head);
    assert_eq!(changed.len(), head.len());
    altered[0] = json!(changed);
    let mut g = world(altered);
    g.exec(checkpoint());
    g.exec("HarvestDB.manifest=nil C.Read() finish() assert(not C.LoadLog.read.restored and C.Ready())");
}
#[test]
fn damage() {
    let mut g = world(planted());
    g.exec(checkpoint());
    g.exec("ORIGINAL=HarvestChecklistDB.checkpoint HarvestChecklistDB={}");
    let base = g.0.snapshot();
    for kind in ["swapped", "payload", "seq"] {
        g.0.restore(&base);
        g.exec(&format!("archiveDamage('{kind}')"));
    }
    g.0.restore(&base);
    g.set(
        "CHECKPOINT_LUA",
        &json!(addon("Harvest_Checklist/Checkpoint.lua")),
    );
    g.exec("lifePage() stretchPage() bigPage() lifeCount()");
}
#[test]
fn interrupted() {
    let mut g = world(extended());
    g.exec(checkpoint());
    g.exec("commit()");
    let base = g.0.snapshot();
    for test in [
        "freezeFailure()",
        "packFailure()",
        "oldArchive()",
        "lifeDamage('swapped')",
        "lifeDamage('payload')",
        "lifeDamage('seq')",
        "ARCHIVE=HarvestChecklistDB.checkpoint HarvestChecklistDB={} archiveSuffix()",
    ] {
        g.0.restore(&base);
        g.exec(test)
    }
}
#[test]
fn scale() {
    let mut cold = world(planted());
    cold.exec("scale() commit() scaleRead() pages() budget()");
    let sv=cold.eval("return 'HarvestChecklistDB='..SAVE_LITERAL(HarvestChecklistDB)..' HarvestDB='..SAVE_LITERAL(HarvestDB)");
    let mut g = world(json!([]));
    g.exec(sv.as_str().unwrap());
    let base = g.0.snapshot();
    g.exec("C.journal.before=HarvestDB.seq useClock() OLD=HarvestDB.seq trap() scaleRestore()");
    g.0.restore(&base);
    g.exec("scaleAppend() commit() trap() useClock() scaleSuffix()");
}
#[test]
fn heat() {
    let chunks = json!([world(json!([])).eval("return passes()")]);
    let mut cold = world(chunks.clone());
    cold.exec("commit() C.Read() finish()");
    let expected = cold.eval("return SAVE_LITERAL(heat())");
    cold.exec("assert(HarvestChecklistDB.later.places['4:7'].passes)");
    let mut g = world(chunks);
    g.exec(&save(&mut cold));
    g.set("expected", &expected);
    g.exec("C.Read() finish() C.Places.Pass=function() error('replayed covered disk') end same(assert(loadstring('return '..expected))(),heat(),'heat')");
}

#[test]
fn archive() -> std::io::Result<()> {
    use std::{collections::BTreeSet, process::Command};
    let mut plant = Game::setup(Input::Planted, false);
    let extra = plant.eval(include_str!("archive.lua"));
    let first = plant.eval("assert(#chunks==1) return chunks[1]");
    let first = first.as_str().unwrap();
    let dt = first.lines().last().unwrap().split_once(' ').unwrap().0;
    let chunks = [
        format!("{first}\n{dt} count"),
        extra[0].as_str().unwrap().to_owned(),
        extra[1].as_str().unwrap().to_owned(),
    ];
    let world = |data: &[String]| {
        let mut g = Game::setup(Input::Journal(json!(data), 20261214), true);
        g.fixture("boot");
        g.fixture("literal");
        g.fixture("cache");
        g.exec("HarvestDB.install='A'");
        g
    };
    let mut full = world(&chunks);
    full.exec(
        "HarvestDB.manifest={install='A',generation='g1',cut=0,bytes=0,roots={}} commit() C.Read() finish()",
    );
    full.exec(
        r#"local items = unpackFold(HarvestChecklistDB.checkpoint).book.items
for id=5001,5008 do assert(items[id],id) end
assert(items[5003].opened and items[5004].loot and items[5005].vendors)
local n = 0
for _ in pairs(items[5001].loot) do n = n+1 end
assert(n == 3)"#,
    );
    let expected = full.eval("return SAVE_LITERAL(HarvestChecklistDB.checkpoint)");
    let save = full.eval("local d=HarvestDB d.chunks={[3]=d.chunks[3]} return 'HarvestDB='..SAVE_LITERAL(d)");
    let save = save.as_str().unwrap();
    let tmp = temp::Temp::new("archive");
    let root = &tmp.0;
    let sv = root.join("Harvest.lua");
    let archive = root.join("harvest/A");
    let addons = root.join("AddOns");
    let target = addons.join("Harvest_Archive");
    fs::create_dir_all(&target)?;
    let old = target.join("Init.lua");
    fs::write(&old, "HarvestArchiveDB = {format=18}")?;
    fs::write(&sv, save)?;
    fs::create_dir_all(&archive)?;
    for (i, chunk) in chunks[..2].iter().enumerate() {
        fs::write(archive.join(format!("{}.txt", i + 1)), chunk)?;
    }
    let build = full.eval("local v,b=GetBuildInfo() return v..'.'..b");
    let build = build.as_str().unwrap();
    let gd = root.join("gamedata").join(build);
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
            .arg(build)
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
    assert_eq!(fs::read_to_string(&sv)?, save);
    assert!(!fs::read_to_string(target.join("Harvest_Archive.toc"))?.contains("LoadOnDemand"));

    let source = fs::read_to_string(target.join("Archive.lua"))?;
    let mut prefix = world(&chunks[..2]);
    prefix.exec(save);
    prefix.exec("HarvestDB.seq=2 HarvestDB.chunks=chunks C.Read() finish()");
    let cold = prefix.eval("return SAVE_LITERAL(HarvestChecklistDB.checkpoint)");
    prefix.exec(&source);
    prefix.exec(
        r#"local function decode(cp)
        assert(cp.format == K.FORMAT)
        return K.UnpackDir("book.items",cp.blocks["book.items"],cp.cut)
    end
    local a,b=HarvestChecklistDB.checkpoint,HarvestArchiveDB
    assert(a.cut==b.cut and a.root==b.root and a.install==b.install and a.generation==b.generation)
    local items=decode(a)
    assert(next(items))
    same(items,decode(b),"items")"#,
    );
    let mut journal = verified::Journal::default();
    journal.refresh(&sv, &archive)?;
    assert_eq!(journal.generation(), "g1");
    assert_eq!(journal.copied_through(), 2);
    assert_eq!(
        journal.chunks().values().collect::<Vec<_>>(),
        chunks.iter().collect::<Vec<_>>()
    );
    for (end, cp) in [(2, cold), (3, expected)] {
        let mut g = world(&[]);
        g.exec(save);
        g.exec(&source);
        g.exec(&format!("HarvestDB.seq={end} EXPECTED={}", cp.as_str().unwrap()));
        g.exec(
            r#"if HarvestDB.seq==2 then HarvestDB.chunks={} end
HarvestChecklistDB.checkpoint = {format=C.Checkpoint.FORMAT-1}
C.journal.before = HarvestDB.seq
C.Read()
finish()
assert(C.LoadLog.read.restored == 2 and C.LoadLog.read.restoredFrom == "archive")
assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
compare(EXPECTED)"#,
        );
    }
    let mut broken = world(&[]);
    broken.exec(save);
    broken.exec(
        r#"local original = {format=19}
HarvestChecklistDB.checkpoint = original
HarvestArchiveDB = {format=18, blocks={}}
local problems = 0
WC.Problem = function() problems = problems + 1 end
C.journal.before = HarvestDB.seq
C.Read()
finish()
assert(problems == 1 and C.LoadLog.read.missing == HarvestDB.seq - 1)
assert(not C.LoadLog.read.restored and HarvestChecklistDB.checkpoint == original)"#,
    );
    Ok(())
}
