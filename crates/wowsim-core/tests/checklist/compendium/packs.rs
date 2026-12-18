use super::*;
use sha2::{Digest, Sha256};

#[test]
fn precompute() {
    let mut g = pack_world(17);
    g.projection();
    for source in ["EGLink", "DropTables", "Baseline"] {
        let dir = format!("Compendium_{source}");
        let toc = addon(&format!("{dir}/{dir}.toc"));
        let indices = toc
            .lines()
            .filter(|s| s.starts_with("Data_Index"))
            .collect::<Vec<_>>();
        assert_eq!(indices.len(), 1);
        if source == "Baseline" {
            let folder = Path::new(ROOT).join("addon").join(&dir);
            assert_eq!(
                folder
                    .read_dir()
                    .unwrap()
                    .filter(|f| f
                        .as_ref()
                        .unwrap()
                        .file_name()
                        .to_str()
                        .unwrap()
                        .starts_with("Data_Index_"))
                    .count(),
                1
            );
            for file in toc.lines().filter(|s| s.ends_with(".lua")) {
                let data = fs::read(folder.join(file)).unwrap();
                assert!(!data.contains(&b'\r') && data.len() < 32_000_000, "{file}");
            }
            g.toc(&dir);
        }
        let pack = format!("Compendium{source}");
        g.set("PACK_NAME", &json!(pack));
        let body = g.eval(include_str!("regenerate.lua"));
        let body = body.as_str().unwrap();
        assert_eq!(
            indices[0],
            format!(
                "Data_Index_{:.16}.lua",
                format!("{:x}", Sha256::digest(body))
            )
        );
        assert!(body.len() < 32_000_000);
        assert_eq!(addon(&format!("{dir}/{}", indices[0])), body);
        assert!(g.eval(include_str!("constants.lua")).as_u64().unwrap() < 131072);
    }
    g.fixture("compendium/demand");
}
#[test]
fn travel() {
    let mut g = empty();
    g.exec("cpu=WOWSIM_WALL_MS");
    g.fixture("compendium/travel");
    let mut g = Game::setup(Input::Journal(json!([]), 17), true);
    g.files("WowCompanion_Panels", "PanelBuild");
    g.fixture("compendium/evidence");
}
#[test]
fn eglink_gaps() {
    let mut g = pack_world(0);
    for gap in [
        include_str!("gap4.lua"),
        include_str!("gap6.lua"),
        include_str!("gap8.lua"),
    ] {
        assert_eq!(g.eval(gap), json!({}));
    }
    let mut g = pack_world(0);
    g.files("WowCompanion_Items", "Items Data");
    g.exec(
        "assert(not HarvestChecklist.Claims.BaselineHas()); HarvestChecklist.Claims.Generation()",
    );
    g.toc("Compendium_Baseline");
    g.fixture("compendium/baseline");
}
