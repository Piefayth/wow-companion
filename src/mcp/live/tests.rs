use super::{REPLY, Request, Tool, Value, compile, expression, json, lua, response};
use Tool::*;

#[test]
fn documented_live_reads_match_discovery() {
    use std::collections::BTreeSet;
    fn unique(names: &str, count: usize) -> BTreeSet<&str> {
        let mut set = BTreeSet::new();
        for name in names.split_whitespace() {
            assert!(set.insert(name), "duplicate {name}");
        }
        assert_eq!(set.len(), count);
        set
    }
    let doc = include_str!("../../../agent/code.md");
    let registry = unique(super::GETTERS, 58);
    let (_, tail) = doc.split_once("```game_read-getters").unwrap();
    let list = crate::mcp::tools();
    let game = list["tools"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["name"] == "game_read")
        .unwrap();
    let fields = &game["inputSchema"]["properties"];
    for names in [
        tail.split_once("```").unwrap().0,
        fields["code"]["description"].as_str().unwrap(),
    ] {
        let actual = unique(names, 58);
        assert!(
            actual == registry,
            "missing {:?}, extra {:?}",
            registry.difference(&actual),
            actual.difference(&registry)
        );
    }
    let modes = fields["mode"]["enum"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap())
        .collect::<Vec<_>>();
    let expected = "bags character look loot lua market_evidence travel";
    assert_eq!(modes.len(), 7);
    assert_eq!(
        modes.into_iter().collect::<BTreeSet<_>>(),
        unique(expected, 7)
    );
    assert!(doc.contains(&format!("`{expected}`")));
    let mut count = 0;
    for example in include_str!("../../../agent/rules.md")
        .split("```game_read-lua")
        .skip(1)
    {
        expression(example.split_once("```").unwrap().0.trim()).unwrap();
        count += 1;
    }
    assert!(count > 0);
}

fn request(tool: Tool, args: Value) -> Request {
    compile(tool, args.as_object().unwrap().clone()).unwrap()
}

#[test]
fn only_data_reaches_the_lua_tables() {
    let s = "a\"\\\r\n\t\0".to_string() + "9\u{1}2";
    let quoted = r#""a\"\\\r\n\009\0009\0012""#;
    assert_eq!(lua(&json!(s)), quoted);
    let Request::Read(bags) = request(Game, json!({"mode":"bags","item":s})) else { panic!() };
    assert_eq!(bags.lines().next().unwrap(), format!(r#"local a = {{["item"]={quoted}}}"#));
    let Request::Read(find) = request(Nav, json!({"action":"find","name":s,"limit":7})) else { panic!() };
    assert_eq!(find.lines().next().unwrap(), format!(r#"local a = {{["limit"]=7,["name"]={quoted}}}"#));
    let Request::Write(add) = request(
        Errand,
        json!({"action":"add","text":s,"done":{
        "sent":{"items":{"123":2},"keep":{"123":0},"to":"Alt"},"have":{"items":[1,2]}},
        "place":{"nearest":"trainer","line":165}}),
    ) else {
        panic!()
    };
    assert_eq!(
        add.lines().nth(1).unwrap(),
        r#"local a = {["done"]={["have"]={["items"]={1,2}},["sent"]={["items"]={[123]=2},["keep"]={[123]=0},["to"]="Alt"}},["place"]={["line"]=165,["nearest"]="trainer"},["text"]="a\"\\\r\n\009\0009\0012"}"#
    );
    let Request::Write(set) = request(Cvar, json!({"action":"set","name":"X_1","value":true})) else { panic!() };
    assert_eq!(set.lines().nth(1).unwrap(), r#"local a = {["name"]="X_1",["value"]="1"}"#);
    let Request::Look(items) = request(Game, json!({"mode":"look","items":[42,43]})) else { panic!() };
    assert_eq!(items, [42, 43]);
}

#[test]
fn rejects_ambiguous_inputs_and_executable_code_before_dispatch() {
    for (tool, args) in [
        (Game, json!({"mode":"look","items":[]})),
        (Game, json!({"mode":"look","items":vec![1;13]})),
        (Game, json!({"mode":"look","items":[0]})),
        (Game, json!({"mode":"travel","target":"npc:1);"})),
        (Game, json!({"mode":"loot","item":1,"npc":1})),
        (Game, json!({"mode":"character","code":"x"})),
        (Nav, json!({"action":"aim","npc":1,"object":2})),
        (Nav, json!({"action":"pin","map":1,"x":12,"y":103,"name":"Inn"})),
        (Nav, json!({"action":"find","limit":0})),
        (Nav, json!({"action":"clear","npc":2})),
        (Errand, json!({"action":"edit","id":2})),
        (Errand, json!({"action":"add","text":"a","done":{}})),
        (Errand, json!({"action":"add","text":"a","done":{"have":{"item":2,"got":1}}})),
        (Errand, json!({"action":"add","text":"a","done":{"sent":{"to":"x","items":{"1]":1}}}})),
        (Errand, json!({"action":"add","text":"a","place":{"npc":1,"map":2},"done":{"level":10}})),
        (Errand, json!({"action":"add","text":"a","done":{"level":3},"press":{}})),
        (Cvar, json!({"action":"get","names":["ok","bad.name"]})),
        (Cvar, json!({"action":"get","name":"a","names":["x"]})),
        (Cvar, json!({"action":"set","name":"x\n","value":false})),
        (Cvar, json!({"action":"set","name":"x","value":null})),
        (Pickup, json!({"ticket":1})),
        (Pickup, json!({"ticket":"1","slot":""})),
    ] {
        assert!(tool.prepare(args.clone()).is_err(), "{args}")
    }
    for (code, token) in [("return SetCVar()", "SetCVar\" at character 8"), ("GetMoney()[1]", "[\" at character 11"),
                          ("GetMoney(", "<end>\" at character 10")] {
        assert!(expression(code).unwrap_err().to_string().contains(token));
    }
    for getter in ["WC.Perf.Text","WC.Trade.OpenBids","WC.Trade.Bids","WC.AuctionPlan","WC.Market.ScanWait","IsPlayerSpell"] {
        expression(&format!("{getter}()")).unwrap();
    }
    for code in [
        "()",
        "return return 1",
        "(1,2)",
        "SetCVar('a',1)",
        "_G['RunScript']('x')",
        "WC.Errands.Add({})",
        "GetMoney() end",
        "GetMoney(); SendMail()",
        "WCAnswer(true,'x')",
        "GetMoney()()",
        "return (function() end)()",
        "GetMoney() --",
        "a=2",
        "GetMoney()..GetTime()",
        r#"UnitName("a"); x("")"#,
    ] {
        assert!(expression(code).is_err(), "{code}");
    }
    assert_eq!(
        expression("return UnitXP('player') / UnitXPMax('player')").unwrap(),
        r#"UnitXP ( "player" ) / UnitXPMax ( "player" )"#
    );
}

#[test]
fn published_errand_examples_match_the_add_schema() {
    for topic in [include_str!("../../../agent/errands.md"), include_str!("../../../agent/trading.md"),
                  include_str!("../../../agent/auction.md")] {
        for example in topic.split('`').filter(|s| s.starts_with(r#"{"done":"#) || s.starts_with(r#"{"place":"#)) {
            let mut args = json!({"action":"add","text":"example","done":{"level":2}});
            let fields: serde_json::Map<String, Value> = serde_json::from_str(example).unwrap();
            args.as_object_mut().unwrap().extend(fields);
            assert!(Errand.prepare(args).is_ok(), "{example}");
        }
    }
}

#[test]
fn reply_text_needs_no_status_prefix() {
    assert_eq!(response(r#""!normal text""#.into()).unwrap(), "!normal text");
    assert_eq!(response(r#""=also text""#.into()).unwrap(), "=also text");
}

#[test]
fn generated_requests_run_in_the_game_sandbox() -> mlua::Result<()> {
    use mlua::{Function, Lua, Table};
    let requests = [
        (Game, json!({"mode":"character"})),
        (Game, json!({"mode":"travel","target":"npc:2"})),
        (Game, json!({"mode":"loot","item":4})),
        (Game, json!({"mode":"market_evidence","house":"hOrDe","item":2})),
        (Game, json!({"mode":"bags","item":3})),
        (Game, json!({"mode":"lua","code":"return {GetMoney(),UnitName('player'),{WC.QuestState(4742)},WC.LiveValue.Holdings(12219)}"})),
        (Nav, json!({"action":"find","limit":4})),
        (Nav, json!({"action":"pin","to":"object:2"})),
        (Nav, json!({"action":"aim","npc":2})),
        (Nav, json!({"action":"clear","pins":true})),
        (Errand, json!({"action":"add","text":"A\nB\"\\\u{1}9","done":{"level":8}})),
        (Errand, json!({"action":"list","plan":"town"})),
        (Errand, json!({"action":"get","id":1})),
        (Errand, json!({"action":"edit","id":1,"due":null})),
        (Errand, json!({"action":"aim","id":1})),
        (Errand, json!({"action":"route","plan":"town"})),
        (Errand, json!({"action":"remove","id":1})),
        (Cvar, json!({"action":"get","name":"uiScale"})),
        (Cvar, json!({"action":"search","query":"SCALE"})),
        (Cvar, json!({"action":"set","name":"uiScale","value":0.8})),
        (Cvar, json!({"action":"set","name":"locked","value":0.7})),
        (Errand, json!({"action":"add","text":"already","done":{"level":8}})),
        (Cvar, json!({"action":"set","name":"uiScale","value":0.8})),
        (Cvar, json!({"action":"set","name":"uiScale","value":0.3})),
        (Nav, json!({"action":"aim","to":"npc:2"})),
        (Nav, json!({"action":"aim","to":"errand:1"})),
        (Nav, json!({"action":"pin","to":"npc:3"})),
        (Nav, json!({"action":"aim","to":"npc:4"})),
        (Nav, json!({"action":"aim","to":"npc:5"})),
        (Nav, json!({"action":"aim","to":"npc:6"})),
        (Nav, json!({"action":"pin","to":"npc:7"})),
        (Errand, json!({"action":"add","text":"scan","done":{"scanned":{"house":"aLLiAnce"}}})),
    ];
    let vm = Lua::new();
    vm.load(include_str!("../../../crates/wowsim-core/tests/agent/sandbox.lua")).exec()?;
    let engine = include_str!("../../../addon/WowCompanion/Engine.lua");
    let gate = engine.split_once("-- gate >>>").unwrap().1.split_once('\n').unwrap().1;
    vm.load(gate.split_once("-- <<< gate").unwrap().0).exec()?;
    vm.load(include_str!("../../../addon/WowCompanion_Agent/AgentStore.lua")).exec()?;
    vm.load(include_str!("../../../addon/WowCompanion_Agent/Sandbox.lua")).exec()?;
    vm.load(include_str!("requests.lua")).exec()?;

    let globals = vm.globals();
    let dispatch: Function = vm.load("WC.Link.lua").eval()?;
    let answer: Function = globals.get("WCAnswer")?;
    let mut results = Vec::new();
    let mut combat = Vec::new();
    for (i, (tool, args)) in requests.into_iter().enumerate() {
        let (body, owned) = match request(tool, args) {
            Request::Read(body) => (body, false),
            Request::Write(body) => (body, true),
            _ => unreachable!(),
        };
        let question = crate::wire::Ask::Lua(format!("{REPLY}\n{body}"));
        let msg = crate::wire::ask(question, &i.to_string(), 10, owned.then_some(("", 1, 1))).unwrap();
        let msg: Table = vm.load(msg.lua()).eval()?;
        assert_eq!(msg.contains_key("for")?, owned, "request {i}");
        if owned || matches!(i, 0 | 3 | 5 | 6 | 11 | 17) {
            combat.push((i, owned, msg.get::<String>("lua")?));
        }
        globals.set("RESULT", mlua::Nil)?;
        dispatch.call::<()>((msg, &answer))?;
        let text: String = globals.get("RESULT")?;
        let error = match i {
            20 => Some("Protected CVar: locked"),
            21 => Some("already done now"),
            23 => Some("CVar refused: uiScale (read back 0.4)"),
            26 => Some("Pin requires a supported spot"),
            27 => Some("Aim requires a supported spot: area"),
            28 => Some("Aim requires a supported spot: pending"),
            29 => Some("Destination floor unknown"),
            30 => Some("Pins unavailable"),
            _ => None,
        };
        assert_eq!(globals.get::<bool>("SUCCESS")?, error.is_none(), "request {i}: {text}");
        results.push(if let Some(why) = error {
            assert_eq!(text, why, "request {i}");
            Value::Null
        } else {
            serde_json::from_str(&text).unwrap()
        });
    }
    assert_eq!(results[2], json!({"item":4,"worth":22,"basis":"sample","missing":0,
        "observations":[{"type":"inside","container":3,"at":42}],"pending":false}));
    assert_eq!(results[5], json!([42,"Name",["accepted","ready",123],{"id":12219}]));
    let mut spot = json!({"map":1,"x":3,"y":4,"name":"Bank","locationKind":"spot"});
    assert_eq!(results[6], json!([spot]));
    spot["zone"] = json!("Zone");
    spot["units"] = json!("map percent");
    spot["yards"] = json!(17);
    for i in [7, 8, 24] {
        assert_eq!(results[i], spot, "request {i}");
    }
    assert_eq!(results[9], json!({"ok":true,"pins":true}));
    assert_eq!(results[10]["errand"], "errand:1");
    assert_eq!(results[11][0]["text"], "A\nB\"\\\u{1}9");
    assert_eq!(results[14]["eta"], 10);
    assert_eq!(results[15], "ordered");
    assert_eq!(results[18][0]["name"], "uiScale");
    assert_eq!(results[19]["after"], "0.8");
    assert_eq!(results[22], json!({"name":"uiScale","before":"0.8","after":"0.8","ok":true,"unchanged":true}));
    assert_eq!(results[25]["eta"], 10);
    assert_eq!(globals.get::<Vec<String>>("calls")?, [
        "pin:panel:1:3:4:Bank", "aim:panel:npc:2:1:3:4:Bank", "clear:panel",
        "release", "aim:panel:npc:2:1:3:4:Bank",
    ]);

    // Exercise each chunk's combat guard independently of the sandbox queue.
    vm.load("function InCombatLockdown() return true end").exec()?;
    for (i, owned, code) in combat {
        globals.set("RESULT", mlua::Nil)?;
        vm.load(code).exec()?;
        let text: String = globals.get("RESULT")?;
        assert_eq!(globals.get::<bool>("SUCCESS")?, !owned, "request {i}: {text}");
        if owned {
            assert_eq!(text, "Blocked in combat", "request {i}");
        }
    }
    Ok(())
}
