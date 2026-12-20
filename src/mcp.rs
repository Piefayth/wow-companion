//! One registry for discovery, dispatch and activity.
use std::io::{self, BufRead, Write};
use serde_json::{Map, Value, json};
use crate::{compendium, turn::draft, wire::panel};

pub(crate) const SERVER: &str = "wow_companion";
pub(crate) use dev::SERVER as DEV_SERVER;
pub(crate) mod dev;
mod item_info;
mod live;
mod gear;
mod research;
mod screenshot;

#[derive(Clone, Copy)]
pub(crate) enum Tool {
    Draft(draft::Kind), Lookup, Search, Item, Harvest, Recipe, Combat, Market, Gear, Economy, Journal,
    Game, Nav, Errand, Cvar, Pickup, Screenshot,
}

const TOOLS: &[(&str, Tool)] = &[
    ("panel_draft", Tool::Draft(draft::Panel)),
    ("chat_draft", Tool::Draft(draft::Chat)),
    ("compendium_lookup", Tool::Lookup),
    ("compendium_search", Tool::Search),
    ("item_info", Tool::Item),
    ("harvest_query", Tool::Harvest),
    ("recipe_lookup", Tool::Recipe),
    ("creature_combat", Tool::Combat),
    ("market_query", Tool::Market),
    ("gear_find", Tool::Gear),
    ("economy_plan", Tool::Economy),
    ("journal_query", Tool::Journal),
    ("game_read", Tool::Game),
    ("nav_tool", Tool::Nav),
    ("errand_tool", Tool::Errand),
    ("cvar_tool", Tool::Cvar),
    ("pickup_followups", Tool::Pickup),
    ("take_screenshot", Tool::Screenshot),
];

pub(crate) fn tool(server: &str, name: &str) -> Option<Tool> {
    if server != SERVER { return None }
    TOOLS.iter().find(|(key, _)| *key == name).map(|&(_, tool)| tool)
}

fn definition(&(name, tool): &(&str, Tool)) -> Value {
    let kind = || json!({"type":"string","enum":compendium::KINDS});
    let (description, schema) = match tool {
        Tool::Draft(draft::Panel) => ("Update a live panel (optional conversation). Pass to, sections (text, summary, table, timeline, widget, facts, plan, list, actions, map, chart, live, compare, page), views, or keyed patch ops; replace:true switches, clear:true closes.", panel::edit_schema()),
        Tool::Draft(draft::Chat) => ("Preview Markdown in Chat (16 KiB total). Supply text to replace, append:true with text to extend, or clear:true alone.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "text":{"type":"string"},"append":{"type":"boolean"},"clear":{"type":"boolean"}
            }})),
        Tool::Lookup => {
            let fields = json!({"kind":kind(),"id":{"type":"integer","minimum":1,"maximum":u32::MAX}});
            ("Look up kind + id or up to 20 items. Disclose baseline_unverified facts. truncated maps shortened arrays to original counts.",
                json!({"type":"object","additionalProperties":false,
                    "properties":{"kind":fields["kind"],"id":fields["id"],"items":{"type":"array","minItems":1,
                        "maxItems":compendium::BATCH,"items":{"type":"object","additionalProperties":false,
                        "required":["kind","id"],"properties":fields}}}}))
        }
        Tool::Search => ("Find quests, NPCs, objects and items by name in the bundled Compendium.",
            json!({"type":"object","additionalProperties":false,"required":["query"],
                "properties":{"query":{"type":"string","minLength":1},"kind":kind(),"limit":{"type":"integer","minimum":1,"maximum":40,"default":15}}})),
        Tool::Item => item_info::definition(),
        Tool::Game | Tool::Nav | Tool::Errand | Tool::Cvar | Tool::Pickup => live::definition(tool),
        Tool::Gear => gear::definition(),
        Tool::Screenshot => screenshot::definition(),
        _ => research::definition(tool),
    };
    let title = match tool {
        Tool::Draft(draft::Panel) => "Draft panel", Tool::Draft(draft::Chat) => "Draft chat",
        Tool::Lookup => "Look up records", Tool::Search => "Search Compendium",
        Tool::Item => "Inspect items", Tool::Harvest => "Read observations", Tool::Recipe => "Find recipes",
        Tool::Combat => "Read combat records", Tool::Market => "Query market", Tool::Gear => "Find usable gear",
        Tool::Economy => "Plan economy",
        Tool::Journal => "Manage journal", Tool::Game => "Read live game", Tool::Nav => "Navigate",
        Tool::Errand => "Manage errands", Tool::Cvar => "Inspect or set CVars",
        Tool::Pickup => "Pick up follow-ups", Tool::Screenshot => "Capture WoW screenshot",
    };
    // Hints cover every action. Screenshots create a new PNG on each call.
    let destructive = matches!(tool, Tool::Draft(_) | Tool::Nav | Tool::Errand | Tool::Cvar | Tool::Journal | Tool::Pickup);
    let read_only = !destructive && !matches!(tool, Tool::Screenshot);
    let open = matches!(tool, Tool::Harvest | Tool::Game | Tool::Nav | Tool::Errand | Tool::Cvar | Tool::Screenshot);
    json!({"name":name,"description":description,"inputSchema":schema,"annotations":{
        "title":title,"readOnlyHint":read_only,"destructiveHint":destructive,
        "idempotentHint":read_only || matches!(tool, Tool::Cvar),"openWorldHint":open
    }})
}

pub(crate) fn tools() -> Value {
    json!({"tools":TOOLS.iter().map(definition).collect::<Vec<_>>()})
}

const HOUSE: &str = "Horde, Alliance or Neutral (case-insensitive)";

fn house(value: &str) -> Option<&'static str> {
    ["Horde", "Alliance", "Neutral"].into_iter().find(|h| h.eq_ignore_ascii_case(value))
}

fn flag(args: &mut Map<String, Value>, key: &str) -> io::Result<bool> {
    match args.remove(key) {
        None => Ok(false),
        Some(Value::Bool(value)) => Ok(value),
        _ => Err(io::Error::other(format!("{key}: expected boolean"))),
    }
}

type Call = Box<dyn FnOnce() -> io::Result<String>>;

impl Tool {
    /// Hooks validate arguments without executing the call.
    pub(crate) fn prepare(self, arguments: Value) -> io::Result<Call> {
        let Value::Object(args) = arguments else { return Err(io::Error::other("Expected tool arguments")) };
        match self {
            Tool::Draft(kind) => edit(kind, args),
            Tool::Screenshot => screenshot::prepare(args),
            Tool::Lookup => Ok(Box::new(compendium::lookup(args, LIMIT)?)),
            Tool::Search => Ok(Box::new(compendium::search(args)?)),
            Tool::Item => item_info::prepare(args),
            Tool::Game | Tool::Nav | Tool::Errand | Tool::Cvar | Tool::Pickup => live::prepare(self, args),
            Tool::Gear => gear::prepare(args),
            _ => research::prepare(self, args),
        }
    }
}

fn edit(kind: draft::Kind, mut args: Map<String, Value>) -> io::Result<Call> {
    let clear = flag(&mut args, "clear")?;
    let conversation = if matches!(kind, draft::Panel) {
        match args.remove("conversation") {
            None => None,
            Some(Value::String(s)) if !s.trim().is_empty() => Some(s),
            _ => return Err(io::Error::other("conversation: expected non-empty string")),
        }
    } else {
        None
    };
    if clear && !args.is_empty() { return Err(io::Error::other("use clear:true alone")) }
    match kind {
        draft::Chat => {
            let append = flag(&mut args, "append")?;
            let text = match args.remove("text") {
                Some(Value::String(text)) => Some(text),
                None if clear => None,
                _ => return Err(io::Error::other("text: expected string")),
            };
            if let Some(key) = args.keys().next() { return Err(io::Error::other(format!("unknown field {key}"))) }
            Ok(Box::new(move || {
                let file = kind.current(None)?;
                if let Some(text) = text {
                    file.chat(Some(&mut text.as_bytes()), append)?;
                    Ok("Chat draft updated".into())
                } else {
                    file.chat(None, false)?;
                    Ok("Chat draft cleared".into())
                }
            }))
        }
        draft::Panel => {
            let replace = flag(&mut args, "replace")?;
            let patch = match args.remove("patch") {
                None => None,
                Some(Value::Array(ops)) if !ops.is_empty() => Some(ops),
                Some(Value::Array(_)) => return Err(io::Error::other("patch: expected at least one operation")),
                Some(_) => return Err(io::Error::other("patch: expected an array of operations")),
            };
            if replace && patch.is_some() {
                return Err(io::Error::other("cannot combine patch with replace:true"));
            }
            if !clear && patch.is_none() && args.is_empty() { return Err(io::Error::other("supply panel fields")) }
            for (key, value) in &args {
                match key.as_str() {
                    "title" | "lead" if value.is_string() => (),
                    "to" | "part" if patch.is_none() && value.is_string() => (),
                    "sections" | "views" if patch.is_none() && value.is_array() => (),
                    _ => return Err(io::Error::other(format!("Invalid panel field {key}"))),
                }
            }
            if let Some(ref target) = conversation {
                if crate::typed::conversation(target).is_none() {
                    return Err(io::Error::other("unknown conversation"));
                }
            }
            Ok(Box::new(move || {
                let store = draft::panel_target(conversation.as_deref())?;
                let source = store.explicit();
                if clear {
                    store.replace(source, None)?;
                    return Ok("Panel cleared".into())
                }
                if let Some(ops) = patch {
                    store.patch(source, args, ops)?;
                } else if replace {
                    store.replace(source, Some(Value::Object(args)))?;
                } else {
                    store.add(source, args)?;
                }
                Ok("Panel updated".into())
            }))
        }
    }
}

pub(crate) const LIMIT: usize = 64 * 1024;
const SCRIPT_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);

fn run_tool(command: &std::process::Command, timeout: std::time::Duration) -> io::Result<String> {
    let (code, bytes) = wow_companion_settings::platform::capture(command, timeout, LIMIT as u64 + 1,
        crate::runs::EACH_GB << 30, crate::runs::TOTAL_GB << 30)?;
    result(code, &bytes)
}

fn result(code: u32, bytes: &[u8]) -> io::Result<String> {
    let mut text = String::from_utf8_lossy(bytes);
    if bytes.len() > LIMIT {
        const TAIL: &str = "\n[truncated]";
        let mut end = LIMIT - TAIL.len();
        while !text.is_char_boundary(end) { end -= 1; }
        text = format!("{}{TAIL}", &text[..end]).into();
    }
    let mut text = text.trim_end().to_owned();
    if code == 0 { return Ok(text) }
    if text.is_empty() { text = format!("Tool exited with code {code}"); }
    Err(io::Error::other(text))
}

fn reply(line: &str, dev: bool) -> Option<Value> {
    let error = |id: &Value, code: i32, message: &str| json!({"jsonrpc":"2.0","id":id,"error":{"code":code,"message":message}});
    let Ok(mut request) = serde_json::from_str::<Value>(line) else {
        return Some(error(&Value::Null, -32700, "Parse error"))
    };
    if request["jsonrpc"] != "2.0" || !request["method"].is_string() {
        return Some(error(&Value::Null, -32600, "Invalid request"))
    }
    let args = request.pointer_mut("/params/arguments").map(Value::take);
    let params = &request["params"];
    let id = request.get("id")?; // Notifications never invoke tools or receive replies.
    if !id.is_number() && !id.is_string() { return Some(error(&Value::Null, -32600, "Invalid request")) }
    let server = if dev { DEV_SERVER } else { SERVER };
    let result = match request["method"].as_str()? {
        "initialize" => {
            let version = match params["protocolVersion"].as_str() {
                Some(v @ ("2024-11-05" | "2025-03-26" | "2025-06-18")) => v,
                Some(_) => "2025-11-25",
                None => return Some(error(id, -32602, "Missing protocolVersion")),
            };
            let instructions = if dev {
                "Developer tools for this checkout. Run wc-dev verify from the shell."
            } else {
                "panel_draft updates any conversation's live in-game panel anytime (optional conversation key/name, even when idle; replace:true switches layout; clear:true closes; patch applies keyed upsert/remove/widget_data ops in place). Sections: text, summary, table, timeline, widget, facts (rows: text|ratio|count|percent|money|date|change|none|thing), plan (steps with state/progress/body/page), list (entries including plain text rows), actions (buttons), map, chart, live, compare, page. chat_draft streams Markdown for the active turn only."
            };
            json!({"protocolVersion":version,"capabilities":{"tools":{}},
                "serverInfo":{"name":server,"version":env!("CARGO_PKG_VERSION")},
                "instructions":instructions})
        }
        "ping" => json!({}),
        "tools/list" => if dev {
            dev::tools(crate::conversation::Mode::caller(&wow_companion_settings::Settings::load()))
        } else { tools() },
        "tools/call" => {
            let name = params["name"].as_str().unwrap_or_default();
            let arguments = args.unwrap_or_else(|| json!({}));
            let prepared = if dev {
                let Some(kind) = dev::tool(DEV_SERVER, name) else {
                    return Some(error(id, -32602, "Unknown tool"))
                };
                kind.prepare(arguments)
            } else {
                let Some(kind) = tool(SERVER, name) else {
                    return Some(error(id, -32602, "Unknown tool"))
                };
                kind.prepare(arguments)
            };
            let response = prepared.and_then(|call| call());
            let (text, failed) = match response {
                Ok(text) => (text, false),
                Err(e) => (e.to_string(), true),
            };
            json!({"content":[{"type":"text","text":text}],"isError":failed})
        }
        _ => return Some(error(id, -32601, "Method not found")),
    };
    Some(json!({"jsonrpc":"2.0","id":id,"result":result}))
}

fn run(input: impl BufRead, mut output: impl Write, dev: bool) -> io::Result<()> {
    for line in input.lines() {
        let line = line?;
        if line.trim().is_empty() { continue }
        if let Some(response) = reply(&line, dev) {
            writeln!(output, "{response}")?;
            output.flush()?;
        }
    }
    Ok(())
}

pub(crate) fn serve() -> io::Result<()> {
    let served = run(io::stdin().lock(), io::stdout().lock(), false);
    screenshot::forget();
    served
}

pub(crate) fn serve_dev() -> io::Result<()> {
    crate::conversation::Mode::Dev.require(&wow_companion_settings::Settings::load())?;
    run(io::stdin().lock(), io::stdout().lock(), true)
}

#[test]
fn messages_are_framed_and_notifications_are_silent() {
    let mut output = Vec::new();
    run(br#"
{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","method":"tools/call","params":{"name":"panel_draft","arguments":{"clear":true}}}
{
[]
{"jsonrpc":"2.0","method":"unknown","id":4}
{"jsonrpc":"2.0","method":"tools/call","id":5,"params":{"name":"unknown"}}
{"jsonrpc":"2.0","id":"last","method":"ping"}"#.as_slice(), &mut output, false).unwrap();
    let replies: Vec<Value> = output.as_slice().lines().map(|line| serde_json::from_str(&line.unwrap()).unwrap()).collect();
    assert_eq!(replies.len(), 6);
    assert_eq!(replies[0]["result"]["protocolVersion"], "2025-06-18");
    assert_eq!(replies[0]["result"]["capabilities"], json!({"tools":{}}));
    for (r, code) in replies[1..5].iter().zip([-32700,-32600,-32601,-32602]) {
        assert_eq!(r["error"]["code"], code);
    }
    assert_eq!(replies[5], json!({"jsonrpc":"2.0","id":"last","result":{}}));
}

#[test]
fn tools_expose_the_panel_grammar_without_a_target() {
    let list = tools();
    let tools = list["tools"].as_array().unwrap();
    assert_eq!(tools.len(), TOOLS.len());
    for tool in tools {
        assert!(self::tool(SERVER, tool["name"].as_str().unwrap()).is_some());
        let schema = &tool["inputSchema"];
        assert_eq!(schema["additionalProperties"], false);
        assert!(schema["properties"].get("slot").is_none());
    }
    let schema = &tools[0]["inputSchema"];
    for (name, def) in panel::DEFINITIONS.as_object().unwrap() {
        assert_eq!(&schema["$defs"][name], def);
    }
    assert!(schema["$defs"]["patch_op"]["anyOf"].as_array().unwrap().len() == 7);
    assert_eq!(schema["properties"]["conversation"]["type"], "string");
    assert_eq!(schema["properties"]["sections"]["items"]["$ref"], "#/$defs/section");
    assert_eq!(schema["properties"]["views"]["items"]["$ref"], "#/$defs/view");
    assert_eq!(schema["properties"]["patch"]["items"]["$ref"], "#/$defs/patch_op");
    assert_eq!(tools[1]["inputSchema"]["properties"]["text"]["type"], "string");
}

#[test]
fn panel_draft_patch_rejects_conflicting_flags_and_accepts_valid_ops() {
    let tool = Tool::Draft(draft::Panel);
    let op = json!([{"op":"upsert_section","section":{"kind":"text","id":"s1","body":"Hi"}}]);
    assert!(tool.prepare(json!({"patch":op,"title":"Desk","lead":"Live"})).is_ok());
    assert!(tool.prepare(json!({"patch":op})).is_ok());
    assert!(tool.prepare(json!({"patch":op,"clear":true})).is_err());
    assert!(tool.prepare(json!({"patch":op,"replace":true})).is_err());
    assert!(tool.prepare(json!({"patch":[]})).is_err());
    assert!(tool.prepare(json!({"patch":"bad"})).is_err());
    assert!(tool.prepare(json!({"patch":op,"sections":[]})).is_err());
    assert!(tool.prepare(json!({"patch":op,"to":"item:1"})).is_err());
}

#[test]
fn player_and_dev_servers_are_isolated() {
    let mut player_out = Vec::new();
    run(br#"
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"dev_impact"}}"#.as_slice(), &mut player_out, false).unwrap();
    let player: Vec<Value> = player_out.as_slice().lines().map(|l| serde_json::from_str(&l.unwrap()).unwrap()).collect();
    assert_eq!(player[0]["result"]["serverInfo"]["name"], SERVER);
    assert_eq!(player[1]["error"]["code"], -32602);

    let mut dev_out = Vec::new();
    run(br#"
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"panel_draft","arguments":{"clear":true}}}"#.as_slice(), &mut dev_out, true).unwrap();
    let dev: Vec<Value> = dev_out.as_slice().lines().map(|l| serde_json::from_str(&l.unwrap()).unwrap()).collect();
    assert_eq!(dev[0]["result"]["serverInfo"]["name"], DEV_SERVER);
    let names: Vec<_> = dev[1]["result"]["tools"].as_array().unwrap().iter().map(|t| &t["name"]).collect();
    assert_eq!(names, ["dev_impact", "dev_triage", "dev_load", "dev_harvest_archive"]);
    assert_eq!(dev[2]["error"]["code"], -32602);
}
