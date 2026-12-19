use super::*;
fn replay(seed: u32, chunks: &[Value], cut: usize) {
    let mut full = world(seed, chunks);
    full.exec("C.Read() finish() compare(HarvestChecklistDB.checkpoint)");
    let expected = full.eval("return 'EXPECTED='..SAVE_LITERAL(HarvestChecklistDB.checkpoint)");
    let mut first = world(seed, &chunks[..cut]);
    first.fixture("compendium/cut");
    let saved = first.eval("return 'HarvestChecklistDB='..SAVE_LITERAL(HarvestChecklistDB)");
    let mut warm = world(seed, &chunks[..cut]);
    warm.exec(saved.as_str().unwrap());
    warm.exec("C.Read() finish()");
    warm.fixture("compendium/warm_cut");
    let mut later = world(seed, chunks);
    later.exec(saved.as_str().unwrap());
    later.exec("C.Read() finish()");
    assert_eq!(later.eval("return C.LoadLog.read.restored"), cut);
    later.exec(expected.as_str().unwrap());
    later.fixture("compendium/replay");
}
#[test]
fn checkpoint() {
    let mut rnd = Random::new(71346);
    for _ in 0..6 {
        loop {
            let seed = rnd.below(1 << 30);
            let mut g = Game::journal_world(&Input::Random(seed), "");
            let chunks = g.eval("return chunks");
            if let Some(v) = chunks.as_array().filter(|v| v.len() > 1) {
                replay(seed, v, rnd.int(1, v.len() as u32 - 1) as usize);
                break;
            }
        }
    }
    let chunks =
        planted().eval("local n=#chunks chunks[n+1]=chunks[1]:match('^[^\\n]+') return chunks");
    let chunks = chunks.as_array().unwrap();
    replay(71346, chunks, chunks.len() - 1);
}
#[test]
fn harvest_mode() {
    let mut g = Game::new();
    g.fixture("compendium/harvest_mode");
    g.exec("blizzardGamepad()");
    g.files("Harvest", "Mode");
    g.exec(r#"
    local function check()
        for key,v in pairs({SoftTargetFriend=0,SoftTargetFriendArc=2,SoftTargetFriendRange=45,
        SoftTargetEnemy=1,SoftTargetEnemyArc=1,SoftTargetInteractArc=1}) do assert(tonumber(get(key))==v,key) end
    end
    fire("PLAYER_LOGIN") check()
    HarvestDB.mode=true Harvest.ModeApply() check()
    assert(tonumber(get("nameplateMaxDistance"))==60 and tonumber(get("nameplateShowOffscreen"))==1)
    HarvestDB.mode=false Harvest.ModeApply() check()
    assert(tonumber(get("nameplateShowOffscreen"))==0)
    HarvestDB.mode=true Harvest.ModeApply() fire("PLAYER_LOGOUT") check()
    assert(tonumber(get("nameplateShowOffscreen"))==0)"#);
}
#[test]
fn loot() {
    let mut g = Game::new();
    g.fixture("compendium/loot_setup");
    g.files("WowCompanion_Loot", "Loot");
    assert_eq!(g.eval(include_str!("loot.lua")), json!({}));
}
#[test]
fn lootdata() {
    let mut g = Game::new();
    g.fixture("compendium/lootdata_setup");
    g.files("WowCompanion_Loot", "Loot LootData");
    let r = g.eval(include_str!("lootdata.lua"));
    assert_eq!(r["drops"], 20);
    assert_eq!(r["cached"], 0);
    for k in ["first", "after"] {
        assert!(r[k].as_u64().unwrap() <= 20, "{r}")
    }
    for k in ["same", "worth", "group", "corpses", "none"] {
        assert_eq!(r[k], true, "{r}")
    }
    assert!(r["groupAsked"].as_u64().unwrap() <= 1);
}
#[test]
fn terrain_publish() {
    for check in ["return exercise()", include_str!("terrain_public.lua")] {
        let mut g = Game::stage();
        g.exec("HarvestChecklist={} HarvestDB={chunks={},seq=0}");
        g.files("Harvest_Checklist", "Game Grid Sources Records Checkpoint");
        g.exec(&(addon("Harvest_Checklist/Checklist.lua") + "\nTEST_SEE,TEST_FINISH=see,finish"));
        g.files("Harvest_Checklist", "Places Creatures");
        g.fixture("compendium/terrain");
        g.exec(check);
    }
}
#[test]
fn chart() {
    let mut g = Game(wowsim_core::pack::load_headless(Default::default()).unwrap());
    g.0.manage_addons(&Path::new(ROOT).join("addon"), &[], Default::default())
        .unwrap();
    g.0.load_addon("WowCompanion").unwrap();
    g.exec("debug.counter(false)");
    g.fixture("compendium/chart_setup");
    g.files("Harvest_Checklist", "BookMarket");
    g.exec("MK=HarvestChecklist.BookMarket");
    g.fixture("compendium/chart_quotes");
    g.fixture("compendium/axis");
    for (c, want) in [
        (1, "1c"),
        (99, "99c"),
        (100, "1s"),
        (9999, "99s"),
        (10000, "1.0g"),
        (953000, "95.3g"),
        (999499, "99.9g"),
        (999500, "100g"),
        (1317000, "132g"),
        (123400000, "12,340g"),
        (2147483647, "214,748g"),
    ] {
        assert_eq!(g.eval(&format!("return label({c})")), want);
    }
    let pattern = Regex::new(r"^(?:\d{1,3}(,\d{3})*g|\d{1,2}\.\dg|\d{1,2}[sc])$").unwrap();
    let mut rng = Random::new(71346);
    for _ in 0..2000 {
        let max = 10u32.pow(rng.int(1, 9));
        let c = rng.int(1, max);
        assert!(pattern.is_match(g.eval(&format!("return label({c})")).as_str().unwrap()));
    }
    for _ in 0..300 {
        let mut t = 1000;
        let mut reads = vec![];
        for _ in 0..rng.int(0, 40) {
            t += rng.pick(&[600, 3600, 18000, 259200]);
            let low = (rng.unit() >= 0.2).then(|| rng.int(1, 50000));
            let n = rng.int(1, 90);
            reads.push(json!({"t":t,"low":low,"gone":rng.pick(&[0,0,n])}));
        }
        let from = rng.int(0, t + 1);
        let to = from + rng.int(1, 86400 * 30);
        let line = rng.int(1, 60000);
        g.set(
            "sample",
            &json!([
                reads,
                from,
                to,
                rng.pick(&[None, Some(line)]),
                rng.int(40, 500),
                rng.int(30, 300),
                rng.pick(&[0, 18])
            ]),
        );
        g.exec(include_str!("chart.lua"));
    }
}
