//! Shared response schema and translation to addon messages.

use std::io;

use serde_json::Value;

use crate::message::Msg;

/// The response contract shared by all three engines.
pub(super) fn schema() -> Value {
    serde_json::json!({
      "type": "object",
      "$defs": &*crate::turn::panel::DEFINITIONS,
      "properties": {
        "panel": { "$ref": "#/$defs/page" },
        "say":   { "type": "string" },
        "look":  { "type": "boolean" },
        "fresh": { "type": "boolean" },
        "followups": { "type": "string", "description": "Receipt from the latest pickup answered in this turn" },
        "steps": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "kind":  { "type": "string", "enum": ["chat", "send", "macro", "reload", "bar", "lua", "module", "panel"] },
              "text":  { "type": "string" },
              "name":  { "type": "string" },
              "body":  { "type": "string" },
              "label": { "type": "string" },
              "slot":  { "type": "integer" },
              "what":  { "type": "string", "enum": ["spell", "macro", "item", "empty"] },
              "holds": { "type": "string" },
              "code":  { "type": "string" },
              "remove": { "type": "boolean" },
              "title": { "type": "string" },
              "close": { "type": "boolean" },
              "panel": { "$ref": "#/$defs/page" }
            },
            "required": ["kind"],
            "additionalProperties": false
          }
        }
      },
      "required": ["say", "steps"],
      "additionalProperties": false
    })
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
    pub followups: Option<String>,
    /// `module` steps, stored in modules/ before sending: name, and code or None
    /// to remove (src/modules.rs)
    pub modules: Vec<(String, Option<String>)>,
    /// the request ran out of steps before answering: nothing to deliver, the
    /// conversation can be told to carry on
    pub out_of_steps: bool,
}

/// Explicit panel steps own the commit. Only a complete page or a close can
/// replace the launch's draft.
pub(super) fn spoken(command: &Value, draft: Option<Msg>) -> io::Result<Spoken> {
    let say = field(command, "say")?.to_string();
    let steps = match command.get("steps") {
        Some(Value::Array(steps)) => steps.as_slice(),
        None => &[],
        Some(other) => return Err(io::Error::other(format!("steps isn't a list: {other}"))),
    };
    let mut built = steps.iter().enumerate().map(|(i, step)| step_inbox(step, i + 1)).collect::<io::Result<Vec<Msg>>>()?;
    if !built.iter().any(|msg| msg.kind() == Some("panel")) {
        if !command["panel"].is_null() {
            built.insert(0, crate::turn::panel::inbox(&command["panel"], "panel"));
        } else if let Some(page) = &draft {
            built.insert(0, page.clone());
        }
    }
    if let Some(page) = draft {
        for msg in &mut built {
            if msg.kind() == Some("panel") && msg.has("issues") { *msg = page.clone(); }
        }
    }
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
    // looking needs a reload, and a reload is the player's press (the panel's Reload UI)
    if look {
        built.push(Msg::new("reload"));
    }
    // several steps still ride in one message: one bell, applied in order
    let inbox = match built.len() {
        0 => None,
        1 => built.pop(),
        _ => Some(Msg::new("batch").list("steps", built)),
    };
    let followups = command["followups"].as_str().map(str::to_owned);
    Ok(Spoken { followups, say, inbox, look, fresh, modules, out_of_steps: false })
}

/// One step as the message the addon's dispatch accepts.
fn step_inbox(command: &Value, index: usize) -> io::Result<Msg> {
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
        "panel" if command["close"] == true => Msg::new("panel").flag("close", true),
        "panel" => crate::turn::panel::inbox(&command["panel"], &format!("steps[{index}].panel")),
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
    #[test]
    fn panel_precedes_say_and_explicit_steps_own_the_commit() {
        use serde_json::json;
        let schema = super::schema();
        let props = &schema["properties"];
        assert_eq!(props.as_object().unwrap().keys().collect::<Vec<_>>(), ["followups", "fresh", "look", "panel", "say", "steps"]);
        assert_eq!(props["panel"], json!({"$ref":"#/$defs/page"}));
        assert_eq!(schema["required"], json!(["say","steps"]));
        let mut answer = json!({"panel":{"to":"item:1"},"say":"hi","steps":[]});
        let lua = |a: &serde_json::Value| super::spoken(a, None).unwrap().inbox.unwrap().lua();
        assert_eq!(lua(&answer), r#"{ kind = "panel", to = "item:1" }"#);
        answer["steps"] = json!([{"kind":"panel","panel":{"to":"item:2"}}]);
        assert_eq!(lua(&answer), r#"{ kind = "panel", to = "item:2" }"#);
        answer["steps"] = json!([{"kind":"panel","close":true}]);
        assert_eq!(lua(&answer), r#"{ kind = "panel", close = true }"#);
        assert!(super::spoken(&json!({"say":"hi","panel":null}), None).unwrap().inbox.is_none());
        let shared_bytes = serde_json::to_vec(&schema).unwrap().len();
        assert!(shared_bytes <= 17_820, "shared schema bytes: {shared_bytes}");
    }

    #[test]
    fn panel_contract() {
        use serde_json::json;
        let answer = super::spoken(&json!({"say":"", "steps":[{"kind":"panel", "panel":{"sections":[
            {"kind":"compare","items":["npc:11735"],"metrics":["level"]},
            {"kind":"actions","buttons":[{"label":"Look","to":"item:8170"}]}
        ]}}]}), None).unwrap();
        assert_eq!(answer.inbox.unwrap().lua(), include_str!("../../tools/panel_contract.txt").trim());
    }

    #[test]
    fn only_a_complete_final_page_or_close_supersedes_slot_panel_updates() {
        use crate::turn::{draft::PanelStore, panel};
        use serde_json::{Value, json};
        let dir = &crate::stream::fixtures().0;
        let store = PanelStore::in_dir(dir, "r2");
        let start = store.revision();
        let page = json!({"sections":[{"kind":"live","values":[{"kind":"quest","id":4742},{"kind":"bag_count","id":12336,"need":1}]}]});
        store.replace(Some(page.clone())).unwrap();
        let finish = |answer: Value| super::spoken(&answer, store.final_since(start)).unwrap().inbox;
        let expected = Some(panel::inbox(&page, "panel"));
        for broken in [
            Value::Null,
            json!({"sections":page["sections"],"views":[{"label":"Map","to":"item:1"}]}),
            json!({"views":[{"label":"Map","to":"item:1","sections":page["sections"]}]}),
            json!({"sections":[{"kind":"live","values":[{"kind":"quest","id":4742},{"kind":"countdown","target":0}]}]}),
            json!({"sections":[{"kind":"live","values":[{"kind":"bag_count","id":0}]}]}),
        ] {
            assert!(panel::draft(&broken).is_err());
            assert_eq!(finish(json!({"say":"ok","panel":broken,"steps":[]})), expected);
            assert_eq!(finish(json!({"say":"ok","steps":[{"kind":"panel","panel":broken}]})), expected);
        }
        assert_eq!(finish(json!({"say":"ok"})), expected);
        assert!(finish(json!({"say":"ok","steps":[{"kind":"panel","close":true}]})).unwrap().has("close"));
        let replacement = json!({"to":"quest:4743"});
        assert_eq!(finish(json!({"say":"ok","panel":replacement})), Some(panel::inbox(&replacement, "panel")));
        store.replace(None).unwrap();
        assert_eq!(finish(json!({"say":"ok","steps":[]})), None);
    }

    /// Replay an actual agent answer through the same serializer that feeds the addon.
    #[test]
    #[ignore = "reads WC_PANEL_ANSWER from disk"]
    fn serialize_panel_answer() {
        let path = std::env::var_os("WC_PANEL_ANSWER").expect("set WC_PANEL_ANSWER to an answer.json");
        let raw = std::fs::read_to_string(path).unwrap();
        let command = serde_json::from_str(raw.trim_start_matches('\u{feff}')).unwrap();
        let answer = super::spoken(&command, None).unwrap();
        println!("SCHEMA {}", super::schema());
        println!("INBOX {}", answer.inbox.map_or_else(|| "nil".into(), |msg| msg.lua()));
    }

    /// A bar step carries what the agent believes the slot holds to the addon, which
    /// refuses a slot holding anything else (Steps.lua; tools/test_bar_step.py).
    #[test]
    fn a_bar_step_carries_what_the_slot_holds() {
        let step = serde_json::json!({ "kind": "bar", "slot": 25, "what": "spell", "name": "Wrath", "holds": "macro Forms" });
        let lua = super::step_inbox(&step, 1).unwrap().lua();
        assert!(lua.contains("macro Forms") && lua.contains("Wrath"), "{lua}");
        let bare = serde_json::json!({ "kind": "bar", "slot": 25, "what": "empty" });
        assert!(!super::step_inbox(&bare, 1).unwrap().has("holds"));
    }

    #[test]
    fn rejected_panel_sections_leave_the_answer_and_their_siblings_deliverable() {
        let answer = super::spoken(&serde_json::json!({"say":"Still here", "steps":[
            {"kind":"chat","text":"First"},
            {"kind":"panel","panel":{"views":[{"label":"Map","sections":[
                {"type":"map","map":1451}, {"kind":"map","map":1451}, {"kind":"chart","item":"bad"}
            ]}]}},
            {"kind":"panel","panel":{"sections":[{"kind":"unrecognized"}]}}
        ]}), None).unwrap();
        assert_eq!(answer.say, "Still here");
        let lua = answer.inbox.unwrap().lua();
        for expected in ["First", "map = 1451", "steps[2].panel.views[1].sections[1].kind",
                         "steps[2].panel.views[1].sections[3].item", "steps[3].panel.sections[1].kind"] {
            assert!(lua.contains(expected), "{lua}");
        }
    }

    /// A look leaves the player the reload it waits for (the panel's Reload UI); an
    /// answer without one sends nothing for its steps.
    #[test]
    fn a_look_asks_for_the_reload() {
        let look = super::spoken(&serde_json::json!({ "say": "x", "steps": [], "look": true }), None).unwrap();
        assert_eq!(look.inbox.unwrap().lua(), r#"{ kind = "reload" }"#);
        let plain = super::spoken(&serde_json::json!({ "say": "x", "steps": [] }), None).unwrap();
        assert!(plain.inbox.is_none());
        assert!(super::spoken(&serde_json::json!({ "say": "x", "steps": [{ "kind": "press", "label": "Go", "macro": "/go" }] }), None).is_err());
    }

    #[test]
    fn a_panel_step_serializes_addresses_sections_views_and_close() {
        let direct = serde_json::json!({ "kind": "panel", "panel": {"to":"item:8170"} });
        assert_eq!(super::step_inbox(&direct, 1).unwrap().lua(), r#"{ kind = "panel", to = "item:8170" }"#);

        let payload = serde_json::json!({
            "lead": "Rutgar's camp is the nearest.",
            "sections": [
                { "kind": "page", "to": "npc:11735" },
                { "kind": "map", "map": 1451, "route": true, "marks": [{ "to": "npc:15170" }, { "x": 51.5, "y": 38.2, "label": "Camp" }] },
                { "kind": "live", "values": [{ "kind": "distance", "target": "npc:9136" }] },
                { "kind": "compare", "items": ["item:8170", "item:14047"], "metrics": ["price", "bags"] },
                { "kind": "list", "label": "OPTIONS", "entries": [
                    { "label": "Silithus loop", "detail": "Scorpids", "page": { "title": "Silithus loop", "to": "zone:1451" } }
                ] },
                { "kind": "actions", "buttons": [
                    { "label": "Target", "macro": "/target Rutgar", "reply": "ignored", "send": "ignored" },
                    { "label": "Posts", "to": "counter:posts", "open_tab": true }
                ] }
            ]
        });
        let step = serde_json::json!({ "kind": "panel", "panel": payload });
        let lua = super::step_inbox(&step, 1).unwrap().lua();
        assert!(lua.contains(r#"kind = "panel""#) && lua.contains(r#"to = "npc:11735""#) && lua.contains("51.5") && lua.contains(r#"to = "zone:1451""#), "{lua}");
        assert!(lua.contains("buttons[1].reply: unrecognized field") && !lua.contains("reply =") && !lua.contains("send ="), "{lua}");
        assert!(lua.contains(r#"target = "npc:9136""#), "{lua}");
        assert!(lua.contains(r#"lead = "Rutgar's camp is the nearest.""#), "the answer's lead reaches the panel: {lua}");

        let close = serde_json::json!({ "kind": "panel", "close": true });
        assert_eq!(super::step_inbox(&close, 1).unwrap().lua(), r#"{ kind = "panel", close = true }"#);
    }

    #[test]
    fn compare_and_facts_carry_typed_parts_and_reject_words() {
        let swap = serde_json::json!({
            "kind": "panel",
            "panel": {
                "sections": [
                    {
                        "kind": "compare",
                        "label": "Shoulders swap",
                        "current": ["equip:3", "item:11973:0:0:0:0:0:-18:0"],
                        "items": ["item:252536", "item:19325"],
                        "metrics": ["ilvl", "price"],
                        "weights": { "source": "profile",
                            "stats": [{ "stat": "RESISTANCE0_NAME", "weight": 0.1 }, { "stat": "ITEM_MOD_STAMINA_SHORT", "weight": 1.5 }] }
                    },
                    {
                        "kind": "facts",
                        "label": "Bosses",
                        "rows": [
                            { "kind": "thing", "to": "npc:9033" },
                            { "kind": "count", "label": "Kills", "n": 4 },
                            { "kind": "change", "label": "Armor", "before": 104, "after": 169 },
                            { "kind": "none", "label": "Hand of Justice drops" },
                            { "kind": "count", "label": "Loot windows", "value": "0 / 4" }
                        ]
                    },
                    { "kind": "compare", "items": [] },
                    { "kind": "facts", "rows": [{ "key": "Wing", "value": "West Garrison" }] }
                ]
            }
        });
        let lua = super::step_inbox(&swap, 1).unwrap().lua();
        assert!(lua.contains(r#"current = { "equip:3", "item:11973:0:0:0:0:0:-18:0" }"#), "{lua}");
        assert!(lua.contains(r#"items = { "item:252536", "item:19325" }"#), "{lua}");
        assert!(lua.contains(r#"weights = { source = "profile", stats = { { stat = "RESISTANCE0_NAME", weight = 0.1 }"#), "{lua}");
        // a fact is a thing or a typed value: a value in words is no fact
        assert!(lua.contains(r#"rows = { { kind = "thing", to = "npc:9033" }, { kind = "count", label = "Kills", n = 4 }"#), "{lua}");
        assert!(lua.contains("sections[2].rows[5].n: required") && !lua.contains(r#"value = "0 / 4""#), "{lua}");
        assert!(lua.contains("sections[4].rows[1].kind") && lua.contains("sections[4].rows: no entry could be read"), "{lua}");
        assert!(lua.contains("sections[3].items: expected at least one entry"), "{lua}");
    }
}
