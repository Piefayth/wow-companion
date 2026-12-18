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
        "WowCompanion_Strip.Send('x')",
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
fn strip_errors_are_never_success_text() {
    for (text, why) in [
        ("!already done now", "already done now"),
        ("WAITING: the player is in a fight", "Blocked in combat"),
        ("LUA ERROR: test", "LUA ERROR: test"),
        ("STRIP TOO LONG: 50000", "STRIP TOO LONG: 50000"),
    ] {
        assert_eq!(response(text.as_bytes().to_vec(), false).unwrap_err().to_string(), why);
    }
    assert_eq!(response(br#"="!normal text""#.to_vec(), false).unwrap(), "!normal text");
}

#[test]
fn generated_requests_run_in_the_game_sandbox() {
    use std::{
        io::Write,
        process::{Command, Stdio},
    };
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
    let mut child = Command::new("python").args(["-I","-c",r#"
import sys,json
sys.path.insert(0,"tools")
from wowsim.security import sandbox_runtime as sandbox
lua=sandbox()
lua.execute(r"""
WC.Jobs={Model=function() return {Job=function() return {slot='',state='running',lead=1,attempt=1} end} end}
WowCompanion_Strip={Send=function(t) assert(not RESULT) RESULT=t end}
function GetMoney() return 42 end
function WowCompanion_ExportText(n) return n end
C_Map.GetPlayerMapPosition=function() return {x=.3,y=.4} end
C_Map.GetMapInfo=function() return {name="Zone"} end
local p={map=1,x=3,y=4,name="Bank",locationKind="spot"}
calls={}
local function log(s) calls[#calls+1]=s end
WC.YardsTo=function() return 17 end
WC.Has=function(service,method) return service=="nav" and method=="aim" end
local services={
 compendium={observations=function(i) assert(i==4) return {{type="inside",container=3,at=42}},true end,thing=function(k,i)
   if i==2 then return {spots={p}} end
   if i==5 then return {locationKind="pending"} end
   return {spots={{map=1,x=3,y=4,name="Other",surfaces=i==6 and {} or nil,
     locationKind=({[3]="reference",[4]="area"})[i] or "spot"}}}
 end,travel=function(m) return {map=m} end},
 nav={find=function(q) assert(q.max==4) return {p} end},
 pins={set=function(layer,points)
    local q=points[1]
    if q.label=="Other" then return false end
    log(table.concat({"pin",layer,q.map,q.x,q.y,q.label},":"))
    return true
 end,clear=function(layer) log("clear:"..layer) return true end}}
WC.Use=function(k) return services[k] end
WC.Aim={Set=function(owner,key,points,name)
    local q=points[1]
    log(table.concat({"aim",owner,key,q.map,q.x,q.y,name},":"))
 end,Release=function() log("release") end}
WC.Market.Evidence=function(h,id) assert(h=="Horde" and id==2) return {sold=10} end
WC.LootData={Opening=function() return 22,"sample",0 end}
WC.ItemName=function() return "Ore" end
WC.QuestState=function(id) assert(id==4742) return "accepted","ready",123 end
WC.LiveValue={BankItems=function() return nil,"unavailable" end,Holdings=function(id) return {id=id} end,Inventory=function() return {} end}
local e={id=1,plan="town"}
WC.Errands={Get=function() return e end, List=function() return {e} end,
 Add=function(a) if a.text=="scan" then assert(a.done.scanned.house=="Alliance") end if a.text=="already" then return nil,"already done now" end e.text=a.text return 1 end,
 State=function() return {need="Do",press={fn=function() error("never") end}} end,Progress=function() end,
 Where=function() return p end,Edit=function(id,a) return id==1 and a.due==false end,
 Aim=function() return true end,Measured=function() return {eta=10} end,Remove=function() return true end,
 Route=function(plan,quiet,req) assert(not req.refusal()) req.finish() return true end,RouteText=function() return "ordered" end}
local value="1"
C_CVar={GetCVar=function() return value end,GetCVarDefault=function() return "1" end,
 GetCVarInfo=function(n) return value,"1",false,false,false,n=="locked",false end,
 SetCVar=function(n,v) assert(n=="uiScale" and v~=value) value=v=="0.3" and "0.4" or v return true end}
Enum.ConsoleCommandType={Cvar=0}
ConsoleGetAllCommands=function() return {{command="scaleCommand",commandType=1},{command="uiScale",commandType=0}} end
""")
errors={20:"Protected CVar: locked",21:"already done now",23:"CVar refused: uiScale (read back 0.4)",
        26:"Pin requires a supported spot",27:"Aim requires a supported spot: area",
        28:"Aim requires a supported spot: pending",29:"Destination floor unknown",30:"Pins unavailable"}
results=[]
asks=[(lua.eval(message),owned) for message,owned in json.load(sys.stdin)]
for i,(msg,owned) in enumerate(asks):
    lua.globals().RESULT=None
    assert (msg["for"] is not None)==owned
    lua.globals().WC.Link.lua(msg,lua.globals().WowCompanion_Strip.Send)
    text=lua.globals().RESULT
    if i in errors:
        assert text=="!"+errors[i], (i,text)
        results.append(None)
    else:
        assert text and text.startswith("="), (i,text,msg.lua)
        results.append(json.loads(text[1:]))
assert results[2]==dict(item=4,worth=22,basis="sample",missing=0,observations=[dict(type="inside",container=3,at=42)],pending=False)
assert results[5]==[42,'Name',['accepted','ready',123],{'id':12219}] and results[10]['errand']=='errand:1'
p=dict(map=1,x=3,y=4,name="Bank",locationKind="spot")
assert results[6]==[p]
spot=dict(p,zone="Zone",units="map percent",yards=17)
assert results[7]==results[8]==results[24]==spot
assert results[9]==dict(ok=True,pins=True)
assert results[25]["eta"]==10
assert list(lua.globals().calls.values())==["pin:panel:1:3:4:Bank","aim:panel:npc:2:1:3:4:Bank","clear:panel","release","aim:panel:npc:2:1:3:4:Bank"]
assert results[11][0]['text']=='A\nB"\\\x019' and results[14]['eta']==10 and results[15]=='ordered'
assert results[18][0]['name']=='uiScale' and results[19]['after']=='0.8'
assert results[22]==dict(name="uiScale",before="0.8",after="0.8",ok=True,unchanged=True)
# Check each chunk's own combat guard independently of the sandbox queue.
lua.execute("function InCombatLockdown() return true end")
for i,(msg,owned) in enumerate(asks):
    if owned or i in (0,3,5,6,11,17):
        lua.globals().RESULT=None
        lua.execute(msg.lua)
        text=lua.globals().RESULT
        assert text=="!Blocked in combat" if owned else text.startswith("="), (i,text)
"#]).stdin(Stdio::piped()).spawn().unwrap();
    let asks: Vec<_> = requests
        .into_iter()
        .enumerate()
        .map(|(i, (tool, args))| {
            let (body, owned) = match request(tool, args) {
                Request::Read(body) => (body, false),
                Request::Write(body) => (body, true),
                _ => unreachable!(),
            };
            let question = crate::wire::Ask::Lua(format!("{REPLY}\n{body}"));
            let msg = crate::wire::ask(question, &i.to_string(), 10, owned.then_some(("", 1, 1))).unwrap();
            (msg.lua(), owned)
        })
        .collect();
    child.stdin.take().unwrap().write_all(&serde_json::to_vec(&asks).unwrap()).unwrap();
    assert!(child.wait().unwrap().success());
}
