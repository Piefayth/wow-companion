use super::{CATALOG, COUNT, DEPTH, Fields, KEYS, Message, Msg, PANEL,
    Page, Shape, Slot, UINT, panel, samples};
use mlua::{Lua, LuaSerdeExt};
use serde_json::{Value as Json, json};
use std::{fmt::Write, io, path::Path};

fn record(fields: Fields, tag: Option<&str>, order: Option<(&str, &str, &str)>) -> String {
    let mut out = "record({".to_string();
    let mut exclusive = Vec::new();
    if let Some(name) = tag { write!(out, "kind=one({name:?}),").unwrap() }
    for &(key, ty) in fields {
        if let Shape::Exclusive(choices) = ty {
            for &(name, inner) in choices {
                exclusive.push(format!("{name:?}"));
                write!(out, "[{name:?}]=optional({}),", validator(inner)).unwrap();
            }
        } else {
            write!(out, "[{key:?}]={},", validator(ty)).unwrap();
        }
    }
    out.push('}');
    if !exclusive.is_empty() { write!(out, ",{{{}}}", exclusive.join(",")).unwrap() }
    if let Some((low, op, high)) = order {
        if exclusive.is_empty() { out.push_str(",nil") }
        write!(out, ",function(t) return t.{low} {op} t.{high} end").unwrap()
    }
    if tag == Some("line") {
        out.push_str(r#",nil,function(t)
        if t.through and (not t.job or t.through >= t.n or t.who == "you") then return false end
        if t.who == "reset" then return t.text == nil and t.job == nil end
        return t.text ~= nil
    end"#)
    }
    if tag == Some("activity") {
        write!(out, r#",nil,function(t)
        if (t.tool == 0) ~= (t.event == 0) or t.active > t.total or #t.steps ~= math.min({}, t.total)
            or t.event > 0 and (#t.detail == 0 or #t.detail > {})
            or t.event == 1 and t.active == 0 or t.event > 1 and t.active == t.total then return false end
        local helpers = 0
        for i, step in ipairs(t.steps) do
            if #step.label == 0 or (step.status == 1) ~= (i <= t.active)
                or (step.tool == {}) ~= (step.helper ~= nil) then return false end
            if step.helper and step.status == 1 then helpers = helpers+1 end
        end
        return t.helpers >= helpers and t.helpers <= helpers + math.max(0, t.active-#t.steps)
    end"#, super::STEPS, super::LABEL, super::preview::Tool::Helper as u8).unwrap()
    }
    out + ")"
}

fn validator(shape: Shape) -> String {
    match shape {
        Shape::Conversation => "conversation".into(),
        Shape::Line(n) => format!("str({n},true)"),
        Shape::Source(n) => format!("str({n},nil)"),
        Shape::Text(n) => format!("str({n},false)"),
        Shape::UInt(min, max) => format!("number({min},{max})"),
        Shape::Bool => "boolean".into(),
        Shape::Optional(inner) => format!("optional({})", validator(*inner)),
        Shape::List(n, item) => format!("list({},0,{n})", validator(*item)),
        Shape::Record(fields) | Shape::Exclusive(fields) => record(fields, None, None),
        Shape::Choice(options) => format!("either({})", options.iter()
            .map(|(name, fields)| record(fields, Some(name), None)).collect::<Vec<_>>().join(",")),
        Shape::Page => "ref(\"page\")".into(),
    }
}

// Compile the page grammar, including recursive references, from its owner's definitions.
fn page_type(s: &Json) -> String {
    if let Some(name) = s["$ref"].as_str() {
        return format!("ref({:?})", name.strip_prefix("#/$defs/").unwrap())
    }
    if let Some(options) = s["anyOf"].as_array() {
        return format!("either({})", options.iter().map(page_type).collect::<Vec<_>>().join(","))
    }
    if let Some(words) = s["enum"].as_array() {
        return format!("one({})", words.iter().map(Json::to_string).collect::<Vec<_>>().join(","))
    }
    match s["type"].as_str().unwrap() {
        "boolean" => "boolean".into(),
        "integer" => format!("number({},{UINT})", s["minimum"].as_i64().unwrap_or(-(UINT as i64))),
        "number" => if s["exclusiveMinimum"] == 0 { "positive" } else { "finite" }.into(),
        "string" if s["pattern"].is_string() => "key".into(),
        "string" => format!("str({COUNT},false,{})", s["minLength"] == 1),
        "array" => format!("list({},{},{COUNT})", page_type(&s["items"]), s["minItems"].as_u64().unwrap_or(0)),
        "object" => {
            let required = s["required"].as_array().unwrap();
            let mut out = "record({".to_string();
            let mut relations = Vec::new();
            for (name, ty) in s["properties"].as_object().unwrap() {
                if let Some(other) = ty["sameLengthAs"].as_str() {
                    relations.push(format!("not t.{name} or #t.{name} == #t.{other}"));
                }
                let mut t = page_type(ty);
                if !required.iter().any(|k| k == name) { t = format!("optional({t})") }
                write!(out, "[{name:?}]={t},").unwrap();
            }
            if relations.is_empty() { out + "})" }
            else { format!("{out}}},nil,function(t) return ({}) end)", relations.join(") and (")) }
        }
        _ => panic!("unhandled page schema {s}"),
    }
}

fn catalog() -> String {
    let mut out = String::from("-- Generated by src/wire.rs. Run the catalog_is_current test with WC_WRITE_CATALOG=1.\n");
    out.push_str("function WC.WireCatalog(record, optional, list, either, one, str, number, boolean, finite, positive, key, data)\n");
    out.push_str("\tlocal defs = {}\n\tlocal function ref(name) return function(...) return defs[name](...) end end\n");
    let slots = Slot::conversations().map(|s| format!("{:?}", s.key())).collect::<Vec<_>>().join(",");
    writeln!(out, "\tlocal slots = {{{slots}}}\n\tlocal conversation = one(unpack(slots))").unwrap();
    writeln!(out, "\tlocal keys = {{{}}}", KEYS.iter().map(|k| format!("{k:?}")).collect::<Vec<_>>().join(",")).unwrap();
    for (name, schema) in panel::SHAPES.as_object().unwrap() {
        let check = if name == "data" { "data".into() } else { page_type(schema) };
        writeln!(out, "\tdefs[{name:?}] = {check}").unwrap();
    }
    out.push_str("\tlocal kinds = {}\n");
    for k in CATALOG {
        let carriers = k.carriers.iter().map(|s| format!("[{s:?}]=true")).collect::<Vec<_>>().join(",");
        writeln!(out, "\t-- {} ({})\n\tkinds.{} = {{cap={}, carriers={{{}}}, check={}}}",
            k.owner, k.delivery, k.name, k.cap, carriers, record(k.fields, Some(k.name), k.order)).unwrap();
    }
    writeln!(out, "\treturn keys, kinds, {DEPTH}, {}, {}\nend", panel::DATA_DEPTH, super::VERSION).unwrap();
    out
}

fn link(name: &str) -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("addon/WowCompanion_Link").join(name)
}

#[test]
fn catalog_is_current() {
    let path = link("Catalog.lua");
    let generated = catalog();
    if std::env::var_os("WC_WRITE_CATALOG").is_some() { std::fs::write(&path, &generated).unwrap() }
    assert!(std::fs::read_to_string(path).unwrap_or_default().replace("\r\n", "\n") == generated,
        "stale Catalog.lua: run catalog_is_current with WC_WRITE_CATALOG=1");
}

pub(super) struct Fuzz(u64);
impl Fuzz {
    pub(super) fn next(&mut self) -> u64 {
        // xorshift64
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    pub(super) fn text(&mut self, max: usize) -> String {
        let alphabet = ['x','\r','\n','\t','\0','\u{85}','\\','"','中','🚀','é',' '];
        let mut out = String::new();
        for _ in 0..self.next() % 12 { out.push(alphabet[self.next() as usize % alphabet.len()]); }
        out.truncate(out.floor_char_boundary(max.min(out.len())));
        out
    }
    pub(super) fn page(&mut self) -> Page {
        let data = json!({"end":self.text(COUNT),"custom_42":[true,false,self.next() & UINT,-7,0.125]});
        Page(panel::body(&json!({"title":self.text(COUNT),"sections":[
            {"kind":"widget","name":"info","data":data.to_string()},
            {"kind":"map","map":-1,"marks":[{"x":self.next() as f64 / UINT as f64}]}
        ]}), "panel").unwrap())
    }
}

pub(crate) fn lua() -> Lua {
    let lua = Lua::new();
    lua.load("assert(_VERSION == 'Lua 5.1'); WC = {}").exec().unwrap();
    lua.load(catalog()).set_name("Catalog.lua").exec().unwrap();
    lua.load(std::fs::read_to_string(link("Wire.lua")).unwrap()).set_name("Wire.lua").exec().unwrap();
    lua.load(r#"
        local function equal(a, b)
            if type(a) ~= "table" then return a == b end
            if type(b) ~= "table" then return false end
            for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
            for k in pairs(b) do if a[k] == nil then return false end end
            return true
        end
        function roundTrip(literal, bytes, carriers)
            local a = assert(loadstring("return " .. literal))()
            local b = WC.Wire.Value(bytes)
            assert(equal(a, b) and equal(a, WC.Wire.Value(WC.Wire.Bin(a))), literal)
            for _, c in ipairs(carriers) do
                assert(WC.Wire.Check(a, c) and WC.Wire.Check(b, c), literal)
            end
            assert(not WC.Wire.Check(a, "unknown"))
            b.unknown = false
            assert(not WC.Wire.Check(b, carriers[1]))
            return a.body
        end
    "#).exec().unwrap();
    lua
}

fn round_trip(lua: &Lua, (msg, bytes): (Msg, Vec<u8>)) -> mlua::Value {
    let kind = CATALOG.iter().find(|k| Some(k.name) == msg.kind()).unwrap();
    if kind.name == "panel" {
        assert!(super::held_panel(msg.slot().unwrap(), msg.int_of("rev").unwrap() as u64, &msg.lua()), "{}", msg.lua());
    }
    if kind.carriers[0].starts_with("Strip") {
        let bytes: mlua::String = lua.load(format!("return WC.Wire.Bin({})", msg.lua())).eval().unwrap();
        assert!(super::decode(&bytes.as_bytes(), kind.carriers[0]).is_some(), "{}", msg.lua());
    }
    let call: mlua::Function = lua.globals().get("roundTrip").unwrap();
    call.call((msg.lua(), lua.create_string(&bytes).unwrap(), kind.carriers.to_vec())).unwrap()
}

pub(crate) fn round_trip_page(page: &Json) -> Json {
    let lua = lua();
    lua.from_value(round_trip(&lua, panel("", 1, 1, 0, 0, page).unwrap())).unwrap()
}

#[test]
fn every_kind_round_trips_in_lua51() {
    let lua = lua();
    let mut rng = Fuzz(1);
    for _ in 0..256 {
        for mut msg in samples(&mut rng) {
            if let Message::Transcript(line) = &mut msg {
                if line.text.is_none() {
                    line.who.0 = "reset".into();
                    line.job = None;
                }
                if line.job.is_none() || line.through.as_ref().is_some_and(|n| n.0 >= line.n.0) {
                    line.through = None;
                }
            }
            if let Message::Activity(a) = &mut msg {
                a.total.0 = a.steps.0.len() as u64;
                a.active.0 %= a.total.0 + 1;
                a.helpers.0 = 0;
                for (i, step) in a.steps.0.iter_mut().enumerate() {
                    let running = i < a.active.0 as usize;
                    step.status.0 = if running { 1 } else { 2 + rng.next()%2 };
                    if step.tool.0 == super::preview::Tool::Helper as u64 {
                        step.helper = Some(<super::Helper as super::Field>::sample(&mut rng));
                        a.helpers.0 += running as u64;
                    } else { step.helper = None }
                    step.label.0.push('x');
                }
                if a.tool.0 == 0 || a.total.0 == 0 { a.tool.0 = 0; a.event.0 = 0; }
                else {
                    a.detail.0.push('x');
                    a.event.0 = if a.active.0 > 0 { 1 } else { 2 + rng.next()%2 };
                }
            }
            round_trip(&lua, msg.encode().unwrap());
        }
    }
}

#[test]
fn only_current_panel_literals_for_the_held_slot_and_revision_survive() {
    use super::held_panel;
    for body in [
        Json::Null,
        json!({"sections":[{"kind":"map","map":1,"marks":[{}],"areas":[]},
            {"kind":"widget","name":"info","data":r#"{"end":"quoted\nline","nested":[1.25,{},false]}"#}]}),
    ] {
        let lua = panel("l1", 7, 4, 3, 2, &body).unwrap().0.lua();
        assert!(held_panel("l1", 7, &lua), "{lua}");
        assert!(!held_panel("r1", 7, &lua));
        assert!(!held_panel("l1", 8, &lua));
        assert!(!held_panel("l1", 7, &lua.replace("page = 4", "page = 8")));
        assert!(!held_panel("l1", 7, &format!("{lua}; run()")));
        assert!(!held_panel("l1", 7, &lua.replace("writer = 2", "writer = 2, unknown = true")));
    }
}

#[test]
fn catalog_relations_apply_to_typed_messages_and_nested_pages() {
    let mut rng = Fuzz(1);
    let mut p = <super::Panel as super::Field>::sample(&mut rng);
    p.rev.0 = 1;
    p.page.0 = 2;
    assert!(Message::Panel(p).encode().is_err());
    let mut body = json!({"views":[{"label":"Gear","sections":[
        {"kind":"compare","items":["a","b"],"current":["a"]}
    ]}]});
    assert!(panel("", 1, 1, 0, 0, &body).is_err());
    body["views"][0]["sections"][0]["current"] = json!(["a","b"]);
    round_trip(&lua(), panel("", 1, 1, 0, 0, &body).unwrap());
}

#[test]
fn agent_rules_quote_the_panel_cap_once() {
    let rules = include_str!("../../agent/rules.md");
    let limit = format!("({},{:03} wire bytes)", PANEL / 1000, PANEL % 1000);
    assert!(rules.contains(&limit));
    assert_eq!(rules.matches("wire bytes").count(), 1);
}

#[test]
fn full_panel_limit_includes_envelope() {
    let encode = |n| panel("l1", UINT, UINT, UINT, UINT, &json!({"title":"x".repeat(n),"to":"item:1"}));
    let room = PANEL - encode(0).unwrap().1.len();
    let fits = encode(room).unwrap();
    assert_eq!(fits.1.len(), PANEL);
    round_trip(&lua(), fits);
    assert_eq!(encode(room+1).unwrap_err().kind(), io::ErrorKind::FileTooLarge);
}

#[test]
fn malformed_values_and_panels_do_not_reach_handlers() {
    lua().load(r#"
        local W = WC.Wire
        assert(W.Value("\0") == false and W.Value("\1") == true)
        for _, bytes in ipairs({
            "", "\7", "\0\1", "\2\0\1", "\3\1x", "\3\5".."1e999",
            "\4\0\1", "\5\0\1\0\1!\0", "\5\0\2\1\0\1\1",
            "\6\0", "\6\8", "\6\7\32\0\0\0\0\0\0"
        }) do assert(not pcall(W.Value, bytes)) end
        local p = {kind="panel", rev=1, page=1, job=0, writer=0, slot=""}
        assert(W.Check(p, "Mail.state") and W.Check(p, "Stream"))
        assert(not W.Check(p, "Mail.write"))
        p.slot = "say"
        assert(not W.Check(p, "Mail.state"))
        p.slot, p.page = "", 2
        assert(not W.Check(p, "Stream"))
        p.page, p.body = 1, {sections={{kind="compare",items={"a"},current={"a","b"}}}}
        assert(not W.Check(p, "Stream"))
    "#).exec().unwrap();
}
