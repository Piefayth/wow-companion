//! Rust drives the public APIs of the data tools that still ship as Python modules.
use super::game::{Game, ROOT, read};
use pyo3::{
    exceptions::{PyPermissionError, PyValueError},
    prelude::*,
    types::{PyDict, PyList},
};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
    process::Command,
    sync::Mutex,
};

pub fn with_tools(f: impl FnOnce(Python<'_>) -> PyResult<()>) {
    static LOCK: Mutex<()> = Mutex::new(());
    let _exclusive = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    Python::attach(|py| -> PyResult<()> {
        let sys = py.import("sys")?;
        let tools = Path::new(ROOT).join("tools").display().to_string();
        let path = sys.getattr("path")?;
        if !path.contains(&tools)? {
            path.call_method1("insert", (0, &tools))?;
        }
        sys.setattr("dont_write_bytecode", true)?;
        let os = py.import("os")?;
        let env = os.getattr("environ")?.call_method0("copy")?;
        let _env = patch(&os, "environ", &env)?;
        let clock = Path::new(ROOT).join("crates/wc-dev/target/release/examples/work_clock.dll");
        if clock.is_file() {
            env.set_item("WC_WORK_CLOCK", clock.display().to_string())?;
        }
        env.set_item(
            "WOW_COMPANION_EXE",
            Path::new(ROOT)
                .join("target/debug/wow-companion.exe")
                .display()
                .to_string(),
        )?;
        f(py)
    })
    .unwrap()
}

pub struct Patch<'py>(Bound<'py, PyAny>);
impl Drop for Patch<'_> {
    fn drop(&mut self) {
        self.0.call_method0("stop").unwrap();
    }
}
pub fn patch<'py>(
    object: &Bound<'py, PyAny>,
    name: &str,
    value: &Bound<'py, PyAny>,
) -> PyResult<Patch<'py>> {
    let manager = object
        .py()
        .import("unittest.mock")?
        .getattr("patch")?
        .call_method1("object", (object, name, value))?;
    manager.call_method0("start")?;
    Ok(Patch(manager))
}
pub fn constant<'py>(
    py: Python<'py>,
    value: impl IntoPyObject<'py>,
) -> PyResult<Bound<'py, PyAny>> {
    let kw = PyDict::new(py);
    kw.set_item("return_value", value)?;
    py.import("unittest.mock")?
        .getattr("Mock")?
        .call((), Some(&kw))
}

#[test]
fn money_words() {
    let mut g = Game::new();
    g.run("WC={}");
    g.files("_Market", "Coins");
    with_tools(|py| {
        let game = py.import("game")?;
        for c in [
            0.,
            1.,
            99.,
            100.,
            101.,
            310.,
            9999.,
            10000.,
            10001.,
            31046.,
            62046.,
            1000000.,
            123456789.,
            -310.,
            -1.,
            2.5,
            99.5,
            -2.5,
            0.4,
            13759.5_f64,
        ] {
            let money = game.call_method1("money", (c,))?.extract::<String>()?;
            assert_eq!(g.eval(&format!("return WC.Trade.Coins({c})")), money);
            assert_eq!(
                game.call_method1("copper", (money,))?.extract::<i64>()?,
                (c + 0.5).floor() as i64
            );
        }
        for bare in ["300", "3 10", "3g10", "", "g"] {
            assert!(game.call_method1("copper", (bare,))?.is_none())
        }
        Ok(())
    })
}

pub struct Temp(pub PathBuf);
impl Temp {
    pub fn new(label: &str) -> Self {
        let root = std::env::temp_dir().join(format!("wc-market-{label}-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        Self(root)
    }
    pub fn saves(&self, account: &str) -> PathBuf {
        let folder = self
            .0
            .join("WTF/Account")
            .join(account)
            .join("SavedVariables");
        fs::create_dir_all(&folder).unwrap();
        folder
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap()
    }
}

#[test]
fn saves() {
    let client = Temp::new("saves");
    let folder = client.saves("Test");
    let path = folder.join("Market.lua");
    let mut bytes =
        br#"WowCompanionMarketDB = { ["trades"] = { ["Tester"] = { { ["at"] = 10, ["note"] = ""#
            .to_vec();
    bytes.extend_from_slice(&"→".as_bytes()[..2]);
    bytes.extend_from_slice(br#"\124\226\134\146\0007\12\255\a\b\f\n\r\t\v\\\"\'\q"#);
    bytes.extend_from_slice(b"\\\r\nend\" } } } }");
    fs::write(&path, bytes).unwrap();
    with_tools(|py| {
        let saves = py.import("saves")?;
        let _client = patch(
            py.import("game")?.as_any(),
            "client",
            &constant(py, &client.0)?,
        )?;
        let snap = saves.call_method1("saved", ("Market",))?;
        assert_eq!(snap.getattr("path")?.extract::<PathBuf>()?, path);
        let rows = saves.call_method1("records", (snap,))?;
        let expected = PyDict::new(py);
        expected.set_item("at", 10)?;
        expected.set_item("note", "�|→\x007\x0c�\x07\x08\x0c\n\r\t\x0b\\\"'q\nend")?;
        assert!(rows.eq(PyList::new(py, [expected])?)?);
        let incomplete = folder.join("Incomplete.lua");
        for bad in [
            r#"DB = {"\256"}"#,
            r#"DB = {["gold"]=123,"#,
            r#"DB = {["gold" = 123}"#,
            "DB = {1 2}",
            "DB = {1, junk}",
            "DB = {[nil]=2}",
            "DB = {1e999}",
            r#"GoldDB = {["gold"]=123} OtherDB = {"#,
        ] {
            fs::write(&incomplete, bad)?;
            assert!(
                saves
                    .call_method1("read", (&incomplete,))
                    .unwrap_err()
                    .is_instance_of::<PyValueError>(py),
                "{bad}"
            );
        }
        Ok(())
    })
}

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
    with_tools(|py| {
        let game = py.import("game")?;
        let denied = |name: &str| {
            assert!(
                game.call_method1("db2_table", (name,))
                    .unwrap_err()
                    .is_instance_of::<PyPermissionError>(py),
                "{name}"
            )
        };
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
            denied(name);
            assert!(!cli(&["table-path", name]).status.success(), "{name}")
        }
        let env = py.import("os")?.getattr("environ")?;
        env.call_method1("pop", ("WOW_COMPANION_TOOL", py.None()))?;
        env.set_item(
            "WC_GAMEDATA_ALLOWED",
            r#"["ItemSparse","itemsparse","ITEMSPARSE"]"#,
        )?;
        env.set_item("WC_GAMEDATA_DIR", data.display().to_string())?;
        env.set_item("WC_GAMEDATA_BUILD", "1.2.3.456")?;
        let _fresh = patch(&game, "_ALLOWED_NON_ITEM_TABLES", py.None().bind(py))?;
        for name in ["ItemSparse", "itemsparse", "ITEMSPARSE"] {
            denied(name);
        }
        for locale in [
            "../1.2.3.456/ItemSparse",
            r"..\1.2.3.456\ItemSparse",
            "",
            "en",
            "enUS/..",
        ] {
            assert!(
                game.call_method1("db2_table", ("SpellName", locale))
                    .unwrap_err()
                    .is_instance_of::<PyPermissionError>(py)
            );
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
        Ok(())
    })
}

#[test]
fn source_ownership() {
    fn visit(path: &Path, own: &regex::Regex) {
        for file in fs::read_dir(path).unwrap() {
            let path = file.unwrap().path();
            if path.is_dir() {
                if !matches!(
                    path.file_name().unwrap().to_str(),
                    Some("target" | "__pycache__")
                ) {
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
    let own=regex::Regex::new(r"(?i)DBCache|ItemProbe|hotfixes\(|ItemSparse\.csv|\bItem\.csv|ItemEffect\.csv|ItemXItemEffect\.csv").unwrap();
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

#[test]
fn crafts() {
    with_tools(|py| {
        let game = py.import("game")?;
        let recipes = py.import("recipes")?;
        let tables = PyDict::new(py);
        for (name, table) in [
            (
                "SpellName",
                "ID,Name_lang\n19047,Cured Rugged Hide\n19566,Salt Shaker\n18560,Mooncloth\n17187,Transmute: Arcanite\n20040,Lesser Eternal Essence",
            ),
            (
                "SpellReagents",
                "SpellID,Reagent_0,ReagentCount_0,Reagent_1,ReagentCount_1\n19047,8171,1,15409,1\n19566,8150,1\n18560,14256,2\n17187,12359,1,12363,1",
            ),
            (
                "SpellEffect",
                "SpellID,Effect,EffectItemType,DifficultyID,EffectBasePointsF\n19047,24,15407,0,2\n19566,24,15409,0,\n18560,24,14342,0,1\n17187,24,12360,0,1\n20040,24,16202,0,3",
            ),
            (
                "SpellCooldowns",
                "SpellID,DifficultyID,RecoveryTime,CategoryRecoveryTime\n18560,0,342000000,0\n17187,0,0,169200000\n19566,0,0,255600000",
            ),
            (
                "SpellCategories",
                "SpellID,Category,DifficultyID\n17187,310,0\n19566,791,0",
            ),
            (
                "SpellCategory",
                "ID,Name_lang\n310,Transmute - Alchemy\n791,Item - Salt Shaker\n1951,Enchanting",
            ),
            (
                "SkillLineAbility",
                "Spell,SkillLine,TrivialSkillLineRankLow,TrivialSkillLineRankHigh,AcquireMethod\n19047,165,225,235,0\n18560,197,270,300,0\n17187,171,275,290,0",
            ),
        ] {
            let mut lines = table.lines();
            let header = lines.next().unwrap();
            let rows = lines
                .map(|row| {
                    header
                        .split(',')
                        .zip(row.split(','))
                        .collect::<BTreeMap<_, _>>()
                })
                .collect::<Vec<_>>();
            tables.set_item(name, rows)?;
        }
        let items = PyDict::new(py);
        for (id, name, skill, rank) in [
            (15846, "Salt Shaker", 165, 250),
            (16203, "Greater Eternal Essence", 0, 0),
            (14526, "Pattern: Mooncloth", 197, 230),
            (15407, "Cured Rugged Hide", 0, 0),
            (8171, "Rugged Hide", 0, 0),
            (15409, "Refined Deeprock Salt", 0, 0),
            (14256, "Felcloth", 0, 0),
            (14342, "Mooncloth", 0, 0),
        ] {
            let kw = PyDict::new(py);
            kw.set_item("skill", skill)?;
            kw.set_item("skill_rank", rank)?;
            items.set_item(
                id,
                game.getattr("Item")?.call((id, "live", name), Some(&kw))?,
            )?;
        }
        let effects = [
            (15846, "0,19566,0,0,255600000,791"),
            (16203, "0,20040,-1,-1,500,1951"),
            (14526, "6,18560,0,-1,-1,0"),
        ]
        .map(|(id, row)| {
            (
                id,
                "TriggerType,SpellID,Charges,CoolDownMSec,CategoryCoolDownMSec,SpellCategoryID"
                    .split(',')
                    .zip(row.split(','))
                    .collect::<BTreeMap<_, _>>(),
            )
        });
        let _tables = patch(&game, "db2_table", &tables.getattr("__getitem__")?)?;
        let _items = patch(&game, "items_every", &constant(py, items)?)?;
        let _effects = patch(&game, "item_effects", &constant(py, effects)?)?;
        let _cache = patch(&recipes, "CRAFTS", py.None().bind(py))?;
        let crafts = recipes.call_method0("crafts")?;
        let hide = crafts.get_item("19047")?;
        assert!(hide.get_item("makes")?.eq(vec![("15407", 2)])?);
        assert!(hide.get_item("skill")?.eq("Leatherworking")? && hide.get_item("learn")?.is_none());
        let salt = crafts.get_item("19566")?;
        assert!(
            salt.get_item("makes")?.eq(vec![("15409", 1)])?
                && salt.get_item("reagents")?.eq(vec![("8150", 1)])?
        );
        assert!(
            salt.get_item("used")?.eq("15846")?
                && salt.get_item("skill")?.eq("Leatherworking")?
                && salt.get_item("learn")?.eq(250)?
        );
        assert!(
            salt.get_item("cooldown")?.eq(255600000)?
                && salt.get_item("shared")?.eq("Item - Salt Shaker")?
        );
        let moon = crafts.get_item("18560")?;
        assert!(moon.get_item("cooldown")?.eq(342000000)? && moon.get_item("shared")?.is_none());
        assert!(moon.get_item("learn")?.eq(230)? && moon.get_item("taught")?.eq(vec!["14526"])?);
        let transmute = crafts.get_item("17187")?;
        assert!(
            transmute.get_item("cooldown")?.eq(169200000)?
                && transmute.get_item("shared")?.eq("Transmute - Alchemy")?
        );
        let essence = crafts.get_item("20040")?;
        assert!(
            essence.get_item("reagents")?.eq(vec![("16203", 1.)])?
                && essence.get_item("makes")?.eq(vec![("16202", 3)])?
        );
        for (ms, words) in [(255600000, "71 h"), (500, "0.5 s"), (600000, "10 min")] {
            assert!(game.call_method1("format_duration", (ms,))?.eq(words)?);
        }
        let lines = BTreeMap::from([(19047, vec![165]), (18560, vec![197, 165])]);
        let ix = py
            .import("make_profession_spells")?
            .call_method1("recipe_tables", (&crafts, lines))?
            .get_item(1)?;
        for (k, craft) in crafts.cast::<PyDict>()?.iter() {
            let spell = k.extract::<String>()?.parse::<i32>().unwrap();
            for (side, key) in [("makes", "RecipesMaking"), ("reagents", "RecipesUsing")] {
                for (item, _) in craft.get_item(side)?.extract::<Vec<(String, f64)>>()? {
                    assert!(
                        ix.get_item(key)?
                            .get_item(item.parse::<i32>().unwrap())?
                            .contains(spell)?
                    )
                }
            }
        }
        assert!(
            ix.get_item("RecipesMaking")?
                .get_item(15409)?
                .eq(vec![19566])?
        );
        assert!(
            ix.get_item("RecipesUsing")?
                .get_item(16203)?
                .eq(vec![20040])?
        );
        assert!(ix.get_item("LineRecipes")?.eq(BTreeMap::from([
            (165, vec![19047, 18560]),
            (197, vec![18560])
        ]))?);
        Ok(())
    })
}
