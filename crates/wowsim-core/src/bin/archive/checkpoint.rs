//! Exercise the game's save files in independent native clients at every journal cut.
use super::*;

fn open(saves: BTreeMap<String, Vec<u8>>, width: f32) -> Result<Simulator> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    let maps = BTreeMap::from([(
        1454,
        Map {
            name: "Orgrimmar".into(),
            kind: 3,
            parent: 1414,
            bounds: Some((1, [width, 0., 0., 2000.])),
        },
    )]);
    let mut sim = client(maps, "1.60.1.71427", &root, &[], saves)?;
    sim.exec("SIM_MEASURE_SECRET({}, 'SecretWhenUnitIdentityRestricted', false, 'player')")?;
    sim.load_addon("Harvest")?;
    Ok(sim)
}

fn save(sim: &mut Simulator, name: &CStr) -> Result<Vec<u8>> {
    let l = sim.raw_state();
    unsafe {
        ffi::lua_getfield(l, ffi::LUA_GLOBALSINDEX, name.as_ptr());
        let bytes = save_bytes(name.to_str()?, l, -1);
        ffi::lua_pop(l, 1);
        bytes
    }
}

fn read(harvest: &[u8], checklist: &[u8], width: f32) -> Result<Simulator> {
    let saves = BTreeMap::from([
        ("Harvest".into(), harvest.to_vec()),
        ("Harvest_Checklist".into(), checklist.to_vec()),
    ]);
    let mut sim = open(saves, width)?;
    sim.load_addon("Harvest_Checklist")?;
    sim.exec_host(include_str!("checkpoint.lua"), "@checkpoint.lua")?;
    Ok(sim)
}

fn until(sim: &mut Simulator, condition: &str) -> Result<()> {
    for _ in 0..600 {
        if sim.eval_json(condition, "@progress", &serde_json::Value::Null)? == true {
            return Ok(());
        }
        sim.tick(1. / 60.)?;
    }
    Err(format!("never completed: {condition}").into())
}

#[test]
fn checkpoint_writer() -> Result<()> {
    let mut sim = open(BTreeMap::new(), 2000.)?;
    sim.event("PLAYER_ENTERING_WORLD", true)?;
    sim.exec(r#"
        local p, job = {kind="at", map=1454, x=400, y=500}, {}
        assert(Harvest.Write(p, job), "height reservation")
        Harvest.Write({kind="kill", npc=9, map=1454})
        Harvest.Fixed(20, 0.1, nil, job)
        assert(p.z==20 and p.ze==0.1)
    "#)?;
    sim.event("CVAR_UPDATE", "nameplateShowAll")?;
    sim.exec(r#"Harvest.Write({kind="kill", npc=8, map=1454})"#)?;
    sim.event("PLAYER_LOGOUT", ())?;
    sim.exec_host(include_str!("journal.lua"), "@journal.lua")?;
    sim.exec("CheckWriter()")?;
    let saves = BTreeMap::from([("Harvest".into(), save(&mut sim, c"HarvestDB")?)]);
    let mut restarted = open(saves, 2000.)?;
    restarted.exec(r#"
        local d = HarvestDB
        assert(d.manifest.generation ~= "truncated" and d.manifest.cut == 0)
        local generation = d.manifest.generation
        Harvest.ReplaceChunks({}, 0)
        assert(d.manifest.generation ~= generation)
    "#)?;
    Ok(())
}

fn paint(sim: &mut Simulator) -> Result<()> {
    sim.load_addon("WowCompanion_Compendium")?;
    sim.exec(r#"WC.Window.Show() WC.Pages.ShowTab("Compendium")"#)?;
    until(sim, "return HarvestChecklist.BookStore.claimsReady() and not next(HarvestChecklist.BookStore.jobs)")?;
    sim.call_global_noargs("Paint")?;
    until(sim, "return PaintSettled()")
}

#[test]
fn checkpoint() -> Result<()> {
    let mut source = open(BTreeMap::new(), 2000.)?;
    source.exec_host(include_str!("journal.lua"), "@journal.lua")?;
    let mut saves = Vec::new();
    for _ in 0..7 {
        source.call_global_noargs("AppendChunk")?;
        saves.push(save(&mut source, c"HarvestDB")?);
    }
    let all = saves.pop().unwrap();
    source.call_global_noargs("CheckCopies")?;
    let mut cold = read(&all, b"", 2000.)?;
    cold.exec("Fold() Expected = HarvestChecklistDB.checkpoint")?;
    let expected = save(&mut cold, c"Expected")?;
    let mut damage = vec![save(&mut cold, c"HarvestChecklistDB")?];
    paint(&mut cold)?;
    drop(cold);
    for (i, raw) in saves.iter().enumerate() {
        let mut first = read(raw, b"", 2000.)?;
        first.exec("HarvestChecklist.Read()")?;
        first.event("PLAYER_ENTERING_WORLD", false)?;
        until(&mut first, "return HarvestChecklist.LoadLog.read.ended ~= nil")?;
        first.exec("assert(HarvestChecklist.Facts().seq == HarvestDB.seq + 1)")?;
        let prefix = save(&mut first, c"HarvestChecklistDB")?;
        let trimmed = save(&mut first, c"HarvestDB")?;
        let mut warm = read(&trimmed, &prefix, 3000.)?;
        warm.exec("Warm()")?;
        let mut later = read(&all, &prefix, 2000.)?;
        later.exec_host(std::str::from_utf8(&expected)?, "@expected")?;
        later.exec(&format!("Resume({}) Check(Expected)", i + 1))?;
        until(&mut later, "return HarvestChecklist.BookStore.claimsReady()")?;
        later.exec("Inspect() Check(Expected)")?;
        if i == 2 {
            paint(&mut warm)?;
            damage.push(prefix);
        }
    }
    for saved in damage {
        let mut damaged = read(&all, &saved, 2000.)?;
        damaged.exec_host(std::str::from_utf8(&expected)?, "@expected")?;
        damaged.exec("Damage()")?;
        until(&mut damaged, "return Recovered()")?;
        damaged.exec("Check(Expected)")?;
    }
    Ok(())
}
