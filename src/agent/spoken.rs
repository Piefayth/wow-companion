//! The schema the agent answers in (`say`, `steps`, `look`, `fresh`) and the
//! translation of each step into what the addon's dispatch accepts.

use std::io;

use serde_json::Value;

use crate::message::Msg;

/// The answer's shape, as one line: an npm install's claude.cmd is a batch file, and
/// Rust refuses a batch file an argument holding a line break.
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
              "kind":  { "type": "string", "enum": ["chat", "send", "macro", "press", "reload", "bar", "lua", "module"] },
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
              "times": { "type": "integer" }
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
        other => return Err(io::Error::other(format!("unknown kind {other:?}"))),
    })
}

fn field<'a>(command: &'a Value, name: &str) -> io::Result<&'a str> {
    command
        .get(name)
        .and_then(Value::as_str)
        .ok_or_else(|| io::Error::other(format!("no {name} in {command}")))
}

#[cfg(test)]
mod tests {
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
}
