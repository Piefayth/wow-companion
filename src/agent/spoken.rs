//! The schema the agent answers in (`say`, `steps`, `look`, `fresh`) and the
//! translation of each step into what the addon's dispatch accepts.

use std::io;

use serde_json::Value;

use crate::message::Msg;

/// The answer's shape, as one line: an npm install's claude.cmd is a batch file, and
/// Rust refuses a batch file an argument holding a line break (and cmd.exe caps a
/// command line at 8,191 chars, so a `panel` step carries its structured JSON payload
/// in `panel`, parsed and validated by `panel_inbox` below).
pub(super) fn schema() -> String {
    serde_json::json!({
      "type": "object",
      "properties": {
        "say":   { "type": "string" },
        "look":  { "type": "boolean" },
        "fresh": { "type": "boolean" },
        "steps": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "kind":  { "type": "string", "enum": ["chat", "send", "macro", "press", "reload", "bar", "lua", "module", "panel"] },
              "text":  { "type": "string" },
              "name":  { "type": "string" },
              "body":  { "type": "string" },
              "label": { "type": "string" },
              "macro": { "type": "string" },
              "slot":  { "type": "integer" },
              "what":  { "type": "string", "enum": ["spell", "macro", "item", "empty"] },
              "holds": { "type": "string" },
              "code":  { "type": "string" },
              "remove": { "type": "boolean" },
              "times": { "type": "integer" },
              "title": { "type": "string" },
              "close": { "type": "boolean" },
              "panel": { "type": "string" }
            },
            "required": ["kind"],
            "additionalProperties": false
          }
        }
      },
      "required": ["say", "steps"],
      "additionalProperties": false
    })
    .to_string()
}

/// What the model decided, already checked against what the addon accepts.
pub struct Spoken {
    /// the line to show in the companion window
    pub say: String,
    /// the steps to deliver, or None when nothing should change in game
    pub inbox: Option<Msg>,
    /// the agent wants to see its steps' results: call it again after the reload
    pub look: bool,
    /// the player asked to start this conversation over: after this answer it
    /// begins anew
    pub fresh: bool,
    /// `module` steps, stored in modules/ before sending: name, and code or None
    /// to remove (src/modules.rs)
    pub modules: Vec<(String, Option<String>)>,
    /// the request ran out of steps before answering: nothing to deliver, the
    /// conversation can be told to carry on
    pub out_of_steps: bool,
}

/// The answer's fields (`say`, `steps`, `look`, `fresh`) as what the game is sent, each
/// step checked against what the addon's dispatch accepts.
pub(super) fn spoken(command: &Value) -> io::Result<Spoken> {
    let say = field(command, "say")?.to_string();
    let steps = match command.get("steps") {
        Some(Value::Array(steps)) => steps.as_slice(),
        None => &[],
        Some(other) => return Err(io::Error::other(format!("steps isn't a list: {other}"))),
    };
    let buttons = steps
        .iter()
        .filter(|step| matches!(step.get("kind").and_then(Value::as_str), Some("press" | "reload")))
        .count();
    if buttons > 1 {
        return Err(io::Error::other("more than one button in one answer; only one can be offered"));
    }
    let mut built = steps.iter().map(step_inbox).collect::<io::Result<Vec<Msg>>>()?;
    let modules = steps
        .iter()
        .filter(|step| step.get("kind").and_then(Value::as_str) == Some("module"))
        .filter_map(|step| {
            let name = step.get("name").and_then(Value::as_str)?.to_string();
            let removed = step.get("remove").and_then(Value::as_bool) == Some(true);
            let code = if removed { None } else { step.get("code").and_then(Value::as_str).map(str::to_string) };
            Some((name, code))
        })
        .collect();
    let look = command.get("look").and_then(Value::as_bool) == Some(true);
    let fresh = command.get("fresh").and_then(Value::as_bool) == Some(true);
    // an answer's button replaces its conversation's last; one without a button takes
    // the last away (a Reload left standing was pressed after the answer asked for no
    // reload, 2026-11-28). Looking needs a reload, and a reload needs the player's press.
    if buttons == 0 {
        built.push(Msg::new(if look { "reload" } else { "unoffer" }));
    }
    // several steps still ride in one message: one bell, applied in order
    let inbox = match built.len() {
        0 => None,
        1 => built.pop(),
        _ => Some(Msg::new("batch").list("steps", built)),
    };
    Ok(Spoken { say, inbox, look, fresh, modules, out_of_steps: false })
}

/// One step as the message the addon's dispatch accepts.
fn step_inbox(command: &Value) -> io::Result<Msg> {
    Ok(match field(command, "kind")? {
        "chat" => crate::message::chat_line(field(command, "text")?),
        "send" => {
            let send = Msg::new("send").text("text", field(command, "text")?);
            match command.get("label").and_then(Value::as_str) {
                Some(label) => send.text("label", label),
                None => send,
            }
        }
        "macro" => Msg::new("macro").text("name", field(command, "name")?).text("body", field(command, "body")?),
        "press" => {
            let press = Msg::new("press").text("label", field(command, "label")?).text("macro", field(command, "macro")?);
            // how many presses the button lasts; 0 keeps it until the next answer
            match command.get("times").and_then(Value::as_i64) {
                Some(times) => press.int("times", times.max(0)),
                None => press,
            }
        }
        "reload" => Msg::new("reload"),
        "lua" => Msg::new("lua").text("code", field(command, "code")?),
        "module" => {
            let module = Msg::new("module").text("name", field(command, "name")?);
            if command.get("remove").and_then(Value::as_bool) == Some(true) {
                module.flag("remove", true)
            } else {
                module.text("code", field(command, "code")?)
            }
        }
        "bar" => {
            let slot = command
                .get("slot")
                .and_then(Value::as_u64)
                .filter(|slot| (1..=1024).contains(slot))
                .ok_or_else(|| io::Error::other(format!("no usable slot in {command}")))?;
            let what = field(command, "what")?;
            let name = if what == "empty" { "" } else { field(command, "name")? };
            // what the agent believes the slot holds; the addon refuses a slot holding
            // anything else (Steps.lua), and one without it
            let bar = Msg::new("bar").int("slot", slot).text("what", what).text("name", name);
            match command.get("holds").and_then(Value::as_str) {
                Some(holds) => bar.text("holds", holds),
                None => bar,
            }
        }
        "panel" => panel_inbox(command)?,
        other => return Err(io::Error::other(format!("unknown kind {other:?}"))),
    })
}

fn opt_text(msg: Msg, v: &Value, key: &'static str) -> Msg {
    match v.get(key).and_then(Value::as_str) {
        Some(s) => msg.text(key, s),
        None => msg,
    }
}

fn opt_int(msg: Msg, v: &Value, key: &'static str) -> Msg {
    match v.get(key).and_then(Value::as_i64) {
        Some(n) => msg.int(key, n),
        None => msg,
    }
}

fn opt_num(msg: Msg, v: &Value, key: &'static str) -> Msg {
    match v.get(key) {
        Some(Value::Number(n)) => {
            if let Some(i) = n.as_i64() {
                msg.int(key, i)
            } else if let Some(f) = n.as_f64() {
                msg.float(key, f)
            } else {
                msg
            }
        }
        _ => msg,
    }
}

fn opt_bool(msg: Msg, v: &Value, key: &'static str) -> Msg {
    match v.get(key).and_then(Value::as_bool) {
        Some(b) => msg.flag(key, b),
        None => msg,
    }
}

fn opt_id(msg: Msg, v: &Value, key: &'static str) -> Msg {
    match v.get(key) {
        Some(Value::Number(n)) => n.as_i64().map(|i| msg.clone().int(key, i)).unwrap_or(msg),
        Some(Value::String(s)) => msg.text(key, s),
        _ => msg,
    }
}

fn place_msg(v: &Value) -> Msg {
    let mut m = Msg::table();
    m = opt_text(m, v, "to");
    m = opt_int(m, v, "map");
    m = opt_num(m, v, "x");
    m = opt_num(m, v, "y");
    m = opt_text(m, v, "name");
    m
}

fn page_fields(mut msg: Msg, body: &Value, depth: u8) -> io::Result<Msg> {
    msg = opt_text(msg, body, "to");
    msg = opt_text(msg, body, "part");
    if let Some(secs) = body.get("sections").and_then(Value::as_array) {
        let built = secs.iter().map(|s| section_msg(s, depth)).collect::<io::Result<Vec<Msg>>>()?;
        msg = msg.list("sections", built);
    }
    if let Some(views) = body.get("views").and_then(Value::as_array) {
        let mut built = Vec::with_capacity(views.len());
        for v in views {
            let label = field(v, "label")?;
            let mut vm = Msg::table().text("label", label);
            vm = opt_text(vm, v, "to");
            vm = opt_text(vm, v, "part");
            if let Some(secs) = v.get("sections").and_then(Value::as_array) {
                let built_secs = secs.iter().map(|s| section_msg(s, depth)).collect::<io::Result<Vec<Msg>>>()?;
                vm = vm.list("sections", built_secs);
            }
            built.push(vm);
        }
        msg = msg.list("views", built);
    }
    Ok(msg)
}

fn section_msg(s: &Value, depth: u8) -> io::Result<Msg> {
    let ty = field(s, "type")?;
    let mut m = Msg::table().text("type", ty);
    m = opt_text(m, s, "label");
    m = opt_text(m, s, "to");
    m = opt_text(m, s, "part");
    m = opt_int(m, s, "map");
    m = opt_bool(m, s, "route");
    m = opt_int(m, s, "item");
    m = opt_text(m, s, "house");
    m = opt_text(m, s, "span");
    m = opt_int(m, s, "line");
    m = opt_text(m, s, "plan");
    if let Some(arr) = s.get("marks").and_then(Value::as_array) {
        let items = arr.iter().map(|k| {
            let mut r = Msg::table();
            r = opt_text(r, k, "to");
            r = opt_num(r, k, "x");
            r = opt_num(r, k, "y");
            r = opt_text(r, k, "label");
            r = opt_text(r, k, "note");
            r
        }).collect();
        m = m.list("marks", items);
    }
    if let Some(arr) = s.get("areas").and_then(Value::as_array) {
        let items = arr.iter().map(|a| {
            let mut r = Msg::table();
            r = opt_text(r, a, "label");
            r = opt_num(r, a, "x");
            r = opt_num(r, a, "y");
            r = opt_num(r, a, "radius");
            r = opt_num(r, a, "x0");
            r = opt_num(r, a, "y0");
            r = opt_num(r, a, "x1");
            r = opt_num(r, a, "y1");
            r = opt_text(r, a, "tone");
            r
        }).collect();
        m = m.list("areas", items);
    }
    if let Some(arr) = s.get("entries").and_then(Value::as_array) {
        let mut items = Vec::with_capacity(arr.len());
        for e in arr {
            let mut r = Msg::table();
            r = opt_text(r, e, "to");
            r = opt_int(r, e, "map");
            r = opt_num(r, e, "x");
            r = opt_num(r, e, "y");
            r = opt_text(r, e, "label");
            r = opt_text(r, e, "detail");
            r = opt_text(r, e, "note");
            r = opt_text(r, e, "macro");
            r = opt_bool(r, e, "cost");
            if depth < 4 {
                if let Some(sub) = e.get("page").filter(|v| v.is_object()) {
                    let mut pm = Msg::table();
                    pm = opt_text(pm, sub, "title");
                    pm = page_fields(pm, sub, depth + 1)?;
                    r = r.msg("page", pm);
                }
            }
            items.push(r);
        }
        m = m.list("entries", items);
    }
    if let Some(arr) = s.get("items").and_then(Value::as_array) {
        let texts = arr.iter().filter_map(|v| v.as_str().map(str::to_string)).collect();
        m = m.texts("items", texts);
    }
    if let Some(arr) = s.get("metrics").and_then(Value::as_array) {
        let texts = arr.iter().filter_map(|v| v.as_str().map(str::to_string)).collect();
        m = m.texts("metrics", texts);
    }
    if let Some(arr) = s.get("steps").and_then(Value::as_array) {
        let items = arr.iter().map(|st| {
            let mut r = Msg::table();
            r = opt_text(r, st, "to");
            r = opt_int(r, st, "need");
            r = opt_int(r, st, "map");
            r = opt_num(r, st, "x");
            r = opt_num(r, st, "y");
            r = opt_text(r, st, "label");
            r = opt_text(r, st, "note");
            r = opt_text(r, st, "macro");
            r = opt_bool(r, st, "cost");
            r
        }).collect();
        m = m.list("steps", items);
    }
    if let Some(arr) = s.get("values").and_then(Value::as_array) {
        let items = arr.iter().map(|val| {
            let mut r = Msg::table();
            r = opt_text(r, val, "kind");
            r = opt_id(r, val, "id");
            r = opt_int(r, val, "need");
            r = opt_int(r, val, "target");
            r = opt_int(r, val, "map");
            r = opt_num(r, val, "x");
            r = opt_num(r, val, "y");
            r = opt_text(r, val, "house");
            r = opt_text(r, val, "label");
            r
        }).collect();
        m = m.list("values", items);
    }
    if let Some(arr) = s.get("buttons").and_then(Value::as_array) {
        let items = arr.iter().map(|b| {
            let mut r = Msg::table();
            r = opt_text(r, b, "label");
            r = opt_text(r, b, "detail");
            r = opt_text(r, b, "macro");
            r = opt_bool(r, b, "cost");
            r = opt_int(r, b, "times");
            if let Some(g) = b.get("guide").filter(|v| v.is_object()) { r = r.msg("guide", place_msg(g)); }
            if let Some(p) = b.get("pin").filter(|v| v.is_object()) { r = r.msg("pin", place_msg(p)); }
            r = opt_text(r, b, "to");
            r = opt_bool(r, b, "open_tab");
            r
        }).collect();
        m = m.list("buttons", items);
    }
    if let Some(arr) = s.get("rows").and_then(Value::as_array) {
        let items = arr.iter().map(|row| {
            let mut r = Msg::table();
            r = opt_text(r, row, "key");
            r = opt_text(r, row, "value");
            r = opt_text(r, row, "tone");
            r
        }).collect();
        m = m.list("rows", items);
    }
    Ok(m)
}

fn panel_inbox(command: &Value) -> io::Result<Msg> {
    let parsed_body: Option<Value> = match command.get("panel").and_then(Value::as_str) {
        Some(raw) if !raw.trim().is_empty() => Some(
            serde_json::from_str(raw)
                .map_err(|err| io::Error::other(format!("panel JSON invalid: {err}")))?,
        ),
        _ => None,
    };
    let body = parsed_body.as_ref().unwrap_or(command);
    let mut msg = Msg::new("panel");
    msg = opt_text(msg, command, "title");
    if !msg.has("title") {
        msg = opt_text(msg, body, "title");
    }
    if command.get("close").and_then(Value::as_bool) == Some(true)
        || body.get("close").and_then(Value::as_bool) == Some(true)
    {
        return Ok(msg.flag("close", true));
    }
    page_fields(msg, body, 0)
}

fn field<'a>(command: &'a Value, name: &str) -> io::Result<&'a str> {
    command
        .get(name)
        .and_then(Value::as_str)
        .ok_or_else(|| io::Error::other(format!("no {name} in {command}")))
}

#[cfg(test)]
mod tests {
    /// Replay an actual agent answer through the same serializer that feeds the addon.
    #[test]
    #[ignore = "reads WC_PANEL_ANSWER from disk"]
    fn serialize_panel_answer() {
        let path = std::env::var_os("WC_PANEL_ANSWER").expect("set WC_PANEL_ANSWER to an answer.json");
        let raw = std::fs::read_to_string(path).unwrap();
        let command = serde_json::from_str(raw.trim_start_matches('\u{feff}')).unwrap();
        let answer = super::spoken(&command).unwrap();
        println!("INBOX {}", answer.inbox.map_or_else(|| "nil".into(), |msg| msg.lua()));
    }

    /// A bar step carries what the agent believes the slot holds to the addon, which
    /// refuses a slot holding anything else (Steps.lua; tools/test_bar_step.py).
    #[test]
    fn a_bar_step_carries_what_the_slot_holds() {
        let step = serde_json::json!({ "kind": "bar", "slot": 25, "what": "spell", "name": "Wrath", "holds": "macro Forms" });
        let lua = super::step_inbox(&step).unwrap().lua();
        assert!(lua.contains("macro Forms") && lua.contains("Wrath"), "{lua}");
        let bare = serde_json::json!({ "kind": "bar", "slot": 25, "what": "empty" });
        assert!(!super::step_inbox(&bare).unwrap().has("holds"));
    }

    #[test]
    fn a_panel_step_serializes_addresses_sections_views_and_close() {
        let direct = serde_json::json!({ "kind": "panel", "panel": r#"{"to":"item:8170"}"# });
        assert_eq!(super::step_inbox(&direct).unwrap().lua(), r#"{ kind = "panel", to = "item:8170" }"#);

        let payload = serde_json::json!({
            "sections": [
                { "type": "page", "to": "npc:11735" },
                { "type": "map", "map": 1451, "route": true, "marks": [{ "to": "npc:15170" }, { "x": 51.5, "y": 38.2, "label": "Camp" }] },
                { "type": "compare", "items": ["item:8170", "item:14047"], "metrics": ["price", "bags"] },
                { "type": "list", "label": "OPTIONS", "entries": [
                    { "label": "Silithus loop", "detail": "Scorpids", "page": { "title": "Silithus loop", "to": "zone:1451" } }
                ] },
                { "type": "actions", "buttons": [
                    { "label": "Target", "macro": "/target Rutgar", "reply": "ignored", "send": "ignored" },
                    { "label": "Posts", "to": "counter:posts", "open_tab": true }
                ] }
            ]
        }).to_string();
        let step = serde_json::json!({ "kind": "panel", "title": "Silithus", "panel": payload });
        let lua = super::step_inbox(&step).unwrap().lua();
        assert!(lua.contains(r#"kind = "panel""#) && lua.contains(r#"to = "npc:11735""#) && lua.contains("51.5") && lua.contains(r#"to = "zone:1451""#), "{lua}");
        assert!(!lua.contains("reply") && !lua.contains("ignored") && !lua.contains("choices"), "talk-back fields must not serialize: {lua}");

        let close = serde_json::json!({ "kind": "panel", "close": true });
        assert_eq!(super::step_inbox(&close).unwrap().lua(), r#"{ kind = "panel", close = true }"#);
    }
}
