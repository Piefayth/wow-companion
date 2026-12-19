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
            .env_remove("WOW_COMPANION_DATA")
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
            .env_remove("WOW_COMPANION_DATA")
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
    use rayon::prelude::*;
    fn collect(path: &Path, out: &mut Vec<std::path::PathBuf>) {
        for file in fs::read_dir(path).unwrap() {
            let path = file.unwrap().path();
            if path.is_dir() {
                if !matches!(path.file_name().unwrap().to_str(), Some("target" | "__pycache__")) {
                    collect(&path, out)
                }
                continue;
            }
            if matches!(path.extension().and_then(|s| s.to_str()), Some("py" | "rs" | "lua")) {
                out.push(path);
            }
        }
    }
    let own = regex::bytes::Regex::new(
        r"(?i)DBCache|ItemProbe|hotfixes\(|ItemSparse\.csv|\bItem\.csv|ItemEffect\.csv|ItemXItemEffect\.csv",
    )
    .unwrap();
    let addon_words = regex::bytes::Regex::new(
        r#""Options_List_Active"|bagsPlace|Mail\.Attach\(|Mail\.CanAttach|Mail\.Detach|Attach's"#,
    )
    .unwrap();
    let tools_words = regex::bytes::Regex::new(
        r"bagsPlace|Mail\.Attach\(|Mail\.CanAttach|Mail\.Detach|Attach's",
    )
    .unwrap();
    let mut files = Vec::new();
    for top in ["addon", "src", "tools", "crates"] {
        collect(&Path::new(ROOT).join(top), &mut files);
    }
    files.par_iter().for_each(|path| {
        let ext = path.extension().and_then(|s| s.to_str()).unwrap_or("");
        let project = path.strip_prefix(ROOT).unwrap();
        let bytes = wowsim_core::record::read_addon(path).unwrap();
        if project.starts_with("addon") {
            if ext == "lua" {
                assert!(
                    !addon_words.is_match(&bytes),
                    "{project:?}: {:?}",
                    addon_words.find(&bytes).map(|m| String::from_utf8_lossy(m.as_bytes()).into_owned())
                );
            }
            return;
        }
        if project.starts_with("tools") && ext != "rs" {
            assert!(
                !tools_words.is_match(&bytes),
                "{project:?}: {:?}",
                tools_words.find(&bytes).map(|m| String::from_utf8_lossy(m.as_bytes()).into_owned())
            );
        }
        if ![
            "src/items.rs",
            "src/items/dbd.rs",
            "src/items/probe.rs",
            "crates/wowsim-core/tests/market/tools.rs",
        ]
        .iter()
        .any(|p| project == Path::new(p))
        {
            assert!(!own.is_match(&bytes), "{project:?}: {:?}", own.find(&bytes))
        }
    });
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
