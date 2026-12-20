use super::*;
use std::collections::{BTreeMap, BTreeSet};
type Names = BTreeSet<String>;
type Reads = BTreeMap<String, Names>;
fn keys(t: &Value) -> impl Iterator<Item = &String> {
    t.as_object().unwrap().keys()
}
fn reads(g: &mut Game, table: &str) -> Reads {
    let rows = g.eval(&format!("return {table}"));
    keys(&rows)
        .map(|k| (k.clone(), keys(&rows[k]).cloned().collect()))
        .collect()
}
fn consumers(g: &mut Game) {
    assert_eq!(g.eval(include_str!("consume.lua")), json!({}));
}
fn check(rows: BTreeMap<String, (Names, String)>, harvest: bool) {
    let rules = read("tools/data_coverage_allow.txt");
    let allowed = rules
        .lines()
        .filter(|s| !s.is_empty() && !s.starts_with('#'))
        .flat_map(|s| {
            let (globs, why) = s.split_once('\t').unwrap();
            globs.split_whitespace().map(move |pattern| (pattern, why))
        })
        .filter(|(p, _)| p.starts_with("harvest:") == harvest)
        .collect::<Vec<_>>();
    let patterns = regex::RegexSet::new(allowed.iter().map(|(glob, _)| {
        format!("^{}$", regex::escape(glob).replace(r"\*", ".*"))
    }))
    .unwrap();
    let table = std::env::var_os("WC_COVERAGE_TABLE").is_some();
    let mut used = vec![false; allowed.len()];
    let mut problems = vec![];
    for (shape, (by, detail)) in rows {
        let matches = patterns.matches(&shape);
        for i in matches.iter() {
            used[i] = true;
        }
        let reason = matches.iter().next().map_or("", |i| allowed[i].1);
        if table {
            println!("{shape}\t{detail}\t{by:?}\t{reason}")
        }
        if by.is_empty() && !matches.matched_any() {
            problems.push(format!("{shape} unread ({detail})"))
        }
        if !by.is_empty() && reason.starts_with("gap") {
            problems.push(format!("{shape} read by {by:?}, remove gap"))
        }
    }
    for ((pattern, _), used) in allowed.into_iter().zip(used) {
        if !used {
            problems.push(format!("{pattern} matches nothing"))
        }
    }
    assert!(problems.is_empty(), "{}", problems.join("\n"));
}
fn hit(path: &str, r: &str) -> bool {
    let alias;
    let r = if let Some(tail) = r.strip_prefix("Npc.drops.") {
        alias = format!("Drops.{tail}");
        &alias
    } else {
        r
    };
    r == path
        || r.strip_prefix(path).is_some_and(|s| s.starts_with('.'))
        || r.strip_suffix('*')
            .filter(|s| s.ends_with('.'))
            .is_some_and(|s| path.starts_with(s))
}
#[test]
fn claims() {
    let mut g = Game::setup(Input::Coverage, false);
    atoms::enumerate(&mut g);
    g.fixture("claims_read");
    g.fixture("proxy");
    g.fixture("answers");
    consumers(&mut g);
    let read = reads(&mut g, "READ");
    let asked = reads(&mut g, "ASKED");
    let parsed = g.eval("return PARSED");
    let mut rows = BTreeMap::new();
    for shape in keys(&parsed) {
        let atom = &parsed[shape];
        let count = &atom["n"];
        if shape.contains('[') {
            rows.insert(
                shape.clone(),
                (
                    asked.get(shape).cloned().unwrap_or_default(),
                    format!("{count} keys"),
                ),
            );
        } else {
            let paths = atom["paths"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|p| p.as_str().unwrap())
                .collect::<Vec<_>>();
            let by = read
                .iter()
                .filter(|(r, _)| paths.iter().any(|p| hit(p, r)))
                .flat_map(|(_, v)| v.iter().cloned())
                .collect();
            rows.insert(shape.clone(), (by, format!("{count} records {paths:?}")));
        }
    }
    check(rows, false);
}

impl Random {
    pub fn from_text(seed: &str) -> Self {
        use sha2::{Digest, Sha512};
        let mut bytes = seed.as_bytes().to_vec();
        bytes.extend(Sha512::digest(seed));
        let words = bytes
            .rchunks(4)
            .map(|b| b.iter().fold(0u32, |a, &v| (a << 8) + u32::from(v)))
            .collect::<Vec<_>>();
        Self::from_words(&words)
    }
}
fn harvest_keys() -> Reads {
    let kind = Regex::new(r#"\{\s*kind\s*=\s*"(\w+)""#).unwrap();
    let tokens = Regex::new(r"[{}]|\w+\s*=").unwrap();
    let mut out = Reads::new();
    for file in wowsim_core::record::read_dir(Path::new(ROOT).join("addon/Harvest")).unwrap() {
        let p = file.unwrap().path();
        if p.extension().is_none_or(|x| x != "lua") {
            continue;
        }
        let s = wowsim_core::record::read_to_string(&p).unwrap();
        for m in kind.captures_iter(&s) {
            let mut depth = 0;
            let body = &s[m.get(0).unwrap().start() + 1..];
            for t in tokens.find_iter(body) {
                match t.as_str() {
                    "{" => depth += 1,
                    "}" if depth == 0 => break,
                    "}" => depth -= 1,
                    key if depth == 0
                        && !body[..t.start()].ends_with('.')
                        && !body[t.end()..].starts_with('=') =>
                    {
                        out.entry(m[1].into())
                            .or_default()
                            .insert(key.trim_end_matches('=').trim().into());
                    }
                    _ => (),
                }
            }
        }
    }
    out
}
fn header() -> Vec<String> {
    let s = addon("Harvest/Journal.lua");
    let rec = &Regex::new(r"(?s)local function session\([^)]*\).*?local rec = \{(.*?)\n\t\}")
        .unwrap()
        .captures(&s)
        .unwrap()[1];
    let mut fields = Regex::new(r"(?:^|[^\w.])(\w+) = ")
        .unwrap()
        .captures_iter(rec)
        .map(|c| c[1].to_string())
        .collect::<Names>();
    fields.remove("kind");
    let vars = s
        .split_once("local CVARS = {")
        .unwrap()
        .1
        .split_once('}')
        .unwrap()
        .0;
    fields
        .into_iter()
        .chain(
            Regex::new(r#""(\w+)""#)
                .unwrap()
                .captures_iter(vars)
                .map(|c| c[1].to_string()),
        )
        .collect()
}
static WORDS: LazyLock<Value> = LazyLock::new(|| {
    json!({
        "via": ["plate", "target", "mouse", "soft"],
        "edge": ["in", "out", "near", "range", "hold"],
        "soft": ["enemy", "friend", "interact"],
        "what": ["merchant", "gossip", "quest", "banker", "taxiNode", "binder", "text", "mailInfo", "trainer", "greeting",
                 "auction", "stable", "guildbank", "petition", "tabard", "barber"],
        "loot.window": ["kill", "skin", "herb", "mine", "pick", "fish", "open", "item", "living", "disenchant"],
        "empty.window": ["kill", "skin", "herb", "mine", "fish", "open"],
        "variant.window": ["kill", "skin", "open", "item", "fish"],
        "offer.window": ["gossip", "greeting", "detail", "progress", "reward"],
        "result": ["lootable", "empty", "tagged", "unknown"],
        "was": ["empty", "tagged", "lootable", null],
        "by": ["open", "skin", "window", "close"],
        "as": [null, null, "taxi", "ghost"],
        "instance.type": ["none", "none", "party", "raid", "pvp"],
        "trainer.type": [0, 2, 3],
        "class": ["normal", "elite", "rare", "rareelite", "worldboss", "trivial", "minus"],
        "log.rows.state": ["ready", "active", "failed"],
        "offer.rows.state": ["offer", "active", "ready", "available", "complete"],
        "trainer.rows.state": ["available", "unavailable", "used"],
        "flight.rows.reach": [0, 1, 2],
        "threat": [-1, -1, 0, 1, 2, 3],
        "speed": [0, 0, 7],
        "runspeed": [7],
        "map": [7, 7, 7, 1411],
        "src": ["npc", "npc", "object", "item"],
        "error": ["ERR_QUEST_ALREADY_DONE", "ERR_USE_TOO_FAR"],
        "start": ["login", "reload", "chunk", "on"],
    })
});
fn value(r: &mut Random, flags: &Value, kind: &str, name: &str, live: bool) -> Value {
    static TEXT: Fixture<Names> = Fixture::new(|| {
        let src = addon("Harvest_Checklist/Records.lua");
        let block = src
            .split_once("local TEXT = {")
            .unwrap()
            .1
            .split_once('}')
            .unwrap()
            .0;
        Regex::new(r"(\w+) = true")
            .unwrap()
            .captures_iter(block)
            .map(|c| c[1].to_string())
            .collect()
    });
    for k in [&format!("{kind}.{name}"), name] {
        if let Some(words) = WORDS[k].as_array() {
            return words[r.below(words.len() as u32) as usize].clone();
        }
    }
    if flags.get(name).is_some()
        || matches!(
            name,
            "combat" | "target" | "mine" | "late" | "won" | "raid" | "loading"
        )
    {
        return json!(r.pick(&[Some(true), Some(false), None]));
    }
    if TEXT.contains(name) {
        return json!(r.pick(&[Some("1"), Some("1,2"), Some("3+4"), None]));
    }
    match name {
        "events" => {
            if r.below(2) == 0 {
                json!({})
            } else {
                json!({"141":235469})
            }
        }
        "items" | "currencies" | "rewards" | "choices" | "spells" | "range" | "creatures" => {
            let i = r.below(3) as usize;
            if live {
                [json!({}), json!({"101":2,"102":1}), json!({"900":1})][i].clone()
            } else {
                json!([".", "101:2,102:1", "900:1"][i])
            }
        }
        "x" | "y" => json!(100. + 800. * r.unit()),
        "z" | "ze" | "facing" | "arc" | "reach" | "alpha" | "age" => {
            json!((1000. * r.unit()).round() / 100.)
        }
        "guid" => json!(format!(
            "Creature-0-1-1-1-{}-00000000{:02}",
            r.int(1, 9),
            r.below(100)
        )),
        "near" => json!(r.pick(&[0, 1, 3, 9, 15, 31])),
        "npc" | "id" | "life" | "k" | "quest" => json!(r.int(1, 9)),
        _ => json!(r.int(1, 20)),
    }
}
#[derive(serde::Deserialize)]
#[serde(rename_all = "UPPERCASE")]
struct Schema {
    #[serde(rename = "version")]
    version: u32,
    fields: Fields,
    before: BTreeMap<u32, Fields>,
    rows: Fields,
    flags: Value,
}
type Fields = BTreeMap<String, Vec<String>>;
impl Schema {
    fn make(&self, r: &mut Random, kind: &str, fields: &[String], live: bool) -> Value {
        let mut rec = json!({"kind":kind});
        let set = |rec: &mut Value, r: &mut Random, k: &str, n: &str| {
            rec[n] = value(r, &self.flags, k, n, live)
        };
        for name in fields {
            match name.as_str() {
                "source" => {
                    if r.unit() < 0.9 {
                        set(&mut rec, r, kind, "src");
                        rec["id"] = json!(r.int(1, 9))
                    }
                }
                "rows" => {
                    if r.unit() < 0.9
                        && let Some(cols) = self.rows.get(kind)
                    {
                        let k = &format!("{kind}.rows");
                        let mut rows = vec![];
                        for _ in 0..r.int(live as u32, 3) {
                            let mut row = json!({});
                            for (i, n) in cols.iter().enumerate() {
                                if i == 0 || r.unit() < 0.7 {
                                    row[n] = value(r, &self.flags, k, n, true)
                                }
                            }
                            if cols.iter().any(|s| s == "x")
                                && cols.iter().any(|s| s == "y")
                                && (row.get("x").is_some() != row.get("y").is_some())
                            {
                                for n in ["x", "y"] {
                                    row[n] = value(r, &self.flags, k, n, true)
                                }
                            }
                            rows.push(row);
                        }
                        rec["rows"] = Value::Array(rows);
                    }
                }
                n if matches!(
                    n,
                    "map"
                        | "npc"
                        | "k"
                        | "id"
                        | "quest"
                        | "window"
                        | "what"
                        | "via"
                        | "edge"
                        | "soft"
                        | "items"
                        | "copper"
                        | "line"
                        | "spell"
                        | "item"
                ) || r.unit() < 0.6 =>
                {
                    set(&mut rec, r, kind, n)
                }
                _ => (),
            }
        }
        if rec.get("x").is_some() != rec.get("y").is_some() {
            let m = rec.as_object_mut().unwrap();
            m.remove("x");
            m.remove("y");
        }
        if fields.iter().any(|f| f == "threat") && r.unit() < 0.5 {
            rec["tap"] = json!(false);
            rec["combat"] = json!(false);
            rec["target"] = json!(false);
            rec["threat"] = json!(-1)
        }
        rec
    }
    fn chunk(&self, model: &mut Game, version: u32, fields: &Fields, heads: &[Value]) -> String {
        let mut streams = fields
            .keys()
            .map(|k| Random::from_text(&format!("{version}:{k}")))
            .collect::<Vec<_>>();
        let mut lines = Vec::with_capacity(heads.len() * (1 + 30 * fields.len()));
        for head in heads {
            lines.push(Value::Array(vec![json!(0), head.clone()]));
            for i in 0..30 {
                for ((k, names), r) in fields.iter().zip(&mut streams) {
                    let mut rec = self.make(r, k, names, false);
                    if i == 0 && k == "at" && names.iter().any(|f| f == "sample") {
                        let fixed = json!({"nameplateShowFriendlyNpcs":"1","nameplateShowEnemies":"1","nameplateShowEnemyMinus":"1","nameplateShowAll":"1","nameplateShowOffscreen":"1","nameplateMaxDistance":"45",
 "x":500,"y":500,"art":1,"sample":1,"ms":1000,"eligible":true,"complete":true,"missing":0,"loading":false,"restricted":false,"mounted":false,"rows":[{"life":1,"npc":9,"dead":false,"tap":false,"combat":false,"threat":-1,"near":9,"range":{"101":1},"speed":0,"runspeed":7,"mine":false}]});
                        rec.as_object_mut()
                            .unwrap()
                            .extend(fixed.as_object().unwrap().clone());
                        rec.as_object_mut().unwrap().remove("as");
                    }
                    if i == 0 && k == "edge" {
                        let calm = json!({"edge":"in","npc":9,"life":1,"near":9,"dead":false,"loading":false,"x":500,"y":500,"tap":false,"combat":false,"target":false,"threat":-1,"mine":false,"speed":0,"runspeed":7});
                        for f in names {
                            if let Some(v) = calm.get(f) {
                                rec[f] = v.clone()
                            }
                        }
                    }
                    if i == 29
                        && names.iter().any(|f| f == "rows")
                        && let Some(cols) = self.rows.get(k)
                    {
                        rec["rows"] = Value::Array(
                            cols.iter()
                                .skip(1)
                                .map(|omit| {
                                    let mut row = json!({});
                                    for c in cols {
                                        if c != omit {
                                            row[c] = value(
                                                r,
                                                &self.flags,
                                                &format!("{k}.rows"),
                                                c,
                                                true,
                                            )
                                        }
                                    }
                                    row
                                })
                                .collect(),
                        );
                    }
                    lines.push(Value::Array(vec![json!(i + 1), rec]));
                }
            }
        }
        records(model, &Value::Array(lines));
        model.set("FIELDS", &json!(fields));
        let lines: Vec<String> = serde_json::from_value(model.eval(
            "local m = Harvest.Model
             local f = m.Schema.FIELDS
             for i,p in ipairs(LIVE) do
                 local kind = p[2].kind
                 local current = f[kind]
                 f[kind] = current or FIELDS[kind]
                 LIVE[i] = m.Line(p[2],p[1])
                 f[kind] = current
             end
             return LIVE",
        ))
        .unwrap();
        if version == self.version {
            return lines.join("\n");
        }
        lines
            .iter()
            .map(|line| self.older(line, fields))
            .collect::<Vec<_>>()
            .join("\n")
    }
    fn older(&self, line: &str, fields: &Fields) -> String {
        let mut parts = line.split(' ');
        let dt = parts.next().unwrap();
        let kind = parts.next().unwrap();
        let (Some(current), Some(old)) = (self.fields.get(kind), fields.get(kind)) else {
            return line.into();
        };
        let words = current.iter().zip(parts).collect::<BTreeMap<_, _>>();
        let mut rng = None;
        let mut out = format!("{dt} {kind}");
        for name in old {
            out.push(' ');
            if let Some(w) = words.get(name) {
                out.push_str(w)
            } else if name == "rows" {
                out.push('-')
            } else {
                let r = rng.get_or_insert_with(|| Random::from_text(line));
                out.push(char::from(b'0' + r.int(1, 9) as u8))
            }
        }
        out
    }
}

fn records(g: &mut Game, rows: &Value) {
    g.set("LIVE", rows);
    g.exec(
        "local function numeric(t)
    local keys={}
    for k,v in pairs(t) do
        if type(v)=='table' then numeric(v) end
        if type(k)=='string' and tonumber(k) then keys[#keys+1]=k end
    end
    for _,k in ipairs(keys) do t[tonumber(k)]=t[k] t[k]=nil end
 end
 numeric(LIVE)",
    );
}
#[test]
fn harvest() {
    let schema: Schema = serde_json::from_value(Game::model().eval(
        "local s = Harvest.Model.Schema
         local before = {}
         for i,v in pairs(s.BEFORE) do before[tostring(i)]=v end
         return {version=s.version,FIELDS=s.FIELDS,ROWS=s.ROWS,FLAGS=s.FLAGS,BEFORE=before}",
    ))
    .unwrap();
    let mut shapes = Reads::new();
    let header = header();
    let mut extras = harvest_keys();
    extras.remove("session");
    extras.remove("count");
    for (kind, extra) in &mut extras {
        extra.remove("kind");
        if let Some(fields) = schema.fields.get(kind) {
            for f in fields {
                extra.remove(f);
                if f == "source" {
                    extra.remove("src");
                    extra.remove("id");
                }
            }
        }
        for n in extra.iter() {
            shapes
                .entry(format!("harvest:{kind}.{n}"))
                .or_default()
                .insert("live".into());
        }
    }
    for n in &header {
        shapes
            .entry(format!("harvest:session.{n}"))
            .or_default()
            .insert(schema.version.to_string());
    }
    shapes.insert(
        "harvest:count".into(),
        Names::from([schema.version.to_string()]),
    );
    let mut rng = Random::new(7);
    let mut sessions = vec![];
    let mut time = 1000;
    for (&s, fields) in schema
        .before
        .iter()
        .chain([(&schema.version, &schema.fields)])
    {
        for (k, names) in fields {
            for f in names {
                let mut add = |n: &str| {
                    shapes
                        .entry(format!("harvest:{k}.{n}"))
                        .or_default()
                        .insert(s.to_string());
                };
                match f.as_str() {
                    "source" => {
                        add("src");
                        add("id")
                    }
                    "rows" => {
                        for c in schema.rows.get(k).into_iter().flatten() {
                            add(&format!("rows.{c}"))
                        }
                    }
                    _ => add(f),
                }
            }
        }
        let mut heads = vec![];
        for _ in 0..6 {
            let mut head = json!({"kind":"session","time":time,"schema":s,"character":"c1","start":rng.pick(&["login","reload","chunk","on"]),"instance":rng.pick(&["none","none","party"]),
 "nameplateShowFriendlyNpcs":"1","nameplateShowEnemies":"1","nameplateShowEnemyMinus":"1","nameplateShowAll":"1","nameplateShowOffscreen":"1","nameplateMaxDistance":"45"});
            for k in &header {
                let v = value(&mut rng, &schema.flags, "session", k, false);
                if head.get(k).is_none() {
                    head[k] = v
                }
            }
            heads.push(head);
            time += 1000;
        }
        sessions.push((s, fields, heads));
    }
    // Generate the independent schema chunks concurrently, then replay one ordered journal.
    let chunks = wc_tickets::par_map_init(
        &sessions,
        usize::MAX,
        Game::model,
        |model, _, (version, fields, heads)| {
            Value::String(schema.chunk(model, *version, fields, heads))
        },
    );
    let mut live = vec![];
    for _ in 0..300 {
        for (k, fields) in &schema.fields {
            let mut rec = schema.make(&mut rng, k, fields, true);
            for n in extras.get(k).into_iter().flatten() {
                rec[n] = value(&mut rng, &schema.flags, k, n, true)
            }
            live.push(rec);
        }
    }
    // A hidden or already taken slot suppresses the entire loot reader.
    // Exercise each source with a complete window as well as randomized ones.
    for window in WORDS["loot.window"].as_array().unwrap() {
        for source in ["npc", "object", "item"] {
            live.push(json!({"kind":"loot","window":window,"src":source,"id":9,"map":7,"x":500,"y":500,"k":1,"items":{"101":2},"area":[17],"copper":3,"group":0}));
        }
    }
    let live = Value::Array(live);
    let mut g = Game::setup(Input::Journal(Value::Array(chunks), 0), false);
    records(&mut g, &live);
    g.fixture("proxy");
    g.fixture("harvest_read");
    consumers(&mut g);
    let mut read = reads(&mut g, "READ");
    let declared = g.eval("return HarvestChecklist.RecordKinds()");
    for (path, by) in &read {
        if let Some((k, f)) = path
            .strip_prefix("harvest:")
            .and_then(|p| p.split_once('.'))
            && f != "kind"
        {
            assert!(
                declared.get(k).is_some(),
                "{k} read by {by:?} without a declared taker"
            )
        }
    }
    drop(g);
    let mut loot = Game::new();
    loot.fixture("loot_live");
    records(&mut loot, &live);
    loot.fixture("proxy");
    loot.files("WowCompanion_Loot", "Loot");
    loot.exec("for _,rec in ipairs(LIVE) do HAND(RECORD(rec)) end");
    for (p, by) in reads(&mut loot, "READ") {
        read.entry(p).or_default().extend(by)
    }
    let count = read
        .iter()
        .filter(|(k, _)| k.starts_with("harvest:count."))
        .flat_map(|(_, v)| v.iter().cloned())
        .collect();
    read.insert("harvest:count".into(), count);
    check(
        shapes
            .into_iter()
            .map(|(k, s)| {
                let by = read.remove(&k).unwrap_or_default();
                (k, (by, format!("schemas {s:?}")))
            })
            .collect(),
        true,
    );
}
