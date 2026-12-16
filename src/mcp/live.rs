//! Compile closed tool arguments to one on-demand strip request. Only fixed
//! operations can ask for a launch. Caller strings are always quoted.
use super::{Call, Tool};
use crate::{message::lua_string, strip, turn};
use serde_json::{Map, Value, json};
use std::io;

mod schema;
pub(super) use schema::definition;

const GETTERS: &str = "GetMoney GetTime time GetServerTime GetZoneText GetSubZoneText GetRealZoneText GetBindLocation \
    UnitName UnitClass UnitRace UnitLevel UnitXP UnitXPMax UnitHealth UnitHealthMax UnitPower \
    UnitPowerMax UnitGUID UnitFactionGroup GetInventoryItemID GetInventoryItemLink \
    GetInventoryItemDurability C_Item.GetItemCount C_Item.GetItemInfo C_Item.GetItemStats \
    C_Container.GetContainerItemLink C_Container.GetContainerItemInfo C_Container.GetContainerNumSlots \
    C_Map.GetBestMapForUnit C_Map.GetMapInfo C_Map.GetPlayerMapPosition C_QuestLog.GetInfo \
    C_QuestLog.GetNumQuestLogEntries C_QuestLog.GetQuestObjectives C_QuestLog.IsComplete \
    C_Spell.GetSpellInfo C_Spell.GetSpellCooldown C_CurrencyInfo.GetCurrencyInfo C_CVar.GetCVar \
    WC.Professions WC.QuestState WC.LiveValue.Holdings WC.Style.ItemTip WC.Trade.Text WC.Trade.LiveText WC.Trade.PostTrace \
    WC.Errands.RouteText WC.Errands.RouteRecord WowCompanion_ExportText WowCompanion_ErrorsText \
    WC.Perf.Text WC.Trade.OpenBids WC.Trade.Bids WC.AuctionPlan WC.Market.ScanWait IsPlayerSpell WCChatText";

// A positive grammar: arithmetic, arrays and calls to named readers. Parse
// strings as data and re-quote them. No assignment, indexing or indirect calls.
fn expression(code: &str) -> io::Result<String> {
    use std::sync::LazyLock;
    static TOKEN: LazyLock<regex::Regex> = LazyLock::new(|| {
        regex::Regex::new(
            r#"\A(?:[A-Za-z_][A-Za-z0-9_.]*|[0-9]+(?:\.[0-9]+)?|"(?:[^"\\]|\\.)*"|'[^'\\]*'|[-+*/%,(){}])"#,
        )
        .unwrap()
    });
    let rejected = |token: &str, rest: &str| {
        let pos = code[..code.len() - rest.len()].chars().count() + 1;
        io::Error::other(format!("Disallowed Lua token {token:?} at character {pos}. Use a read-only expression with listed getters."))
    };
    let code = code.trim_start();
    let mut input = code
        .strip_prefix("return")
        .filter(|rest| rest.starts_with(char::is_whitespace) || rest.starts_with('('))
        .unwrap_or(code)
        .trim_start();
    let mut out = Vec::new();
    let mut stack = Vec::new();
    let mut operand = true;
    let mut call = false;
    while !input.is_empty() {
        let token = TOKEN.find(input).ok_or_else(|| rejected(&input[..input.chars().next().unwrap().len_utf8()], input))?.as_str();
        let invalid = move || rejected(token, input);
        input = input[token.len()..].trim_start();
        if call && token != "(" {
            return Err(invalid());
        }
        let opening_call = call;
        call = false;
        let mut part = token.to_string();
        match token {
            "(" | "{" if operand => stack.push((token, opening_call || token == "{")),
            ")" | "}" => {
                let (open, list) = stack.pop().ok_or_else(invalid)?;
                if (token == ")") != (open == "(") || operand && !(list && out.last().map(String::as_str) == Some(open))
                {
                    return Err(invalid());
                }
                operand = false;
            }
            "-" => operand = true,
            "+" | "*" | "/" | "%" if !operand => operand = true,
            "," if !operand && stack.last().is_some_and(|&(_, list)| list) => operand = true,
            _ if operand => {
                if GETTERS.split_whitespace().any(|name| token == name) {
                    call = true;
                } else {
                    match token.as_bytes()[0] {
                        b'"' => part = lua_string(&serde_json::from_str::<String>(token).map_err(|_| invalid())?),
                        b'\'' => part = lua_string(&token[1..token.len() - 1]),
                        b'0'..=b'9' => (),
                        _ if matches!(token, "nil" | "false" | "true") => (),
                        _ => return Err(invalid()),
                    }
                    operand = false;
                }
            }
            _ => return Err(invalid()),
        }
        out.push(part);
    }
    if operand || !stack.is_empty() {
        return Err(rejected("<end>", input));
    }
    Ok(out.join(" "))
}

fn lua(v: &Value) -> String {
    match v {
        Value::String(s) => lua_string(s),
        Value::Array(a) => format!("{{{}}}", a.iter().map(lua).collect::<Vec<_>>().join(",")),
        Value::Object(a) => format!(
            "{{{}}}",
            a.iter()
                .map(|(k, v)| {
                    let key = match k.parse::<u32>() {
                        Ok(id) => id.to_string(), // sent.items and sent.keep have numeric Lua keys
                        Err(_) => lua_string(k),
                    };
                    format!("[{key}]={}", lua(v))
                })
                .collect::<Vec<_>>()
                .join(",")
        ),
        Value::Null => "nil".into(),
        _ => v.to_string(),
    }
}

const REPLY: &str = include_str!("live/reply.lua");
const PLACE: &str = include_str!("live/place.lua");
const AIM_ERRAND: &str = r#"
local e = WC.Errands.Get(a.id or a.errand)
if not e then return fail("No such errand") end
local ok, why = WC.Errands.Aim(e,true)
if not ok then return fail(why) end
local result = location(WC.Errands.Where(e),e.text)
local m = WC.Errands.Measured(e.id)
result.eta = m and m.eta
send(result)"#;

enum Request {
    Read(String),
    Write(String),
    Look(Vec<u32>),
    Pickup(String),
}

fn compile(tool: Tool, args: Map<String, Value>) -> io::Result<Request> {
    use Request::*;
    let (action, mut a) = schema::validate(tool, args)?;
    let mut helpers = "";
    let (write, body) = match (tool, action.as_str()) {
        (Tool::Pickup, _) => return Ok(Pickup(action)),
        (Tool::Game, "look") => return Ok(Look(serde_json::from_value(a["items"].take())?)),
        (Tool::Game, "lua") => return Ok(Read(format!("send({})", expression(a["code"].as_str().unwrap())?))),
        (Tool::Game, "character") => (
            false,
            r#"
local map = C_Map.GetBestMapForUnit("player")
local pos = map and C_Map.GetPlayerMapPosition(map,"player")
local export = WowCompanion_ExportText
send({map=map, x=pos and pos.x*100, y=pos and pos.y*100, character=export("character"),
    skills=export("skills"), equipped=export("equipped"), quests=export("quest log")})"#,
        ),
        (Tool::Game, "bags") => (false, include_str!("live/bags.lua")),
        (Tool::Game, "travel") => {
            helpers = PLACE;
            (
                false,
                r#"
local map = a.map or C_Map.GetBestMapForUnit("player")
if not map then return fail("Player map unavailable") end
local comp = WC.Use("compendium")
if not (comp and comp.travel) then return fail("Travel data unavailable") end
local out = {map=map, travel=comp.travel(map)}
if not out.travel then return fail("Travel data unavailable") end
if a.target then local _, target = resolve(a.target) out.target = target end
send(out)"#,
            )
        }
        (Tool::Game, "market_evidence") => (false, "send(WC.Market.Evidence(a.house,a.item))"),
        (Tool::Game, "loot") => {
            if a.get("npc").is_some() && a.get("item").is_some() {
                return Err(io::Error::other("Supply npc or item"));
            }
            (
                false,
                r#"
if not a.item then return send(WowCompanion_LootText(a.npc)) end
local worth, basis, missing = WC.LootData.Opening(a.item)
local comp = WC.Use("compendium")
local observations, ready
if comp then observations, ready = comp.observations(a.item) end
send({item=a.item,worth=worth,basis=basis,missing=missing,observations=observations,pending=ready==false})"#,
            )
        }
        (Tool::Nav, "find") => (
            false,
            r#"
local nav = WC.Use("nav")
a.max, a.limit = a.limit, nil
if not (nav and nav.find) then return fail("Place search unavailable") end
local found, pending = nav.find(a)
if pending then return fail("Place search pending") end
send(found)"#,
        ),
        (Tool::Nav, "clear") => (
            true,
            r#"
local pins = WC.Use("pins")
if a.pins and not (pins and pins.clear and pins.clear("panel")) then return fail("Pins unavailable") end
WC.Aim.Release()
send({ok=true,pins=a.pins})"#,
        ),
        (Tool::Nav, "aim") if a.get("errand").is_some() => {
            helpers = PLACE;
            (true, AIM_ERRAND)
        }
        (Tool::Nav, "aim" | "pin") => {
            helpers = PLACE;
            if let Some((kind, id)) = ["npc", "object", "quest"].iter().find_map(|k| a.get(*k).map(|v| (*k, v))) {
                a["to"] = json!(format!("{kind}:{id}"));
            }
            if action == "pin" {
                (
                    true,
                    r#"
local p, result = resolve(a.to)
if not p or result.locationKind ~= "spot" then return fail("Pin requires a supported spot") end
local pins = WC.Use("pins")
if not (pins and pins.set and pins.set("panel",{{map=p.map,x=p.x,y=p.y,label=result.name}})) then
    return fail("Pins unavailable")
end
send(result)"#,
                )
            } else {
                (
                    true,
                    r#"
local p, result = resolve(a.to)
if not p or result.locationKind ~= "spot" then return fail("Aim requires a supported spot: "..tostring(result.locationKind)) end
if p.surfaces and not next(p.surfaces) then return fail("Destination floor unknown") end
result.outcome = WC.Aim.Set("panel",a.to or result.name,{p},result.name)
if result.outcome == "rejected" then return fail("Navigation rejected the destination") end
send(result)"#,
                )
            }
        }
        (Tool::Errand, "list") => (
            false,
            r#"
local E, out = WC.Errands, {}
for _, e in ipairs(E.List()) do
    if not a.plan or a.plan == e.plan then
        local s = E.State(e)
        out[#out+1] = {id=e.id,text=e.text,plan=e.plan,step=e.step,state=s.need,words=s.words,
            count=s.count,progress=E.Progress(e),failed=e.failed}
    end
end
send(out)"#,
        ),
        (Tool::Errand, "get") => (
            false,
            r#"
local E = WC.Errands
local e = E.Get(a.id)
if not e then return fail("No such errand") end
send({errand=e,state=E.State(e),where=E.Where(e),progress=E.Progress(e)})"#,
        ),
        (Tool::Errand, "add") => (
            true,
            r#"
local E = WC.Errands
local id, why = E.Add(a)
if not id then return fail(why) end
send({ok=true,id=id,errand="errand:"..id,where=E.Where(E.Get(id))})"#,
        ),
        (Tool::Errand, "edit") => {
            if a.as_object().unwrap().len() == 1 {
                return Err(io::Error::other("Supply fields to edit"));
            }
            if a.get("due") == Some(&Value::Null) {
                a["due"] = false.into()
            }
            (
                true,
                r#"
local id = a.id
a.id = nil
local ok, why = WC.Errands.Edit(id,a)
if not ok then return fail(why) end
send({ok=true})"#,
            )
        }
        (Tool::Errand, "remove") => (
            true,
            r#"
local ok, why = WC.Errands.Remove(a.id)
if not ok then return fail(why) end
send({ok=true})"#,
        ),
        (Tool::Errand, "aim") => {
            helpers = PLACE;
            (true, AIM_ERRAND)
        }
        (Tool::Errand, "route") => (
            true,
            r#"
local E = WC.Errands
local function finish(why)
    if why then return fail(why) end
    send(E.RouteText(a.plan))
end
local ok, why = E.Route(a.plan,true,{refusal=...,finish=finish})
if not ok then fail(why) end"#,
        ),
        (Tool::Cvar, "get" | "search") => (
            false,
            r#"
local out = {}
local function read(name)
    local value = C_CVar.GetCVar(name)
    if value == nil then return false end
    out[#out+1] = {name=name,value=value,default=C_CVar.GetCVarDefault(name)}
    return true
end
if a.query then
    local commands = C_Console and C_Console.GetAllCommands or ConsoleGetAllCommands
    if not commands then return fail("CVar search unavailable") end
    for _, row in ipairs(commands()) do
        local name = row.command
        if row.commandType == Enum.ConsoleCommandType.Cvar and name:lower():find(a.query:lower(),1,true) then read(name) end
        if #out == 30 then break end
    end
else
    for _, name in ipairs(a.names or {a.name}) do
        if not read(name) then return fail("Unknown CVar: "..name) end
    end
end
send(out)"#,
        ),
        (Tool::Cvar, "set") => {
            a["value"] = match &a["value"] {
                Value::Bool(b) => if *b { "1" } else { "0" }.into(),
                Value::Number(n) => n.to_string().into(),
                v => v.clone(),
            };
            if a["value"].as_str().unwrap().contains('\0') {
                return Err(io::Error::other("Invalid CVar value"));
            }
            (
                true,
                r#"
local name = a.name
local before = C_CVar.GetCVar(name)
if before == nil then return fail("Unknown CVar: "..name) end
local _, _, _, _, locked, secure, readonly = C_CVar.GetCVarInfo(name)
if locked ~= false or secure ~= false or readonly ~= false then return fail("Protected CVar: "..name) end
if before ~= a.value then C_CVar.SetCVar(name,a.value) end
local after = C_CVar.GetCVar(name)
if after ~= a.value then return fail("CVar refused: "..name.." (read back "..tostring(after)..")") end
send({name=name,before=before,after=after,ok=true,unchanged=before==after})"#,
            )
        }
        _ => unreachable!(),
    };
    let code = format!("local a = {}\n{helpers}\n{body}", lua(&a));
    Ok(if write {
        Write(format!("if InCombatLockdown() then return fail('Blocked in combat') elseif not ... then return fail('Live turn unavailable') end\n{code}"))
    } else {
        Read(code)
    })
}

fn response(bytes: Vec<u8>, look: bool) -> io::Result<String> {
    let text = String::from_utf8(bytes).map_err(io::Error::other)?;
    if text.starts_with("WAITING:") {
        return Err(io::Error::other("Blocked in combat"));
    }
    if look && text.starts_with("LOOK ") && !text.starts_with("LOOK refused:") {
        return Ok(text);
    }
    if let Some(value) = text.strip_prefix('=') {
        let parsed: Value = serde_json::from_str(value)?;
        return Ok(parsed.as_str().unwrap_or(value).to_string());
    }
    Err(io::Error::other(text.strip_prefix('!').unwrap_or(&text).to_string()))
}

impl Request {
    fn run(self) -> io::Result<String> {
        let (body, owner) = match self {
            Self::Pickup(ticket) => return turn::followups::pickup(&ticket),
            Self::Look(items) => return response(strip::look(items)?, true),
            Self::Read(body) => (body, None),
            Self::Write(body) => {
                let (_, _, lead, attempt) = turn::live_turn()?;
                (body, Some((lead, attempt)))
            }
        };
        response(strip::send(format!("{REPLY}\n{body}"), owner)?, false)
    }
}

pub(super) fn prepare(tool: Tool, args: Map<String, Value>) -> io::Result<Call> {
    let request = compile(tool, args)?;
    Ok(Box::new(move || request.run()))
}

#[cfg(test)]
mod tests;
