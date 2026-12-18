//! Real stdio clients.
use serde_json::{Value, json};
use std::{fs, io::{BufRead, BufReader, Write}, process::{Command, Stdio}};

fn rpc(mut cmd: Command) -> (std::process::Child, impl FnMut(&str, Value) -> Value + Send) {
    let mut child = cmd.arg("mcp").stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
    let mut input = child.stdin.take().unwrap();
    let mut output = BufReader::new(child.stdout.take().unwrap()).lines();
    let mut id = 0;
    let call = move |method: &str, params: Value| {
        id += 1;
        writeln!(input, "{}", json!({"jsonrpc":"2.0","id":id,"method":method,"params":params})).unwrap();
        let reply: Value = serde_json::from_str(&output.next().unwrap().unwrap()).unwrap();
        assert_eq!(reply["id"], id);
        assert_eq!(reply["jsonrpc"], "2.0");
        assert!(reply["result"].is_object(), "{reply}");
        reply["result"].clone()
    };
    (child, call)
}

fn start(cmd: Command) -> (std::process::Child, impl FnMut(&str, Value) -> Value + Send) {
    let (child, mut request) = rpc(cmd);
    (child, move |name, arguments| request("tools/call", json!({"name":name,"arguments":arguments})))
}

fn annotations(tool: &Value, expected: [bool; 4]) -> Result<(), &'static str> {
    let hints = &tool["annotations"];
    if hints["title"].as_str().is_none_or(|s| s.trim().is_empty()) {
        return Err("title");
    }
    for (key, value) in [
        "readOnlyHint",
        "destructiveHint",
        "idempotentHint",
        "openWorldHint",
    ]
    .into_iter()
    .zip(expected)
    {
        if hints[key].as_bool() != Some(value) {
            return Err(key);
        }
    }
    Ok(())
}

#[test]
fn auctions_cli_without_a_configured_client() {
    let root = std::env::temp_dir().join(format!("wc-auctions-cli-{}", std::process::id()));
    fs::create_dir_all(&root).unwrap();
    for (action, expected) in [("status", "client: none"), ("last", "no client set")] {
        let out = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
            .env("LOCALAPPDATA", &root)
            .env_remove(wow_companion_settings::TOOL)
            .args(["auctions", action])
            .output().unwrap();
        assert!(out.status.success() && String::from_utf8_lossy(&out.stdout).contains(expected), "{out:?}");
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn research_commands_report_missing_context_without_python() {
    let root = std::env::temp_dir().join(format!("wc-research-cli-{}", std::process::id()));
    fs::create_dir_all(root.join("wow-companion")).unwrap();
    let no_character = "no character exported";
    for (args, expected) in [
        (&["market", "board"][..], no_character),
        (&["farm", "10"], no_character),
        (&["farm", "mob", "1"], no_character),
        (&["farm", "sources"], no_character),
        (&["plan", "Alchemy", "50"], no_character),
        (&["journal", "show"], "Specify --of outside a conversation"),
    ] {
        let out = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
            .current_dir(&root)
            .env("LOCALAPPDATA", &root)
            .env_remove("PATH")
            .env_remove(wow_companion_settings::AGENT_SLOT)
            .env_remove(wow_companion_settings::TOOL)
            .args(args)
            .output().unwrap();
        assert!(!out.status.success() && String::from_utf8_lossy(&out.stderr).contains(expected), "{args:?}: {out:?}");
    }
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn a_python_tool_our_rust_runs_cannot_run_the_companion() {
    let out = Command::new(env!("CARGO_BIN_EXE_wow-companion")).env(wow_companion_settings::TOOL, "triage.py").output().unwrap();
    assert!(!out.status.success());
    assert!(String::from_utf8_lossy(&out.stderr).contains("tools/triage.py was run by our Rust"), "{out:?}");
}

#[test]
fn tools_are_discoverable_and_reject_invalid_arguments_without_a_launch() {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    cmd.env_remove("WOW_COMPANION_SLOT").env_remove("WOW_COMPANION_LAUNCH");
    let (mut child, mut request) = rpc(cmd);
    let list = request("tools/list", json!({}));
    let bytes = serde_json::to_vec(&list).unwrap().len();
    assert!(bytes <= 41_264, "tools/list bytes: actual {bytes}, limit 41264, delta {:+}", bytes as isize - 41_264);
    let tools = list["tools"].as_array().unwrap();
    assert_eq!(tools.len(), 18);
    let shot = tools.iter().find(|t| t["name"] == "take_screenshot").unwrap();
    assert!(shot["description"].as_str().unwrap().contains("Looking never becomes acting."));
    let props = &shot["inputSchema"]["properties"];
    assert_eq!(props["crop"]["default"], "full");
    assert_eq!(props["crop"]["enum"], json!(["window","full"]));
    assert_eq!(props["name"]["pattern"], "^[A-Za-z0-9_-]{1,48}$");
    assert_eq!(tools.iter().map(|t| t["name"].as_str().unwrap()).collect::<std::collections::BTreeSet<_>>().len(), 18);
    for tool in tools {
        let name = tool["name"].as_str().unwrap();
        let expected = match name {
            "compendium_lookup" | "compendium_search" | "item_info" | "recipe_lookup" |
            "creature_combat" | "market_query" | "gear_find" | "economy_plan" => [true, false, true, false],
            "harvest_query" | "game_read" => [true, false, true, true],
            "panel_draft" | "chat_draft" | "journal_query" | "pickup_followups" => [false, true, false, false],
            "nav_tool" | "errand_tool" => [false, true, false, true],
            "cvar_tool" => [false, true, true, true],
            "take_screenshot" => [false, false, false, true],
            _ => panic!("unclassified tool {name}"),
        };
        assert!(!tool["description"].as_str().unwrap().trim().is_empty(), "{name}");
        assert_eq!(annotations(tool, expected), Ok(()), "{name}");
        let mut invalid = tool.clone();
        invalid["annotations"]["readOnlyHint"] = json!(expected[0].to_string());
        assert_eq!(annotations(&invalid, expected), Err("readOnlyHint"));
        let mut invalid = tool.clone();
        invalid["annotations"].as_object_mut().unwrap().remove("title");
        assert_eq!(annotations(&invalid, expected), Err("title"));
        let schema = &tool["inputSchema"];
        if name == "panel_draft" {
            let size = serde_json::to_vec(schema).unwrap().len();
            assert!(
                size <= 19_098,
                "panel input bytes: actual {size}, limit 19098, delta {:+}",
                size as isize - 19_098
            );
            assert!(schema["$defs"].get("prominence").is_none());
            assert_eq!(schema["$defs"]["rank"]["enum"], json!(["lead", "aside"]));
            let variants = schema["$defs"]["section"]["anyOf"].as_array().unwrap();
            assert_eq!(variants.len(), 15);
            for variant in variants {
                assert_eq!(variant["properties"]["weight"], json!({"$ref":"#/$defs/rank"}));
            }
            let text_sec = variants.iter().find(|v| v["properties"]["kind"]["enum"][0] == "text").unwrap();
            assert!(text_sec["properties"].get("style").is_none());
        }
        fn check_refs(schema: &Value, v: &Value) {
            match v {
                Value::Array(a) => a.iter().for_each(|v| check_refs(schema,v)),
                Value::Object(o) => {
                    if let Some(reference) = v["$ref"].as_str() {
                        assert!(schema.pointer(reference.strip_prefix('#').unwrap()).is_some(), "{reference}");
                    }
                    o.values().for_each(|v| check_refs(schema,v));
                }
                _ => {}
            }
        }
        check_refs(schema, schema);
        assert_eq!(schema["type"], "object");
        assert_eq!(schema["additionalProperties"], false);
        assert!(schema["properties"].is_object());
        for key in schema["required"].as_array().into_iter().flatten() {
            assert!(schema["properties"][key.as_str().unwrap()].is_object());
        }
    }
    for (name, arguments) in [
        ("take_screenshot",json!({"crop":"desktop"})), ("take_screenshot",json!({"crop":null})),
        ("take_screenshot",json!({"name":"../file"})), ("take_screenshot",json!({"name":""})),
        ("take_screenshot",json!({"name":"x".repeat(49)})), ("take_screenshot",json!({"name":"a;b"})),
        ("take_screenshot",json!({"name":false})), ("take_screenshot",json!({"path":"out.png"})),
        ("item_info",json!({"items":[]})), ("item_info",json!({"items":["bad\0input"]})),
        ("item_info",json!({"mode":"compare","current":[1],"proposed":["--"]})),
        ("item_info",json!({"mode":"pack","items":[1]})),
        ("harvest_query",json!({"action":"quest","query":"--blizzard"})),
        ("harvest_query",json!({"action":"quest","query":4742,"blizzard":"true"})),
        ("harvest_query",json!({"action":"stock","ids":["oops"]})),
        ("recipe_lookup",json!({"mode":"uses","query":null})),
        ("creature_combat",json!({"query":1,"read":true})),
        ("market_query",json!({"mode":"gone","item":"--hours"})),
        ("market_query",json!({"mode":"board","house":"../file"})),
        ("market_query",json!({"mode":"board","top":0})),
        ("gear_find",json!({})),
        ("gear_find",json!({"types":["head"],"house":"bogus"})),
        ("gear_find",json!({"types":[]})),
        ("gear_find",json!({"types":["bogus"]})),
        ("gear_find",json!({"types":["head"],"subtypes":["Mithril"]})),
        ("gear_find",json!({"types":["head"],"min_quality":7})),
        ("gear_find",json!({"types":["head"],"limit":0})),
        ("gear_find",json!({"types":["head"],"offset":-1})),
        ("gear_find",json!({"types":["head"],"sourced":"yes"})),
        ("gear_find",json!({"types":["head"],"unknown":1})),
        // Live profession reads invoke the companion from a shell script.
        ("economy_plan",json!({"mode":"leveling_plan","skill":164,"target":200})),
        ("economy_plan",json!({"mode":"crafts","known":true})),
        ("economy_plan",json!({"mode":"farm","known":true})),
        ("journal_query",json!({"action":"show"})),
        ("journal_query",json!({"action":"show","of":"../other"})),
        ("journal_query",json!({"action":"brief","of":"-bad","subject":"text"})),
    ] {
        let result = request("tools/call",json!({"name":name,"arguments":arguments}));
        assert_eq!(result["isError"],true,"{name} {arguments} {result}");
    }
    for (name,args,why) in [
        ("game_read",json!({"mode":"lua","code":"return RunScript()"}),"RunScript"),
        ("nav_tool",json!({"action":"wat"}),"find, aim, pin, clear"),
        ("errand_tool",json!({"action":"add","text":"x","done":{"bought":{"item":1,"count":0}}}),"add.done.bought.count"),
        ("market_query",json!({"mode":"now"}),"board, dips, gaps, history, gone"),
        ("gear_find",json!({"types":["head"],"sort":"score"}),"ilvl, level, price, dps, armor or a stat"),
        ("gear_find",json!({"types":["head"],"stats":["Charisma"]}),"stats: unknown"),
        ("economy_plan",json!({"mode":"farm","extra":0}),"level, zone, character, band, top, sort"),
    ] {
        let r = request("tools/call",json!({"name":name,"arguments":args}));
        assert_eq!(r["isError"], true);
        assert!(r["content"][0]["text"].as_str().unwrap().contains(why), "{r}");
    }
    assert_eq!(request("ping",json!({})),json!({}));
    drop(request);
    assert!(child.wait().unwrap().success());
}

#[test]
fn screenshot_propagates_capture_failures_without_reading_a_players_screen() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/mcp shots {}", std::process::id()));
    for dir in ["agent","addon/WowCompanion","tools"] {
        fs::create_dir_all(root.join(dir)).unwrap();
    }
    fs::write(root.join("agent/rules.md"), "").unwrap();
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    cmd.env("LOCALAPPDATA", &root).env("WOW_COMPANION_SOURCE_EXE",root.join("wow-companion.exe"));
    let (mut child, mut call) = start(cmd);
    let script = root.join("tools/shot.ps1");
    for (args, why) in [(json!({}),"WoW is not running"), (json!({"crop":"full","name":"x".repeat(48)}),"WoW is minimized")] {
        fs::write(&script, format!("param([string]$OutFile)\nWrite-Output '{why}'\nexit 1")).unwrap();
        let r = call("take_screenshot",args);
        assert_eq!(r["isError"],true,"{r}");
        assert_eq!(r["content"][0]["text"],why);
    }
    fs::write(&script, r#"param([string]$OutFile)
        Add-Type -AssemblyName System.Drawing
        New-Item -ItemType Directory -Force (Split-Path -Parent $OutFile) | Out-Null
        $image = New-Object System.Drawing.Bitmap 4,3
        $image.Save($OutFile, [System.Drawing.Imaging.ImageFormat]::Png)"#).unwrap();
    // a server that was killed left its folder: the next capture removes it
    let servers = root.join("wow-companion/shots/mcp");
    fs::create_dir_all(servers.join("0-0")).unwrap();
    fs::write(servers.join("0-0/left.png"), "").unwrap();
    // what captures left loose before servers had folders goes too; a developer's own file stays
    let shots = root.join("wow-companion/shots");
    fs::write(shots.join("UI_test-1-1797490333000000000.png"), "").unwrap();
    fs::write(shots.join("now.png"), "").unwrap();
    let r = call("take_screenshot",json!({"name":"UI_test-1"}));
    assert_eq!(r["isError"],false,"{r}");
    let path = std::path::Path::new(r["content"][0]["text"].as_str().unwrap());
    assert_eq!(path.parent().unwrap().parent().unwrap(),servers);
    assert!(!servers.join("0-0").exists(), "a dead server's shots are removed");
    assert!(!shots.join("UI_test-1-1797490333000000000.png").exists() && shots.join("now.png").exists());
    assert!(path.file_name().unwrap().to_str().unwrap().starts_with("UI_test-1-"));
    assert_eq!(path.extension().unwrap(),"png");
    assert!(fs::read(path).unwrap().starts_with(b"\x89PNG"));
    drop(call);
    assert!(child.wait().unwrap().success());
    assert!(!path.exists() && !path.parent().unwrap().exists(), "a server's shots end with it");
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn game_tools_read_offline_fixtures_and_share_one_stdio_stream() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/mcp-data-{}", std::process::id()));
    let local = root.join("wow-companion");
    let tables = local.join("gamedata/1.2.3.456");
    let revision = include_str!("../src/items/dbd.rs").split("DBD_COMMIT: &str = \"").nth(1).unwrap().split('"').next().unwrap();
    let dbd = local.join("gamedata/dbd").join(revision);
    for folder in [&tables, &dbd, &local.join("combatlog"), &local.join("market")] {
        fs::create_dir_all(folder).unwrap();
    }
    fs::write(local.join("character.txt"),
        "client 1.2.3 build 456\n== character ==\nname: Fixture\nlevel: 60\nclass: Druid (11)\nfaction: Horde\n").unwrap();
    for name in ["Item", "ItemSparse"] { fs::write(dbd.join(format!("{name}.dbd")), "").unwrap(); }
    fs::write(tables.join("ItemXItemEffect.csv"), "ItemID,ItemEffectID\n6948,1\n").unwrap();
    fs::write(tables.join("ItemEffect.csv"), "ID,TriggerType,SpellID,Charges,CoolDownMSec,CategoryCoolDownMSec,SpellCategoryID\n1,0,124,-1,0,255600000,7\n").unwrap();
    fs::write(tables.join("SpellCategory.csv"), "ID,Name_lang\n7,Test group\n").unwrap();
    fs::write(tables.join("SpellCategories.csv"), "SpellID,Category,DifficultyID\n123,7,0\n").unwrap();
    fs::write(tables.join("SpellCooldowns.csv"), "SpellID,DifficultyID,RecoveryTime,CategoryRecoveryTime\n123,0,342000000,0\n").unwrap();
    fs::write(tables.join("SpellReagents.csv"), "ID\n").unwrap();
    fs::write(tables.join("ItemSparse.csv"),
        "ID,Display_lang,InventoryType,RequiredLevel,ItemLevel,OverallQualityID\n11815,Hand of Justice,12,53,58,3\n6948,Hearthstone,0,0,1,1\n").unwrap();
    fs::write(tables.join("Item.csv"), "ID,ClassID,SubclassID\n11815,4,0\n6948,15,0\n").unwrap();
    fs::write(tables.join("SpellName.csv"), "ID,Name_lang\n123,Test Craft\n124,Test Use\n").unwrap();
    fs::write(tables.join("SkillLineAbility.csv"),
        "SkillLine,Spell,TrivialSkillLineRankLow,TrivialSkillLineRankHigh,AcquireMethod,ClassMask\n164,123,25,50,1,0\n183,9125,0,0,0,0\n").unwrap();
    fs::write(tables.join("SpellEffect.csv"),
        "SpellID,Effect,EffectItemType,DifficultyID,EffectBasePointsF,EffectAura,EffectMiscValue_0,ImplicitTarget_0\n123,24,11815,0,2,0,0,0\n124,24,11815,0,3,0,0,0\n9125,60,0,0,0,0,0,1\n").unwrap();
    // Generic armor (Misc, Cosmetic) is every class's: spell 9125's subclasses 0 and 5.
    fs::write(tables.join("SpellEquippedItems.csv"), "SpellID,EquippedItemClass,EquippedItemSubclass\n9125,4,33\n").unwrap();
    fs::write(tables.join("Profession.csv"), "ID,SkillLineID\n2,164\n").unwrap();
    for (name, header) in [("SpellCastingRequirements", "SpellID,RequiredAreasID"),
        ("SpellShapeshift", "SpellID,ShapeshiftMask_0,ShapeshiftMask_1"), ("SpellAuraRestrictions", "SpellID")] {
        fs::write(tables.join(format!("{name}.csv")), format!("{header}\n")).unwrap();
    }
    // The combat log reader requires its digest block size (src/combatlog.rs BLOCK) and its playerCasts index.
    const BLOCK: usize = 1 << 20;
    fs::write(local.join("combatlog/read.json"), json!({"ownership":"npc","block":BLOCK,"playerCasts":{},"creatures":{
        "101":{"name":"Test Critter","kills":3,"health":{},"sums":[],"spells":{}},
        "102":{"name":"記".repeat(60000),"kills":1,"health":{},"sums":[],"spells":{}}
    }}).to_string()).unwrap();
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs();
    for t in [now-3600, now] {
        fs::write(local.join(format!("market/{t}.lua")), format!(
            r#"WowCompanionMarketDB = {{ ["scans"] = {{ {{ ["id"] = "Horde@{t}", ["taken"] = {t}, ["bands"] = {{}}, ["items"] = {{ [11815] = "1,500,1" }} }} }} }}"#
        )).unwrap();
    }
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    cmd.env("LOCALAPPDATA", &root).env_remove("WC_MARKET_AS_OF").env_remove("WOW_COMPANION_LAUNCH")
        .env_remove("WOW_COMPANION_SLOT").env_remove("WOW_COMPANION_SOURCE_EXE").env_remove("WOW_COMPANION_WATCH_SOURCE");
    cmd.env_remove("PATH");
    let (mut child, mut call) = start(cmd);
    for (name, args, expected) in [
        ("item_info",json!({"items":[11815,"Hearthstone"]}),"11815 Hand of Justice"),
        ("item_info",json!({"mode":"compare","current":[6948],"proposed":["Hand of Justice"]}),"Proposed: 11815"),
        ("recipe_lookup",json!({"mode":"item","query":6948}),"6948 Hearthstone"),
        ("recipe_lookup",json!({"mode":"recipe","query":"Test Craft"}),"123 Test Craft"),
        ("recipe_lookup",json!({"mode":"makes","query":"Hand of Justice"}),"123 Test Craft"),
        ("harvest_query",json!({"action":"quest","ids":[4742,"4743"],"blizzard":true}),"Quest 4743"),
        ("harvest_query",json!({"action":"questgivers","ids":[4742]}),"no journal yet"),
        ("harvest_query",json!({"action":"quest","query":"Seal of Ascension"}),"Quest 4742"),
        ("creature_combat",json!({"query":"Test Critter"}),"3 kills seen"),
        ("market_query",json!({"mode":"board","house":"hORDE","items":[11815],"top":1}),"Hand of Justice"),
        ("gear_find",json!({"types":["trinket"],"on_house":true}),"AH 5s (1 up) | census: shipped-unasked"),
        ("economy_plan",json!({"mode":"crafts","house":"hOrDe","skill":164,"rank":"1-50"}),"123 Test Craft"),
        ("journal_query",json!({"action":"show","of":"mcp_test_empty"}),"Beliefs:"),
    ] {
        let result = call(name,args);
        assert_eq!(result["isError"],false,"{name} {result}");
        assert!(result["content"][0]["text"].as_str().unwrap().contains(expected),"{name} {result}");
    }
    let result = call("recipe_lookup",json!({"mode":"makes","query":11815}));
    let text = result["content"][0]["text"].as_str().unwrap();
    for term in ["makes: 2 x 11815", "cooldown: 342000 s", "makes: 3 x 11815",
                 "reagent: 6948 Hearthstone x1", "cooldown: 255600 s, shared by Test group"] {
        assert!(text.contains(term), "missing {term} in {text}");
    }
    let quest = call("harvest_query",json!({"action":"quest","query":"Seal of Ascension","blizzard":true}));
    let text = quest["content"][0]["text"].as_str().unwrap();
    assert!(text.contains("Quest 4742") && text.contains("Blizzard quest requirements unavailable without API settings"), "{quest}");
    let large = call("creature_combat",json!({"query":102}));
    let text = large["content"][0]["text"].as_str().unwrap();
    assert!(text.len() <= 65536 && text.ends_with("\n[truncated]") && !text.contains('�'));
    let missing = call("creature_combat",json!({"query":"Absent"}));
    assert_eq!(missing["isError"],true);
    assert!(missing["content"][0]["text"].as_str().unwrap().contains("no creature"));
    assert!(!fs::read_dir(&local).unwrap().flatten().any(|e| e.path().extension().is_some_and(|ext| ext == "tsv")));
    drop(call);
    assert!(child.wait().unwrap().success());
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn journal_writes_stay_in_the_test_install_and_show_only_previews_scores() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/mcp-journal-{}", std::process::id()));
    for dir in ["agent","addon/WowCompanion","tools","player","wow-companion/market"] {
        fs::create_dir_all(root.join(dir)).unwrap();
    }
    fs::write(root.join("agent/rules.md"), "").unwrap();
    fs::write(root.join("wow-companion/character.txt"), "faction: Horde").unwrap();
    fs::write(root.join("wow-companion/market/5000.lua"),
        r#"WowCompanionMarketDB = { ["scans"] = { { ["id"] = "Horde@5000", ["taken"] = 5000, ["bands"] = {}, ["items"] = { [42] = "1,500,1" } } } }"#).unwrap();
    let command = |time: &str| {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("WOW_COMPANION_SOURCE_EXE",root.join("wow-companion.exe"))
            .env("WOW_COMPANION_SLOT","").env("LOCALAPPDATA",&root).env("WC_MARKET_AS_OF",time)
            .env("WOW_COMPANION_ROUND","turn fixture").env_remove("WOW_COMPANION_LAUNCH");
        cmd
    };
    let (mut child, mut call) = start(command("1000"));
    for args in [
        json!({"action":"belief","subject":"Supply","alt":["low=0.7","high=0.3"],"evidence":["one","--why"]}),
        json!({"action":"predict","subject":"B1","claim":"listed 42 >= 1","hours":1,"p":0.75}),
        json!({"action":"brief","subject":"- Today’s \"notes\" & details"}),
    ] {
        let r = call("journal_query",args);
        assert_eq!(r["isError"],false,"{r}");
    }
    drop(call);
    assert!(child.wait().unwrap().success());
    let path = root.join("player/journal-main.json");
    let before = fs::read(&path).unwrap();
    let saved: Value = serde_json::from_slice(&before).unwrap();
    assert_eq!(saved["predictions"]["P1"]["author"],"turn fixture");
    assert_eq!(saved["brief"]["text"],"- Today’s \"notes\" & details");
    let (mut child, mut call) = start(command("5000"));
    let evidence = call("journal_query",json!({"action":"evidence","subject":"B1"}));
    assert!(evidence["content"][0]["text"].as_str().unwrap().contains("evidence 2: --why"),"{evidence}");
    let r = call("journal_query",json!({"action":"show"}));
    assert!(r["content"][0]["text"].as_str().unwrap().contains("Brier"),"{r}");
    assert_eq!(fs::read(&path).unwrap(),before);
    assert_eq!(call("journal_query",json!({"action":"resolve"}))["isError"],false);
    let saved: Value = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
    assert_eq!(saved["predictions"]["P1"]["outcome"],true);

    let writers: Vec<_> = (0..4).map(|i| {
        let (mut writer, mut ask) = start(command("5000"));
        std::thread::spawn(move || {
            let reply = ask("journal_query", json!({"action":"question","of":"money","subject":format!("q{i}")}));
            drop(ask);
            assert!(writer.wait().unwrap().success());
            assert_eq!(reply["isError"],false,"{reply}");
        })
    }).collect();
    for writer in writers { writer.join().unwrap(); }
    let money: Value = serde_json::from_slice(&fs::read(root.join("player/journal-money.json")).unwrap()).unwrap();
    assert_eq!(money["questions"].as_object().unwrap().len(), 4);
    assert_eq!(money["next"]["Q"], 5);
    drop(call);
    assert!(child.wait().unwrap().success());
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn named_journal_predictions_item_only_recipes_snapshot_refusal_and_locale_guard() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/mcp-fix2-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let local = root.join("wow-companion");
    let tables = local.join("gamedata/1.2.3.456");
    let revision = include_str!("../src/items/dbd.rs").split("DBD_COMMIT: &str = \"").nth(1).unwrap().split('"').next().unwrap();
    let dbd = local.join("gamedata/dbd").join(revision);
    for folder in [&tables, &dbd, &local.join("market"), &root.join("agent"), &root.join("addon/WowCompanion"), &root.join("tools"), &root.join("player")] {
        fs::create_dir_all(folder).unwrap();
    }
    fs::write(root.join("agent/rules.md"), "").unwrap();
    fs::write(local.join("character.txt"), "client 1.2.3 build 456\nfaction: Horde\n").unwrap();
    for name in ["Item", "ItemSparse"] { fs::write(dbd.join(format!("{name}.dbd")), "").unwrap(); }
    // Deliberately OMIT SpellReagents.csv, SpellEffect.csv, SkillLineAbility.csv to prove
    // `recipe_lookup` mode="item" does not depend on craft-only CSVs!
    for name in ["Item", "ItemXItemEffect", "ItemEffect"] {
        fs::write(tables.join(format!("{name}.csv")), "ID\n").unwrap();
    }
    fs::write(tables.join("ItemSparse.csv"), "ID,Display_lang\n11815,Hand of Justice\n6948,Hearthstone\n").unwrap();
    fs::write(tables.join("SpellName.csv"), "ID,Name_lang\n123,Test Craft\n").unwrap();
    fs::write(
        local.join("market/5000.lua"),
        r#"WowCompanionMarketDB = { ["scans"] = { { ["id"] = "Horde@5000", ["taken"] = 5000, ["bands"] = {}, ["items"] = { [11815] = "2,500,1" } } } }"#,
    ).unwrap();

    // 1. Real `wow-companion items snapshot` (ensure_snapshot) MUST refuse to publish an unvalidated
    // generation (no local CASC install in isolated LOCALAPPDATA) and leave no `.py.json`.
    let snap_out = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
        .args(["items", "snapshot"])
        .env("LOCALAPPDATA", &root)
        .output()
        .unwrap();
    assert!(!snap_out.status.success(), "unvalidated ensure_snapshot must fail: {snap_out:?}");
    let items_dir = local.join("items");
    assert!(
        !items_dir.exists() || fs::read_dir(&items_dir).unwrap().flatten().count() == 0,
        "unvalidated ensure_snapshot must not publish any snapshot file"
    );

    // 2. Real `wow-companion items table-path` MUST reject locale traversal even with synthetic ItemSparse.csv.
    let loc_out = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
        .args(["items", "table-path", "SpellName", "--locale", "../1.2.3.456/ItemSparse", "--build", "1.2.3.456"])
        .env("LOCALAPPDATA", &root)
        .output()
        .unwrap();
    assert!(!loc_out.status.success(), "locale traversal must be rejected: {loc_out:?}");

    // 3. `recipe_lookup` mode="item" succeeds without SpellReagents.csv.
    let mut main_cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    main_cmd
        .env("LOCALAPPDATA", &root)
        .env_remove("WC_MARKET_AS_OF")
        .env_remove("WOW_COMPANION_LAUNCH")
        .env_remove("WOW_COMPANION_SLOT")
        .env_remove("WOW_COMPANION_SOURCE_EXE")
        .env_remove("WOW_COMPANION_WATCH_SOURCE");
    let (mut child, mut call) = start(main_cmd);
    let rec = call("recipe_lookup", json!({"mode":"item","query":6948}));
    assert_eq!(rec["isError"], false, "recipe item lookup failed without SpellReagents.csv: {rec}");
    assert!(rec["content"][0]["text"].as_str().unwrap().contains("6948 Hearthstone"), "{rec}");
    drop(call);
    assert!(child.wait().unwrap().success());

    // 4. Named journal predictions:
    // (a) `predict` resolves the item ID once and stores `"item": 11815` alongside `"claim"`.
    // (b) Pre-existing persisted named prediction (dict keyed by "P99", no `"item"` field) scores on `resolve`.
    let jcmd = |time: &str| {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("WOW_COMPANION_SOURCE_EXE", root.join("wow-companion.exe"))
            .env("WOW_COMPANION_SLOT", "")
            .env("LOCALAPPDATA", &root)
            .env("WC_MARKET_AS_OF", time)
            .env_remove("WOW_COMPANION_LAUNCH");
        cmd
    };
    let (mut child, mut call) = start(jcmd("1000"));
    assert_eq!(call("journal_query", json!({"action":"belief","subject":"HOJ","alt":["yes=0.5","no=0.5"]}))["isError"], false);
    let pred = call("journal_query", json!({"action":"predict","subject":"B1","claim":"listed \"Hand of Justice\" >= 1","hours":1,"p":0.8}));
    assert_eq!(pred["isError"], false, "{pred}");
    drop(call);
    assert!(child.wait().unwrap().success());

    let jpath = root.join("player/journal-main.json");
    let doc: Value = serde_json::from_slice(&fs::read(&jpath).unwrap()).unwrap();
    assert_eq!(doc["predictions"]["P1"]["item"], 11815, "predict must store resolved item ID: {doc}");

    // Stored IDs settle even if the item census becomes unreadable.
    let client = root.join("client/_forever_");
    let addons = client.join("Interface/AddOns");
    let adb = client.join("Cache/ADB/enUS");
    fs::create_dir_all(&addons).unwrap();
    fs::create_dir_all(&adb).unwrap();
    let mut bad_hf = vec![0u8; 44 + 32 + 10];
    bad_hf[0..4].copy_from_slice(b"XFTH");
    bad_hf[8..12].copy_from_slice(&456u32.to_le_bytes());
    bad_hf[44..48].copy_from_slice(b"XFTH");
    bad_hf[44 + 16..44 + 20].copy_from_slice(&0x919B_E54Eu32.to_le_bytes());
    bad_hf[44 + 20..44 + 24].copy_from_slice(&11815u32.to_le_bytes());
    bad_hf[44 + 24..44 + 28].copy_from_slice(&100u32.to_le_bytes());
    bad_hf[44 + 28] = 1;
    fs::write(adb.join("DBCache.bin"), &bad_hf).unwrap();
    fs::write(
        local.join("settings.toml"),
        format!("addons = \"{}\"\n", addons.to_string_lossy().replace('\\', "\\\\")),
    ).unwrap();
    fs::write(tables.join("ItemSparse.csv"), "ID,Display_lang\n6948,Hearthstone\n").unwrap();

    let (mut child, mut call) = start(jcmd("5000"));
    let resolved_p1 = call("journal_query", json!({"action":"resolve"}));
    assert_eq!(resolved_p1["isError"], false, "stored-ID prediction resolve failed without snapshot: {resolved_p1}");
    drop(call);
    assert!(child.wait().unwrap().success());
    let mut after_p1: Value = serde_json::from_slice(&fs::read(&jpath).unwrap()).unwrap();
    assert_eq!(after_p1["predictions"]["P1"]["outcome"], true);

    // A claim without a stored ID needs a name lookup.
    fs::remove_file(local.join("settings.toml")).unwrap();
    fs::write(tables.join("ItemSparse.csv"), "ID,Display_lang\n11815,Hand of Justice\n6948,Hearthstone\n").unwrap();
    after_p1["predictions"]["P99"] = json!({
        "belief": "B1",
        "claim": "listed \"Hand of Justice\" >= 1",
        "p": 0.7,
        "made": 1000,
        "by": 4600,
        "why": "legacy named prediction"
    });
    fs::write(&jpath, serde_json::to_vec_pretty(&after_p1).unwrap()).unwrap();

    let (mut child, mut call) = start(jcmd("5000"));
    let resolved_p99 = call("journal_query", json!({"action":"resolve"}));
    assert_eq!(resolved_p99["isError"], false, "legacy named prediction resolve failed: {resolved_p99}");
    drop(call);
    assert!(child.wait().unwrap().success());

    let final_doc: Value = serde_json::from_slice(&fs::read(&jpath).unwrap()).unwrap();
    assert_eq!(final_doc["predictions"]["P1"]["outcome"], true);
    assert_eq!(final_doc["predictions"]["P99"]["outcome"], true);
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn corrupt_hotfix_and_malformed_casc_reject_cli_and_mcp() {
    let root = std::env::temp_dir().join(format!("wc-mcp-reject-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let local = root.join("wow-companion");
    let tables = local.join("gamedata/1.2.3.456");
    let revision = include_str!("../src/items/dbd.rs").split("DBD_COMMIT: &str = \"").nth(1).unwrap().split('"').next().unwrap();
    let dbd = local.join("gamedata/dbd").join(revision);
    let client = root.join("client/_forever_");
    let addons = client.join("Interface/AddOns");
    let adb = client.join("Cache/ADB/enUS");
    let casc_data = root.join("client/Data");
    let casc_dfolder = casc_data.join("data");
    let casc_cfg = casc_data.join("config/aa/bb");
    for d in [&tables, &dbd, &addons, &adb, &casc_dfolder, &casc_cfg] {
        fs::create_dir_all(d).unwrap();
    }
    fs::write(
        local.join("settings.toml"),
        format!("addons = \"{}\"\n", addons.to_string_lossy().replace('\\', "\\\\")),
    ).unwrap();
    fs::write(local.join("character.txt"), "client 1.2.3 build 456\nfaction: Horde\n").unwrap();
    for name in ["Item", "ItemSparse"] {
        fs::write(dbd.join(format!("{name}.dbd")), "").unwrap();
    }
    for name in ["Item", "ItemXItemEffect", "ItemEffect"] {
        fs::write(tables.join(format!("{name}.csv")), "ID\n").unwrap();
    }
    fs::write(tables.join("ItemSparse.csv"), "ID,Display_lang\n6948,Hearthstone\n").unwrap();
    fs::write(tables.join("SpellName.csv"), "ID,Name_lang\n123,Test Craft\n").unwrap();

    // A. Corrupt matching-build DBCache.bin (build 456, record declares 100 bytes with only 10 present).
    let mut trunc_hf = vec![0u8; 44 + 32 + 10];
    trunc_hf[0..4].copy_from_slice(b"XFTH");
    trunc_hf[8..12].copy_from_slice(&456u32.to_le_bytes());
    trunc_hf[44..48].copy_from_slice(b"XFTH");
    trunc_hf[44 + 16..44 + 20].copy_from_slice(&0x919B_E54Eu32.to_le_bytes()); // ItemSparse hash
    trunc_hf[44 + 20..44 + 24].copy_from_slice(&6948u32.to_le_bytes());
    trunc_hf[44 + 24..44 + 28].copy_from_slice(&100u32.to_le_bytes()); // declares 100 bytes
    trunc_hf[44 + 28] = 1; // SERVED
    fs::write(adb.join("DBCache.bin"), &trunc_hf).unwrap();

    let items_dir = local.join("items");
    let snap_hf = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
        .args(["items", "snapshot"])
        .env("LOCALAPPDATA", &root)
        .output()
        .unwrap();
    assert!(!snap_hf.status.success(), "corrupt DBCache.bin must fail CLI items snapshot: {snap_hf:?}");
    assert!(!items_dir.exists() || fs::read_dir(&items_dir).unwrap().flatten().count() == 0);

    let mcp_cmd = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("LOCALAPPDATA", &root)
            .env_remove("WC_MARKET_AS_OF")
            .env_remove("WOW_COMPANION_LAUNCH")
            .env_remove("WOW_COMPANION_SLOT")
            .env_remove("WOW_COMPANION_SOURCE_EXE")
            .env_remove("WOW_COMPANION_WATCH_SOURCE");
        cmd
    };
    let reject = |source: &str| {
        let (mut child, mut call) = start(mcp_cmd());
        for (tool, args) in [
            ("item_info", json!({"items":[6948]})),
            ("item_info", json!({"mode":"compare","current":[6948],"proposed":[6948]})),
            ("recipe_lookup", json!({"mode":"item","query":6948})),
        ] {
            let reply = call(tool, args);
            assert_eq!(reply["isError"], true, "{tool}: {reply}");
            assert!(reply["content"][0]["text"].as_str().unwrap().contains(source), "{tool}: {reply}");
        }
        drop(call);
        assert!(child.wait().unwrap().success());
        assert!(!items_dir.exists() || fs::read_dir(&items_dir).unwrap().next().is_none());
    };
    reject("DBCache");

    // B. Remove corrupt DBCache.bin and install all 14 malformed CASC tables (204-byte WDC5 headers,
    // each declaring rec_cnt = 1 with sec_cnt = 0) in a real synthetic CASC archive.
    fs::remove_file(adb.join("DBCache.bin")).unwrap();
    fs::write(
        root.join("client/.build.info"),
        "Active!DEC:1|Product!STRING:0|Version!STRING:0|Build Key!HEX:16\n1|wowf|1.2.3.456|aabbccdd\n",
    ).unwrap();
    let all14: &[(u32, u32)] = &[
        (1284818, 0xB191_1544),
        (1283021, 0xB94A_5807),
        (1283022, 0x029D_50FE),
        (1277741, 0xFFBB_8DC2),
        (1277743, 0xE0A6_BB08),
        (1277739, 0xF297_2767),
        (1277738, 0xD8C5_FD43),
        (1277742, 0x80A1_A0FA),
        (6156256, 0x30E3_2F7A),
        (6156258, 0xC2C8_66AF),
        (6156257, 0x72FD_7ADB),
        (1310245, 0x5D8C_EFA6),
        (1343609, 0x8E74_1A98),
        (1314689, 0x8645_BB79),
    ];
    let wrap_blte_n = |payload: &[u8]| -> Vec<u8> {
        let mut out = Vec::with_capacity(30 + 9 + payload.len());
        out.extend_from_slice(&[0u8; 30]);
        out.extend_from_slice(b"BLTE");
        out.extend_from_slice(&0u32.to_be_bytes());
        out.push(b'N');
        out.extend_from_slice(payload);
        out
    };
    let mut sorted_tables: Vec<(u32, u32)> = all14.to_vec();
    sorted_tables.sort_by_key(|&(fdid, _)| fdid);
    let root_ckey = [0x01u8; 16];
    let root_ekey = [0x81u8; 16];
    let enc_ekey = [0x80u8; 16];
    let mut table_entries: Vec<(u32, [u8; 16], [u8; 16], Vec<u8>)> = Vec::new();
    for (idx, &(fdid, thash)) in sorted_tables.iter().enumerate() {
        let mut ck = [0x10u8; 16];
        ck[15] = idx as u8;
        let mut ek = [0x90u8; 16];
        ek[8] = idx as u8;
        let mut wdc = vec![0u8; 204];
        wdc[0..4].copy_from_slice(b"WDC5");
        wdc[136..140].copy_from_slice(&1u32.to_le_bytes()); // rec_cnt = 1, sec_cnt = 0
        wdc[152..156].copy_from_slice(&thash.to_le_bytes());
        table_entries.push((fdid, ck, ek, wdc));
    }
    let mut root_buf = Vec::new();
    root_buf.extend_from_slice(b"TSFM");
    root_buf.extend_from_slice(&100u32.to_le_bytes());
    root_buf.extend_from_slice(&0u32.to_le_bytes());
    root_buf.extend_from_slice(&(table_entries.len() as u32).to_le_bytes());
    root_buf.extend_from_slice(&0x1000_0000u32.to_le_bytes());
    root_buf.extend_from_slice(&0x2u32.to_le_bytes());
    let mut prev = -1i64;
    for &(fdid, _, _, _) in &table_entries {
        let delta = (i64::from(fdid) - prev - 1) as i32;
        root_buf.extend_from_slice(&delta.to_le_bytes());
        prev = i64::from(fdid);
    }
    for &(_, ck, _, _) in &table_entries {
        root_buf.extend_from_slice(&ck);
    }
    let mut enc_buf = Vec::new();
    enc_buf.extend_from_slice(b"EN");
    enc_buf.push(1);
    enc_buf.push(16);
    enc_buf.push(16);
    enc_buf.extend_from_slice(&1u16.to_be_bytes());
    enc_buf.extend_from_slice(&1u16.to_be_bytes());
    enc_buf.extend_from_slice(&1u32.to_be_bytes());
    enc_buf.extend_from_slice(&0u32.to_be_bytes());
    enc_buf.push(0);
    enc_buf.extend_from_slice(&0u32.to_be_bytes());
    enc_buf.extend_from_slice(&root_ckey);
    enc_buf.extend_from_slice(&[0u8; 16]);
    let mut page = vec![0u8; 1024];
    let mut po = 0usize;
    page[po] = 1;
    page[po + 6..po + 22].copy_from_slice(&root_ckey);
    page[po + 22..po + 38].copy_from_slice(&root_ekey);
    po += 38;
    for &(_, ck, ek, _) in &table_entries {
        page[po] = 1;
        page[po + 6..po + 22].copy_from_slice(&ck);
        page[po + 22..po + 38].copy_from_slice(&ek);
        po += 38;
    }
    enc_buf.extend_from_slice(&page);

    let mut arc = Vec::new();
    let mut idx_entries: Vec<([u8; 9], u64, u32)> = Vec::new();
    let mut push_blob = |ek: &[u8; 16], payload: &[u8]| {
        let off = arc.len() as u64;
        let entry = wrap_blte_n(payload);
        let sz = entry.len() as u32;
        arc.extend_from_slice(&entry);
        idx_entries.push((ek[0..9].try_into().unwrap(), off, sz));
    };
    push_blob(&enc_ekey, &enc_buf);
    push_blob(&root_ekey, &root_buf);
    for (_, _, ek, wdc) in &table_entries {
        push_blob(ek, wdc);
    }
    fs::write(casc_dfolder.join("data.000"), &arc).unwrap();
    let mut idx = vec![0u8; 24];
    let head = 8u32;
    idx[0..4].copy_from_slice(&head.to_le_bytes());
    idx[15] = 30;
    let start_off = (8 + head as usize + 15) / 16 * 16;
    idx.resize(start_off + 8 + idx_entries.len() * 18, 0);
    idx[start_off..start_off + 4].copy_from_slice(&((idx_entries.len() * 18) as u32).to_le_bytes());
    for (i, (k9, off, sz)) in idx_entries.iter().enumerate() {
        let p = start_off + 8 + i * 18;
        idx[p..p + 9].copy_from_slice(k9);
        idx[p + 9] = ((off >> 32) & 0xFF) as u8;
        idx[p + 10..p + 14].copy_from_slice(&(*off as u32).to_be_bytes());
        idx[p + 14..p + 18].copy_from_slice(&sz.to_le_bytes());
    }
    fs::write(casc_dfolder.join("0000000001.idx"), &idx).unwrap();
    let hex = |b: &[u8]| b.iter().map(|x| format!("{x:02x}")).collect::<String>();
    fs::write(
        casc_cfg.join("aabbccdd"),
        format!("encoding = {} {}\nroot = {}\n", hex(&[0u8; 16]), hex(&enc_ekey), hex(&root_ckey)),
    ).unwrap();

    let snap_casc = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
        .args(["items", "snapshot"])
        .env("LOCALAPPDATA", &root)
        .output()
        .unwrap();
    assert!(!snap_casc.status.success(), "14 malformed CASC tables must fail CLI items snapshot: {snap_casc:?}");
    assert!(!items_dir.exists() || fs::read_dir(&items_dir).unwrap().flatten().count() == 0);

    reject("CASC");
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn harvest_compare_respawns_and_build_switch() {
    let root = std::env::temp_dir().join(format!("wc-mcp-harvest-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    let local = root.join("wow-companion");
    let client = root.join("client/_forever_");
    let addons = client.join("Interface/AddOns");
    let sv = client.join("WTF/Account/TEST/SavedVariables");
    let g1 = local.join("gamedata/1.2.3.456");
    let g2 = local.join("gamedata/1.2.3.457");
    for d in [&addons, &sv, &g1, &g2] {
        fs::create_dir_all(d).unwrap();
    }
    fs::write(
        local.join("settings.toml"),
        format!("addons = \"{}\"\n", addons.to_string_lossy().replace('\\', "\\\\")),
    ).unwrap();
    fs::write(local.join("character.txt"), "client 1.2.3 build 456\nfaction: Horde\n").unwrap();
    // Synthetic Harvest journal (valid closed chunk + manifest digest) with 1 kill on map 1411
    // at (500,500) and a live nameplate sighting at (540,500).
    let harvest_digest = |data: &[u8], mut root: u64| -> u64 {
        for &b in data {
            root = (root * 65599 + u64::from(b)) % 4_294_967_291;
        }
        root
    };
    let chunk1 = "0 session install=test schema=32 time=1700000000 character=fixture\n\
10 kill 1 999 0 1411 500 500 0 0\n\
70 unit plate 999 10 normal 2 1411 540 500 0 0 0 0 0 0 0 - 0 0 - - - 0 0 0 -\n\
70 done 1 4903 -\n\
70 offer n9077 detail 0 4941/offer\n\
70 log 4941/held/-\n\
71 count";
    let chunk_digest = harvest_digest(chunk1.as_bytes(), 1);
    let link = format!("1:{}:{chunk_digest};", chunk1.len());
    let root_digest = harvest_digest(link.as_bytes(), 1);
    let chunk1_lua = chunk1.replace('\n', "\\n");
    fs::write(
        sv.join("Harvest.lua"),
        format!(
            "HarvestDB = {{\n\
    [\"install\"] = \"test\",\n\
    [\"schema\"] = 32,\n\
    [\"seq\"] = 1,\n\
    [\"on\"] = true,\n\
    [\"manifest\"] = {{\n\
        [\"install\"] = \"test\",\n\
        [\"generation\"] = \"gen1\",\n\
        [\"cut\"] = 1,\n\
        [\"bytes\"] = {},\n\
        [\"root\"] = {root_digest},\n\
        [\"roots\"] = {{ [1] = {root_digest} }},\n\
    }},\n\
    [\"chunks\"] = {{ [1] = \"{chunk1_lua}\" }},\n\
}}\n",
            chunk1.len()
        ),
    ).unwrap();

    let command = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("LOCALAPPDATA", &root).env_remove("PATH")
            .env_remove("WC_MARKET_AS_OF")
            .env_remove("WOW_COMPANION_LAUNCH")
            .env_remove("WOW_COMPANION_SLOT")
            .env_remove("WOW_COMPANION_SOURCE_EXE")
            .env_remove("WOW_COMPANION_WATCH_SOURCE");
        cmd
    };
    let snapshot = command().args(["harvest", "snapshot"]).output().unwrap();
    assert!(snapshot.status.success(), "{snapshot:?}");
    let exported = serde_json::Deserializer::from_slice(&snapshot.stdout).into_iter::<Value>()
        .collect::<Result<Vec<_>, _>>().unwrap();
    assert_eq!(exported.len(), 2);
    assert_eq!(exported[0]["root"], root_digest);
    assert_eq!(exported[1], json!([1, [
        {"dt":0,"kind":"session","install":"test","schema":32,"time":1700000000,"character":"fixture","at":1700000000},
        {"dt":10,"kind":"kill","k":1,"npc":999,"group":0,"map":1411,"x":500,"y":500,"late":false,"ms":0,"at":1700000010},
        {"dt":70,"kind":"unit","via":"plate","npc":999,"level":10,"class":"normal","reaction":2,"map":1411,
         "x":540,"y":500,"dead":false,"attack":false,"near":0,"tap":false,"them":0,"sex":0,"pvp":false,
         "uclass":null,"behind":false,"drunk":0,"ctype":null,"related":null,"quests":[],"combat":false,
         "target":false,"threat":0,"life":null,"at":1700000070},
        {"dt":70,"kind":"done","base":true,"add":[4903],"drop":[],"at":1700000070},
        {"dt":70,"kind":"offer","src":"npc","id":9077,"window":"detail","hid":0,"rows":[{"quest":4941,"state":"offer"}],"at":1700000070},
        {"dt":70,"kind":"log","rows":[{"quest":4941,"state":"held","objectives":[]}],"at":1700000070},
        {"dt":71,"kind":"count","at":1700000071}
    ]]));
    let (mut child, mut call) = start(command());

    let quest = call("harvest_query", json!({"action":"quest","query":"Eitrigg's Wisdom"}));
    let answer = quest["content"][0]["text"].as_str().unwrap();
    for evidence in ["Eitrigg's Wisdom", "[4903]", "successor 4974", "fixture log", "held", "detail npc 9077 offer"] {
        assert!(answer.contains(evidence), "missing {evidence} in {answer}");
    }

    // 1. `compare` MUST NOT require UiMapAssignment.csv and succeeds even when the table is absent.
    let cmp = call("harvest_query", json!({"action":"compare"}));
    assert_eq!(cmp["isError"], false, "harvest compare must succeed without UiMapAssignment.csv: {cmp}");

    // 2. Supply UiMapAssignment.csv for build 1.2.3.456 (map 1411 width = 1000 yd -> delta 40 = 40 yd).
    // `respawns` MUST prepare UiMapAssignment and report 40 yd without Python calling Rust.
    fs::write(
        g1.join("UiMapAssignment.csv"),
        "ID,UiMapID,UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_2,Region_3,Region_4,Region_5\n1,1411,0,0,1,1,0,0,0,1000,1000,0\n",
    ).unwrap();
    let r1 = call("harvest_query", json!({"action":"respawns"}));
    assert_eq!(r1["isError"], false, "harvest respawns failed: {r1}");
    let t1 = r1["content"][0]["text"].as_str().unwrap();
    assert!(t1.contains("40 yd"), "expected 40 yd for build 1.2.3.456, got: {t1}");

    // The running server must use the new build's 2000-yard map.
    fs::write(local.join("character.txt"), "client 1.2.3 build 457\nfaction: Horde\n").unwrap();
    fs::write(
        g2.join("UiMapAssignment.csv"),
        "ID,UiMapID,UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_2,Region_3,Region_4,Region_5\n1,1411,0,0,1,1,0,0,0,2000,2000,0\n",
    ).unwrap();
    let r2 = call("harvest_query", json!({"action":"respawns"}));
    assert_eq!(r2["isError"], false, "harvest respawns after build switch failed: {r2}");
    let t2 = r2["content"][0]["text"].as_str().unwrap();
    assert!(t2.contains("80 yd"), "Harvest kept stale build instead of switching to 1.2.3.457: {t2}");

    let other = client.join("WTF/Account/OTHER/SavedVariables");
    fs::create_dir_all(&other).unwrap();
    fs::hard_link(sv.join("Harvest.lua"), other.join("Harvest.lua")).unwrap();
    let tied = call("harvest_query", json!({"action":"compare"}));
    assert_eq!(tied["isError"], true, "{tied}");
    assert!(tied["content"][0]["text"].as_str().unwrap().contains("ambiguous account"), "{tied}");

    drop(call);
    assert!(child.wait().unwrap().success());
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn bundled_records_need_no_launch() {
    let mut command = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    for key in ["WOW_COMPANION_SLOT", "WOW_COMPANION_LAUNCH", "WOW_COMPANION_SOURCE_EXE", "WOW_COMPANION_WATCH_SOURCE"] {
        command.env_remove(key);
    }
    let (mut child, mut call) = start(command);
    assert_eq!(call("chat_draft",json!({"text":"no launch"}))["isError"],true);
    let mut read = |name: &str, args: Value| -> Value {
        let response = call(name,args);
        assert_eq!(response["isError"],false,"{response}");
        serde_json::from_str(response["content"][0]["text"].as_str().unwrap()).unwrap()
    };
    for id in [4742,4743,7848] {
        let q = read("compendium_lookup",json!({"kind":"quest","id":id}));
        let b = &q["baseline_unverified"];
        let npc = if id == 7848 {14387} else {10299};
        assert_eq!(b["source"], "QuestieDB-Forever v1.1.14");
        assert_eq!(b["givers"][0]["id"], npc);
        assert_eq!(b["enders"][0]["id"], npc);
        assert!(b["givers"][0]["name"].is_string());
        if id == 7848 {
            assert_eq!(q["name_tier"],"baseline_unverified");
            assert_eq!(b["objectives"][0]["name"],"Core Fragment");
        } else {
            assert_eq!(q["name_tier"],"forever_crowd");
            let crowd = &q["forever_crowd"];
            let name = if id == 4742 { "Highlord Omokk" } else { "Emberstrife" };
            assert!(crowd["instructions"].as_str().unwrap().contains(name));
            assert!(crowd["description"].is_string());
            assert_eq!(crowd["minLevel"], 57);
            assert_eq!(crowd["objectives"][0]["amount"], 1);
            let link = if id==4742 {"next"} else {"pre"};
            assert!(!q["forever_crowd"][link].is_null());
            assert!(b[link].is_null() && b["objectives"].is_null());
        }
    }
    let npc = read("compendium_lookup",json!({"kind":"npc","id":10296}));
    assert_eq!(npc["name"],"Vaelan");
    assert_eq!(npc["baseline_unverified"]["instances"][0]["area"],1583);
    assert!(npc["baseline_unverified"]["spawns"].is_null());
    let mixed = read("compendium_lookup",json!({"kind":"npc","id":12792}));
    assert!(mixed["forever_crowd"]["spawns"].is_array());
    assert_eq!(mixed["baseline_unverified"]["instances"][0]["area"],2917);
    assert_eq!(mixed["location_kinds"]["baseline_unverified"]["instances"],"instance");
    assert_eq!(mixed["location_kinds"]["forever_crowd"]["deaths"],"area");
    assert!(mixed["coverage"].as_str().unwrap().contains("Bundled"));
    let runner = read("compendium_lookup",json!({"kind":"npc","id":205}));
    assert!(runner["baseline_unverified"]["spawns"].is_array(),"{runner}");
    let item = read("compendium_lookup",json!({"kind":"item","id":11815}));
    assert_eq!(item["name"],"Hand of Justice");
    let boss = &item["baseline_unverified"]["npcDrops"][0];
    assert_eq!(boss["id"],9019);
    assert_eq!(boss["name"],"Emperor Dagran Thaurissan");
    let axe = read("compendium_lookup", json!({"kind":"item","id":11816}));
    let source = &axe["forever_crowd"]["npcDrops"][0];
    assert_eq!(source["id"], 9033);
    assert_eq!(source["counts"], json!([{"key":"npc:9033|group","drops":3,"windows":5}]));

    let quest = read("compendium_lookup", json!({"kind":"quest","id":8467}));
    let payouts = &quest["forever_crowd"]["payouts"];
    assert_eq!(payouts["build"], "1.60.1.71139");
    for (i, standing) in [-2785, -2765].into_iter().enumerate() {
        let obs = &payouts["obs"][i];
        assert_eq!(obs["xp"], 566);
        assert_eq!(obs["money"], 0);
        assert_eq!(obs["rep"], json!([{"faction":576,"change":50,"to":standing}]));
    }
    let cached = read("compendium_lookup", json!({"kind":"quest","id":1}));
    assert!(cached["forever_crowd"]["payouts"].is_null());

    let pix = read("compendium_lookup", json!({"kind":"npc","id":227853}));
    let wares = pix["forever_crowd"]["wares"].as_array().unwrap();
    assert_eq!(wares.len(), 24);
    for ware in wares {
        let price = match ware["item"].as_u64().unwrap() {
            272151 => 5,
            272403 => 100,
            272406..=272415 => 75,
            272427..=272436 => 50,
            272437..=272440 => 125,
            _ => panic!("unexpected ware {ware}"),
        };
        assert_eq!(ware["costs"], json!([{"currency":3469,"n":price}]));
    }
    let object = read("compendium_lookup",json!({"kind":"object","id":31}));
    assert!(object["forever_crowd"]["spawns"].is_array());
    assert!(object["baseline_unverified"]["spawns"].is_null());
    for (query,kind,id) in [("Seal of Ascension","quest",4742),("Vaelan","npc",10296),("Hand of Justice","item",11815)] {
        let found = read("compendium_search",json!({"query":query,"kind":kind}));
        assert_eq!(found[0]["id"],id,"{found}");
        assert_eq!(found[0]["name"],query);
    }
    let found = read("compendium_search",json!({"query":"justice HAND","limit":1}));
    assert_eq!(found.as_array().unwrap().len(),1);
    assert_eq!(found[0]["id"],273917); // "Justice Handguards" is a literal prefix.
    let reversed = read("compendium_search",json!({"query":"justice HAND","limit":3}));
    assert_eq!(reversed[2]["id"],11815);
    assert_eq!(reversed[2]["name"],"Hand of Justice");
    for (kind, query, id, name, tier) in [
        ("npc","Morgaine the Sly",99,"baseline_unverified","forever_crowd"),
        ("quest","Seal of Ascension",4742,"forever_crowd","forever_crowd"),
        ("quest","Attunement to the Core",7848,"baseline_unverified","baseline_unverified"),
    ] {
        let found = read("compendium_search",json!({"query":query,"kind":kind}));
        let hit = found.as_array().unwrap().iter().find(|hit| hit["id"] == id).unwrap();
        assert_eq!(hit["name"],query);
        assert_eq!(hit["name_tier"],name,"{hit}");
        assert_eq!(hit["tier"],tier,"{hit}");
        if id == 99 { assert!(hit["summary"].as_str().unwrap().contains("Unverified baseline name")) }
    }
    let batch = read("compendium_lookup", json!({"items":[{"kind":"npc","id":99},{"kind":"item","id":2589},{"kind":"object","id":4294967295u32}]}));
    assert_eq!(batch[0]["name_tier"],"baseline_unverified");
    let drops = &batch[1]["forever_crowd"];
    assert_eq!(drops["npcDrops"].as_array().unwrap().len(),20);
    assert!(drops["truncated"]["npcDrops"].as_u64().unwrap()>20);
    assert!(batch[2]["error"].is_string());
    for bad in [json!({"items":[]}),json!({"items":vec![json!({"kind":"item","id":1});21]}),
                json!({"items":[{"kind":"item","id":1}],"id":1})] {
        assert_eq!(call("compendium_lookup",bad)["isError"],true);
    }
    for bad in [json!({"query":" "}),json!({"query":"abc","limit":41}),json!({"query":"a","kind":"vendor"})] {
        assert_eq!(call("compendium_search",bad)["isError"],true);
    }
    drop(call);
    assert!(child.wait().unwrap().success());
}

#[test]
fn drafts_share_claims_and_recheck_the_leader_on_every_call() {
    let root = std::env::temp_dir().join(format!("wc-mcp-{}", std::process::id()));
    let local = root.join("wow-companion");
    let run = local.join("runs/42");
    fs::create_dir_all(&run).unwrap();
    let leader = |attempt| fs::write(local.join("ledger.json"), json!({ "v": 1,
        "claims":{}, "words":{"42":["player","test"]}, "withdrawn":{}, "modules":{}, "resets":{},
        "actions":[], "next":{}, "lines":[], "jobs":[[42,"","running"]],
        "leaders":{"":{"lead":42,"attempt":attempt,"interrupted":false,"sent":0,"last":[0,0]}}
    }).to_string()).unwrap();
    leader(1);
    let command = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("LOCALAPPDATA", &root).env("WOW_COMPANION_SLOT","").env("WOW_COMPANION_LAUNCH",":42:1")
            .env_remove("WOW_COMPANION_SOURCE_EXE").env_remove("WOW_COMPANION_WATCH_SOURCE");
        cmd
    };
    let (mut child, mut call) = start(command());
    for (key, value) in [
        ("WOW_COMPANION_SLOT", None), ("WOW_COMPANION_LAUNCH", None),
        ("WOW_COMPANION_LAUNCH", Some("r1:42:1")), ("WOW_COMPANION_LAUNCH", Some(":43:1")),
    ] {
        let mut cmd = command();
        if let Some(value) = value { cmd.env(key, value); } else { cmd.env_remove(key); }
        let (mut client, mut wrong) = start(cmd);
        assert_eq!(wrong("chat_draft",json!({"text":"late"}))["isError"], true);
        drop(wrong);
        assert!(client.wait().unwrap().success());
    }
    let panels = local.join("panels");
    let panel_snap = |slot: &str| serde_json::from_slice::<Value>(&fs::read(panels.join(format!("{slot}.json"))).unwrap()).unwrap();
    let run_snap = |file: &str| serde_json::from_slice::<Value>(&fs::read(run.join(file)).unwrap()).unwrap();
    let section = json!({"kind":"map","map":1});
    // a slot the carrier has numbered (a new file is unnumbered until it does: src/turn/draft.rs)
    fs::create_dir_all(&panels).unwrap();
    fs::write(panels.join("main.json"), r#"{"rev":5,"page":5,"owner":null,"writer":null,"last":null,"body":null}"#).unwrap();
    assert_eq!(call("panel_draft",json!({"sections":[section]}))["isError"], false);
    assert_eq!(call("panel_draft",json!({"title":"Route"}))["isError"], false);
    // the panel file's snapshot (src/turn/draft.rs): the leading launch's edits are one
    // page, its job's, whatever its round (this one names none: review N7)
    let saved = panel_snap("main");
    assert_eq!(saved["body"], json!({"sections":[section],"title":"Route"}));
    assert!(saved["rev"].as_u64() > saved["page"].as_u64() && saved["owner"] == json!([42, 1]), "{saved}");
    let error = call("panel_draft",json!({"sections":[{"kind":"map"}]}));
    assert_eq!(error["content"][0]["text"], "panel.sections[2].map: required");
    for invalid in [
        json!({"title":null}), json!({"clear":true,"title":"lost"}), json!({"slot":"r1"}), json!({"conversation":"bogus"}),
        json!({"sections":[{"kind":"text","body":"Hi","style":"plaque"}]}),
        json!({"sections":[{"kind":"text","body":"Hi","weight":"normal"}]}),
    ] {
        assert_eq!(call("panel_draft",invalid)["isError"], true);
    }
    assert_eq!(panel_snap("main"), saved);
    assert_eq!(call("panel_draft",json!({"replace":true,"sections":[
        {"kind":"text","id":"t1","weight":"lead","body":"Stage"},
        {"kind":"summary","id":"s1","weight":"lead","items":[{"label":"Tests","value":"48 / 48"}]},
        {"kind":"facts","id":"f1","weight":"aside","rows":[{"kind":"text","label":"Note","value":"Quiet"}]}
    ]}))["isError"], false);
    assert_eq!(panel_snap("main")["body"]["sections"][0]["weight"], "lead");
    assert_eq!(panel_snap("main")["body"]["sections"][2]["weight"], "aside");
    assert_eq!(call("panel_draft",json!({"replace":true,"views":[{"label":"Gear","to":"item:1"}]}))["isError"], false);
    assert!(panel_snap("main")["body"].get("sections").is_none());
    // Cross-conversation and idle panel updates work without any running leader on the target slot.
    assert_eq!(call("panel_draft",json!({"conversation":"l1","title":"Board","sections":[section]}))["isError"], false);
    assert_eq!(panel_snap("l1")["body"], json!({"title":"Board","sections":[section]}));
    assert!(command().args(["panel-draft","main","--clear"]).status().unwrap().success());
    assert!(panel_snap("main")["body"].is_null());

    assert_eq!(call("chat_draft",json!({"text":"**Hi**"}))["isError"], false);
    std::thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                let (mut client, mut append) = start(command());
                assert_eq!(append("chat_draft",json!({"append":true,"text":"!"}))["isError"], false);
                assert_eq!(append("panel_draft",json!({"sections":[section]}))["isError"], false);
                drop(append);
                assert!(client.wait().unwrap().success());
            });
        }
    });
    assert_eq!(panel_snap("main")["body"]["sections"], json!(vec![section; 4]));
    let error = call("chat_draft",json!({"append":true,"text":"x".repeat(16384)}));
    assert_eq!(error["content"][0]["text"], "Chat draft exceeds 16 KiB");
    assert_eq!(run_snap("chat-1.json"), json!([":42:1",5,"**Hi**!!!!"]));
    assert!(command().args(["chat-draft","main","--clear"]).status().unwrap().success());
    assert_eq!(run_snap("chat-1.json")[2], "");
    // Leader change still blocks stale chat_draft, while slot-owned panel_draft stays open.
    leader(2);
    let error = call("chat_draft",json!({"clear":true}));
    assert_eq!(error["isError"], true);
    assert_eq!(error["content"][0]["text"], "draft must belong to this running launch");
    assert!(!run.join("chat-2.json").exists());
    assert_eq!(call("panel_draft",json!({"clear":true}))["isError"], false);
    assert!(panel_snap("main")["body"].is_null());
    drop(call);
    assert!(child.wait().unwrap().success());
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn live_calls_recheck_ownership_and_pick_up_only_the_ticketed_prefix() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/mcp-live-{}",std::process::id()));
    let local = root.join("wow-companion");
    let run = local.join("runs/42");
    fs::create_dir_all(&run).unwrap();
    let ledger = local.join("ledger.json");
    let save = |attempt, state| fs::write(&ledger,json!({ "v": 1,
        "claims":{}, "words":{"42":["player","start"],"43":["player","add \"this\"\nline"],"44":["player","later"]},
        "withdrawn":{}, "modules":{}, "resets":{}, "actions":[], "next":{}, "lines":[],
        "jobs":[[42,"","running"],[43,"",state],[44,"","queued"]],
        "leaders":{"":{"lead":42,"attempt":attempt,"interrupted":false,"sent":0,"last":[0,0]}}
    }).to_string()).unwrap();
    save(1,"queued");
    let command = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("LOCALAPPDATA",&root).env("WOW_COMPANION_SLOT","").env("WOW_COMPANION_ROUND","turn test")
            .env("WOW_COMPANION_LAUNCH",":42:1");
        cmd
    };
    let writes = [
        ("nav_tool",json!({"action":"aim","npc":1})),
        ("nav_tool",json!({"action":"pin","to":"quest:2"})),
        ("nav_tool",json!({"action":"clear","pins":true})),
        ("errand_tool",json!({"action":"add","text":"Walk","done":{"level":42}})),
        ("errand_tool",json!({"action":"edit","id":1,"due":null})),
        ("errand_tool",json!({"action":"remove","id":"Walk"})),
        ("errand_tool",json!({"action":"aim","id":1})),
        ("errand_tool",json!({"action":"route","plan":"town"})),
        ("cvar_tool",json!({"action":"set","name":"uiScale","value":0.9})),
    ];
    let offline = |r: &Value| {
        assert_eq!(r["isError"],true,"{r}");
        assert!(matches!(r["content"][0]["text"].as_str(),Some("Game is not running"|"Companion is not running")),"{r}");
    };
    let denied = |r: Value| {
        assert_eq!(r["isError"],true,"{r}");
        assert_eq!(r["content"][0]["text"],"Requires the running launch of a live turn");
    };
    let pickup = json!({"ticket":"43"});
    for (env, value) in [
        ("WOW_COMPANION_SLOT",None), ("WOW_COMPANION_LAUNCH",None),
        ("WOW_COMPANION_ROUND",Some("thinking test")), ("WOW_COMPANION_LAUNCH",Some(":42:9")),
        ("WOW_COMPANION_SLOT",Some("l1")),
    ] {
        let mut cmd = command();
        if let Some(value) = value { cmd.env(env,value); } else { cmd.env_remove(env); }
        let (mut child,mut call) = start(cmd);
        for (tool,args) in &writes { denied(call(tool,args.clone())) }
        assert_eq!(call("pickup_followups",pickup.clone())["isError"],true);
        if env == "WOW_COMPANION_SLOT" && value.is_none() {
            for (tool,args) in [
                ("take_screenshot",json!({"crop":"window"})),
                ("game_read",json!({"mode":"look","items":[25]})),
                ("game_read",json!({"mode":"lua","code":"return GetMoney()"})),
                ("nav_tool",json!({"action":"find","name":"Inn"})),
                ("errand_tool",json!({"action":"list"})), ("errand_tool",json!({"action":"get","id":2})),
                ("cvar_tool",json!({"action":"get","names":["uiScale"]})), ("cvar_tool",json!({"action":"search","query":"map"})),
            ] { offline(&call(tool,args)) }
        }
        drop(call);
        assert!(child.wait().unwrap().success());
    }
    let (mut child,mut call) = start(command());
    for (tool,args) in &writes { offline(&call(tool,args.clone())) }
    assert_eq!(call("pickup_followups",json!({"ticket":"999"}))["isError"],true);
    let result = call("pickup_followups",pickup.clone());
    assert_eq!(result["isError"],false,"{result}");
    let text = result["content"][0]["text"].as_str().unwrap();
    assert!(text.contains("add \"this\"\nline") && !text.contains("later") && text.ends_with("RECEIVED\n"));
    assert!(text.contains("\"42:1:43\""));
    assert_eq!(fs::read_to_string(run.join("offer-1-43")).unwrap(),"[43]");
    assert_eq!(serde_json::from_slice::<Value>(&fs::read(&ledger).unwrap()).unwrap()["jobs"][1][2], "queued");
    assert_eq!(call("pickup_followups",pickup)["isError"],true);
    save(2,"running");
    for (tool,args) in writes { denied(call(tool,args)) }
    assert_eq!(call("pickup_followups",json!({"ticket":"44"}))["isError"],true);
    drop(call);
    assert!(child.wait().unwrap().success());
    fs::remove_dir_all(root).unwrap();
}
