use super::*;

fn world(chunks: Value) -> Game {
    let mut g = Game::setup(Input::Journal(chunks, 71346), true);
    g.fixture("boot");
    g.fixture("spatial");
    g.fixture("literal");
    g.set("LUA_FILE_BYTES", &json!(crate::limits::LUA_FILE_BYTES));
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
fn traversal() {
    world(json!(["x".repeat(16384)])).exec("traversal()");
    world(json!([])).exec("yielding()");
}
#[test]
fn warm() {
    let mut cold = world(planted());
    cold.exec("commit() cold() budget()");
    let saved = save(&mut cold);
    let expected = cold.eval("return SAVE_LITERAL(destinations())");
    let reload = |saved: &str| {
        let mut g = world(planted());
        g.exec(saved);
        g.exec("useClock() OLD=HarvestDB.seq trap() restore() warm()");
        g.set("expected", &expected);
        g.exec("same(assert(loadstring('return '..expected))(),destinations(),'sorted destinations')");
        g
    };
    let mut warm = reload(&saved);
    // Keep the saved stretches, then rebuild the walking shapes in a fresh VM.
    warm.exec("HarvestChecklistDB.later.places['7:7'].tiers=nil");
    reload(&save(&mut warm));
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
        "db.format=21",
        "db.format=22",
        "db.head='broken'",
        "db.blocks['places.rev']=nil",
        "local h=K.Decode('head',db.cut,db.head) h.fields.book.flights=nil db.head=K.Encode('head',db.cut,h,db.cut,0)",
        "db.root=db.root+1",
        "db.cut=db.cut+1",
        "db.install='other'",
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
        "prunedDamage()",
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
    let mut g = world(chunks);
    g.exec(&save(&mut cold));
    g.set("expected", &expected);
    g.exec("C.Read() finish() C.Places.Pass=function() error('replayed covered disk') end same(assert(loadstring('return '..expected))(),heat(),'heat')");
}
