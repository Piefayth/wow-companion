use super::game::{Game, ROOT, read};
use super::temp::Temp;
use std::{fs, path::Path, process::Command};

#[test]
fn item_tables() {
    let game = read("tools/game.py");
    for key in ["\"SpellReagents\"", "\"WorldMapOverlayTile\""] {
        assert!(!game.contains(key))
    }
    let root = Temp::new("tables");
    let data = root.0.join("wow-companion/gamedata/1.2.3.456");
    fs::create_dir_all(&data).unwrap();
    fs::write(data.join("ItemSparse.csv"), "ID,Display_lang\n1,Secret\n").unwrap();
    let exe = Path::new(ROOT).join("target/debug/wow-companion.exe");
    let cli = |args: &[&str]| {
        Command::new(&exe)
            .arg("items")
            .args(args)
            .env("LOCALAPPDATA", &root.0)
            .output()
            .unwrap()
    };
    let out = cli(&["allowed-tables"]);
    assert!(
        out.status.success()
            && serde_json::from_slice::<Vec<String>>(&out.stdout)
                .unwrap()
                .contains(&"SpellName".into())
    );

    for name in [
        "ItemSparse",
        "itemsparse",
        "ITEMSPARSE",
        "Item",
        "item",
        "ItemSearchName",
        "ItemEffect",
        "itemeffect",
        "CreatureDisplayInfo",
    ] {
        assert!(!cli(&["table-path", name]).status.success(), "{name}");
    }
    for name in ["ItemSparse", "itemsparse", "ITEMSPARSE"] {
        let out = Command::new(&exe)
            .args(["items", "table-path", name, "--build", "1.2.3.456"])
            .env("LOCALAPPDATA", &root.0)
            .env_remove("WOW_COMPANION_TOOL")
            .env(
                "WC_GAMEDATA_ALLOWED",
                r#"["ItemSparse","itemsparse","ITEMSPARSE"]"#,
            )
            .env("WC_GAMEDATA_DIR", &data)
            .env("WC_GAMEDATA_BUILD", "1.2.3.456")
            .output()
            .unwrap();
        assert!(!out.status.success(), "{name}");
    }
    for locale in [
        "../1.2.3.456/ItemSparse",
        r"..\1.2.3.456\ItemSparse",
        "",
        "en",
        "enUS/..",
    ] {
        assert!(
            !cli(&[
                "table-path",
                "SpellName",
                "--locale",
                locale,
                "--build",
                "1.2.3.456"
            ])
            .status
            .success()
        )
    }
    for build in ["../1.2.3.456", "1.2.3", ""] {
        assert!(
            !cli(&["table-path", "SpellName", "--build", build])
                .status
                .success()
        )
    }
}
#[test]
fn source_ownership() {
    fn visit(path: &Path, own: &regex::Regex) {
        for file in fs::read_dir(path).unwrap() {
            let path = file.unwrap().path();
            if path.is_dir() {
                if !matches!(path.file_name().unwrap().to_str(), Some("target" | "__pycache__")) {
                    visit(&path, own)
                }
                continue;
            }
            let ext = path.extension().and_then(|s| s.to_str()).unwrap_or("");
            let project = path.strip_prefix(ROOT).unwrap();
            if !matches!(ext, "py" | "rs" | "lua") {
                continue;
            }
            let bytes = fs::read(&path).unwrap();
            let text = String::from_utf8_lossy(&bytes);
            if project.starts_with("tools") || project.starts_with("addon") {
                if ext == "lua" && project.starts_with("addon") {
                    assert!(!text.contains("\"Options_List_Active\""), "{project:?}")
                }
                if ext != "rs" {
                    for word in [
                        "bagsPlace",
                        "Mail.Attach(",
                        "Mail.CanAttach",
                        "Mail.Detach",
                        "Attach's",
                    ] {
                        assert!(!text.contains(word), "{project:?}: {word}")
                    }
                }
            }
            if !project.starts_with("addon")
                && ![
                    "src/items.rs",
                    "src/items/dbd.rs",
                    "src/items/probe.rs",
                    "crates/wowsim-core/tests/market/tools.rs",
                ]
                .iter()
                .any(|p| project == Path::new(p))
            {
                assert!(!own.is_match(&text), "{project:?}: {:?}", own.find(&text))
            }
        }
    }
    let own = regex::Regex::new(
        r"(?i)DBCache|ItemProbe|hotfixes\(|ItemSparse\.csv|\bItem\.csv|ItemEffect\.csv|ItemXItemEffect\.csv",
    )
    .unwrap();
    for top in ["addon", "src", "tools", "crates"] {
        visit(&Path::new(ROOT).join(top), &own)
    }
}

#[test]
fn items() {
    for ids in [
        vec![7],
        vec![3, 9],
        vec![1, 2, 3, 40, 41, 1000, 99999],
        (5..400).step_by(7).collect(),
    ] {
        let mut g = Game::new();
        g.files("_Items", "Items");
        g.call("ids=...", &serde_json::json!(ids));
        g.fixture("sparse")
    }
    let mut g = Game::new();
    g.files("_Items", "Items Data");
    g.fixture("packed")
}
