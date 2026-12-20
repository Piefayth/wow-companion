use super::*;

mod archive;
mod harvest;
mod places;
#[test]
fn baseline_drops() {
    let root = std::env::temp_dir().join("tier3-baseline/QuestieDB-Forever/QuestieDB");
    if !wowsim_core::record::try_exists(&root).unwrap() {
        return;
    }
    let toc = wowsim_core::record::read_to_string(root.join("QuestieDB_Forever.toc")).unwrap();
    let metadata = toc
        .lines()
        .filter_map(|s| s.strip_prefix("## ")?.split_once(": "))
        .filter(|(key, _)| {
            key.starts_with("X-Item-") || matches!(*key, "Version" | "X-BUILD-COMMIT")
        })
        .collect::<std::collections::HashMap<_, _>>();
    assert_eq!(metadata["Version"], "1.1.14");
    assert_eq!(
        metadata["X-BUILD-COMMIT"],
        "1fe38c78a2b4cebe09f8d8a0e50181f0d59681b3"
    );
    let mut g = Game::new();
    g.files("Compendium_Baseline", "Data_Init Data_item");
    g.set("TOC", &json!(metadata));
    g.exec(include_str!("drops.lua"));
}
