use super::*;
#[test]
fn evidence() {
    let mut g = Game::journal_world(&Input::Planted, "");
    g.packs();
    g.checklist();
    g.window();
    g.files("Compendium_Baseline", "Data_Init Data_quest Data_npc");
    g.fixture("compendium/quest_evidence");
    for f in ["postings", "reference_answers"] {
        let mut g = empty();
        g.files("Compendium_Baseline", "Data_Init Data_npc");
        g.fixture(&format!("compendium/{f}"));
    }
    let mut g = Game::new();
    g.fixture("compendium/personal_setup");
    g.files("WowCompanion_Loot", "Loot LootData");
    g.fixture("compendium/personal_loot");
    empty().fixture("compendium/personal_evidence");
    empty().fixture("compendium/fishing_evidence");
}
#[test]
fn archive_evidence() {
    let header = "0 session schema=31 start=login install=A character=c1 time=100000";
    let prefix = json!(format!(
        "{header}\n1 loot fish o444 - - 7 0 0 - 424241:1\n2 container 445 - 424242:1\n3 loot open o446 - - 7 0 0 - 424243:2\n4 vendor 447 7 0 0 - 424244/40/1/-1\n5 handin 448 n449 - - - 424245:1\n6 made 424246 2\n7 variant kill n450 424247 3 -\n8 recipes 1 1 0 19049/1\n9 count"
    ));
    let mut first = world(17, std::slice::from_ref(&prefix));
    first.exec("C.Read() finish()");
    let saved =
        first.eval("return 'HarvestArchiveDB='..SAVE_LITERAL(HarvestChecklistDB.checkpoint)");
    let mut g = world(
        17,
        &[prefix, json!(format!("{header}\n1 made 424248 1\n2 count"))],
    );
    g.exec(saved.as_str().unwrap());
    g.fixture("compendium/archive_evidence");
}
#[test]
fn candidates() {
    let mut g = Game::journal_world(&Input::Planted, "");
    g.packs();
    g.checklist();
    g.window();
    for case in [
        "candidates",
        "quest_sources",
        "archives",
        "by_item",
        "by_quest",
        "by_spell",
    ] {
        g.fixture(&format!("compendium/{case}"));
    }
}
#[test]
fn place() {
    let helper = read("src/mcp/live/place.lua");
    for scenario in [
        include_str!("place.lua"),
        include_str!("gc_invariance.lua"),
        include_str!("warmed_map.lua"),
    ] {
        empty().exec(&format!("local a={{}}\n{helper}\n{scenario}"));
    }
}
#[test]
fn long_session() {
    empty().fixture("compendium/long_session")
}
#[test]
fn presence() {
    let mut g = claimed();
    g.fixture("compendium/learned");
    g.fixture("compendium/item_ways");
    g.fixture("compendium/recipe");
    Game::setup(Input::Journal(json!([]), 71309), true).fixture("compendium/presence_search");
    let mut early = claimed();
    early.files("WowCompanion", "Pages");
    early.files("Harvest_Checklist", "Provide");
    early.fixture("compendium/early");
    let mut g = Game::journal_world(&Input::Planted, "");
    g.packs();
    g.checklist();
    g.window();
    g.files("WowCompanion_Items", "Items Data");
    g.fixture("compendium/patterns");
}
