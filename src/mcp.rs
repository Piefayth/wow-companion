//! One JSON-RPC message per line. Resolve the running launch anew for each edit.
use std::io::{self, BufRead, Write};
use serde_json::{Map, Value, json};
use crate::{agent::{draft, panel}, compendium};

pub(crate) const SERVER: &str = "wow_companion";
const PANEL: &str = "panel_draft";
const CHAT: &str = "chat_draft";
const LOOKUP: &str = "compendium_lookup";
const SEARCH: &str = "compendium_search";

pub(crate) enum Tool { Draft(draft::Kind), Lookup, Search }

pub(crate) fn tool(server: &str, name: &str) -> Option<Tool> {
    match (server, name) {
        (SERVER, PANEL) => Some(Tool::Draft(draft::Panel)),
        (SERVER, CHAT) => Some(Tool::Draft(draft::Chat)),
        (SERVER, LOOKUP) => Some(Tool::Lookup),
        (SERVER, SEARCH) => Some(Tool::Search),
        _ => None,
    }
}

fn tools() -> Value {
    let mut page = panel::DEFINITIONS["page"].clone();
    page["$defs"] = panel::DEFINITIONS.clone();
    page["properties"]["replace"] = json!({"type":"boolean"});
    page["properties"]["clear"] = json!({"type":"boolean"});
    let kind = json!({"type":"string","enum":compendium::KINDS});
    json!({"tools":[
        {"name":PANEL, "inputSchema":page,
         "description":"Show findings now. Send only new sections or views and changed header fields. Use replace:true for a whole new page or clear:true alone to remove it. Finish with the full panel."},
        {"name":CHAT, "description":"Preview Markdown in Chat (16 KiB total). Supply text to replace, append:true with text to extend, or clear:true alone.",
         "inputSchema":{"type":"object","additionalProperties":false,"properties":{
             "text":{"type":"string"},"append":{"type":"boolean"},"clear":{"type":"boolean"}
         }}},
        {"name":LOOKUP, "description":"Read a bundled Compendium record. Forever player records win. Always disclose baseline_unverified facts.",
         "inputSchema":{"type":"object","additionalProperties":false,"required":["kind","id"],
         "properties":{"kind":kind,"id":{"type":"integer","minimum":1}}}},
        {"name":SEARCH, "description":"Find quests, NPCs, objects and items by name in the bundled Compendium.",
         "inputSchema":{"type":"object","additionalProperties":false,"required":["query"],
         "properties":{"query":{"type":"string","minLength":1},"kind":kind,"limit":{"type":"integer","minimum":1,"maximum":40,"default":15}}}}
    ]})
}

fn flag(args: &mut Map<String, Value>, key: &str) -> io::Result<bool> {
    match args.remove(key) {
        None => Ok(false),
        Some(Value::Bool(value)) => Ok(value),
        _ => Err(io::Error::other(format!("{key}: expected boolean"))),
    }
}

fn edit(kind: draft::Kind, mut args: Map<String, Value>) -> io::Result<&'static str> {
    let file = kind.current(None)?;
    let clear = flag(&mut args, "clear")?;
    if clear && !args.is_empty() { return Err(io::Error::other("use clear:true alone")) }
    match kind {
        draft::Chat if clear => {
            file.chat(None, false)?;
            Ok("Chat draft cleared")
        }
        draft::Chat => {
            let append = flag(&mut args, "append")?;
            let Some(Value::String(text)) = args.remove("text") else { return Err(io::Error::other("text: expected string")) };
            if let Some(key) = args.keys().next() { return Err(io::Error::other(format!("unknown field {key}"))) }
            file.chat(Some(&mut text.as_bytes()), append)?;
            Ok("Chat draft updated")
        }
        draft::Panel if clear => {
            file.replace_panel(None)?;
            Ok("Panel draft cleared")
        }
        draft::Panel => {
            let replace = flag(&mut args, "replace")?;
            if args.is_empty() { return Err(io::Error::other("supply panel fields")) }
            if let Some((key, _)) = args.iter().find(|(_, v)| v.is_null()) {
                return Err(io::Error::other(format!("panel.{key}: null is not a field value")))
            }
            if replace { file.replace_panel(Some(Value::Object(args)))? } else { file.add_panel(args)? }
            Ok("Panel draft updated")
        }
    }
}

fn reply(line: &str) -> Option<Value> {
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
    let result = match request["method"].as_str()? {
        "initialize" => {
            let version = match params["protocolVersion"].as_str() {
                Some(v @ ("2024-11-05" | "2025-03-26" | "2025-06-18")) => v,
                Some(_) => "2025-11-25",
                None => return Some(error(id, -32602, "Missing protocolVersion")),
            };
            json!({"protocolVersion":version,"capabilities":{"tools":{}},
                "serverInfo":{"name":SERVER,"version":env!("CARGO_PKG_VERSION")}})
        }
        "ping" => json!({}),
        "tools/list" => tools(),
        "tools/call" => {
            let Some(kind) = tool(SERVER, params["name"].as_str().unwrap_or_default()) else {
                return Some(error(id, -32602, "Unknown tool"))
            };
            let args = match args {
                Some(Value::Object(args)) => args,
                None => Map::new(),
                _ => return Some(error(id, -32602, "Expected tool arguments")),
            };
            let response = match kind {
                Tool::Draft(k) => edit(k, args).map(str::to_owned),
                Tool::Lookup => compendium::lookup(args).map(|v| v.to_string()),
                Tool::Search => compendium::search(args).map(|v| v.to_string()),
            };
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

fn run(input: impl BufRead, mut output: impl Write) -> io::Result<()> {
    for line in input.lines() {
        let line = line?;
        if line.trim().is_empty() { continue }
        if let Some(response) = reply(&line) {
            writeln!(output, "{response}")?;
            output.flush()?;
        }
    }
    Ok(())
}

pub(crate) fn serve() -> io::Result<()> {
    run(io::stdin().lock(), io::stdout().lock())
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
{"jsonrpc":"2.0","id":"last","method":"ping"}"#.as_slice(), &mut output).unwrap();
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
    assert_eq!(tools.len(), 4);
    for tool in tools {
        assert!(self::tool(SERVER, tool["name"].as_str().unwrap()).is_some());
        let schema = &tool["inputSchema"];
        assert_eq!(schema["additionalProperties"], false);
        assert!(schema["properties"].get("slot").is_none());
    }
    let schema = &tools[0]["inputSchema"];
    assert_eq!(schema["$defs"], *panel::DEFINITIONS);
    assert_eq!(schema["properties"]["sections"]["items"]["$ref"], "#/$defs/section");
    assert_eq!(schema["properties"]["views"]["items"]["$ref"], "#/$defs/view");
    assert_eq!(tools[1]["inputSchema"]["properties"]["text"]["type"], "string");
}
