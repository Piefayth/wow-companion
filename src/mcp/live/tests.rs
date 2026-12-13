use super::{REPLY, Request, Tool, Value, compile, expression, json, lua, response};
use Tool::*;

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
        (Game, json!({"mode":"market_evidence","house":"horde","item":2})),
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
    ];
    let mut child = Command::new("python").args(["-I","-c",r#"
import sys,json
sys.path.insert(0,"tools")
import test_sandbox as s
lua=s.luagame.runtime()
lua.execute(s.STAND_IN)
s.luagame.gate(lua)
lua.execute(open(s.SANDBOX, encoding="utf8").read())
lua.execute(r"""
WC.Jobs={Model=function() return {Job=function() return {slot='',state='running',lead=1,attempt=1} end} end}
WowCompanion_Strip={Send=function(t) assert(not RESULT) RESULT=t end}
function GetMoney() return 42 end
function WowCompanion_ExportText(n) return n end
C_Map.GetPlayerMapPosition=function() return {x=.3,y=.4} end
C_Map.GetMapInfo=function() return {name="Zone"} end
local p={map=1,x=3,y=4,name="Bank"}
WC.YardsTo=function() return 17 end
WC.Has=function() return true end
local services={
 compendium={thing=function(k,i) assert(i==2) return {spots={p}} end,travel=function(m) return {map=m} end},
 nav={find=function(q) assert(q.max==4) return {p} end},
 pins={set=function(layer,points) return layer=="panel" and points[1].label=="Bank" end,clear=function() return true end}}
WC.Use=function(k) return services[k] end
WC.Aim={Set=function(_,key) assert(key=="npc:2") end,Release=function() end}
WC.Market.Evidence=function(h,id) assert(h=="Horde" and id==2) return {sold=10} end
WC.LootData={Opening=function() return 22,"sample",0 end}
WC.ItemName=function() return "Ore" end
WC.QuestState=function(id) assert(id==4742) return "accepted","ready",123 end
WC.LiveValue={BankItems=function() return nil,"unavailable" end,Holdings=function(id) return {id=id} end,Inventory=function() return {} end}
local e={id=1,plan="town"}
WC.Errands={Get=function() return e end, List=function() return {e} end,
 Add=function(a) if a.text=="already" then return nil,"already done now" end e.text=a.text return 1 end,
 State=function() return {need="Do",press={fn=function() error("never") end}} end,Progress=function() end,
 Where=function() return p end,Edit=function(id,a) return id==1 and a.due==false end,
 Aim=function() return true end,Measured=function() return {eta=10} end,Remove=function() return true end,
 Route=function(plan,quiet,req) assert(not req.refusal()) req.finish() return true end,RouteText=function() return "ordered" end}
local value="1"
C_CVar={GetCVar=function() return value end,GetCVarDefault=function() return "1" end,
 GetCVarInfo=function(n) return value,"1",false,false,false,n=="locked",false end,
 SetCVar=function(n,v) assert(n=="uiScale") value=v return true end}
Enum.ConsoleCommandType={Cvar=0}
ConsoleGetAllCommands=function() return {{command="scaleCommand",commandType=1},{command="uiScale",commandType=0}} end
""")
results=[]
for code,owned in json.load(sys.stdin):
    lua.globals().RESULT=None
    msg=lua.table(code=code,due=10)
    if owned: msg.lead=msg.attempt=1
    lua.globals().dispatch(msg)
    text=lua.globals().RESULT
    assert text, (code,lua.eval('WowCompanionAgentDB.runs[#WowCompanionAgentDB.runs].outcome'))
    results.append(json.loads(text[1:]) if text.startswith('=') else text)
assert results[5]==[42,'Name',['accepted','ready',123],{'id':12219}] and results[10]['errand']=='errand:1'
assert results[11][0]['text']=='A\nB"\\\x019' and results[14]['eta']==10 and results[15]=='ordered'
assert results[18][0]['name']=='uiScale' and results[19]['after']=='0.8'
assert results[20:]==['!Protected CVar: locked','!already done now'],results
"#]).stdin(Stdio::piped()).spawn().unwrap();
    let chunks: Vec<_> = requests
        .into_iter()
        .map(|(tool, args)| {
            let (body, owned) = match request(tool, args) {
                Request::Read(body) => (body, false),
                Request::Write(body) => (body, true),
                _ => unreachable!(),
            };
            (format!("{REPLY}\n{body}"), owned)
        })
        .collect();
    child.stdin.take().unwrap().write_all(&serde_json::to_vec(&chunks).unwrap()).unwrap();
    assert!(child.wait().unwrap().success());
}
