//! Keep WoWSim's standalone FSB2 recordings in sync with the companion's wire catalog.
use serde_json::{Value, json};
use std::{fs, path::Path, process::{Command, Stdio}};

fn recording(file: &str, panels: &[(u16, Value)]) {
    let mut first = 1;
    let mut batches = Vec::new();
    for (i, (page, body)) in panels.iter().enumerate() {
        let request = json!({
            "generation":1, "seq":i+1, "first":first, "slot":"", "rev":i+1,
            "page":page, "job":0, "writer":0, "body":body
        });
        let mut child = Command::new(env!("CARGO_BIN_EXE_wow-companion"))
            .arg("sim-stream").stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
        serde_json::to_writer(child.stdin.take().unwrap(), &request).unwrap();
        let output = child.wait_with_output().unwrap();
        assert!(output.status.success());
        let frames: Vec<Vec<u8>> = serde_json::from_slice(&output.stdout).unwrap();
        first += frames.len();
        batches.push(frames);
    }
    let path = Path::new("crates/wowsim-core").join(file);
    let generated = serde_json::to_string(&batches).unwrap();
    if std::env::var_os("WC_WRITE_CATALOG").is_some() {
        fs::write(&path, &generated).unwrap();
    }
    assert!(fs::read_to_string(path).unwrap() == generated,
        "stale {file}: run catalog_is_current with WC_WRITE_CATALOG=1");
}

#[test]
fn catalog_is_current() {
    recording("tests/sim/combat.json", &[
        (1, json!({"title":"Live Raid Prep", "lead":"Streamed over FSB2 on idle slot", "sections":[
            {"kind":"facts","label":"Checklist","rows":[
                {"label":"Elixirs","kind":"count","n":5}, {"label":"Flasks","kind":"count","n":2}
            ]},
            {"kind":"list","label":"Supplies","entries":[{"to":"item:8170","note":"Rugged Leather"}]}
        ]})),
        (2, json!({"title":"Raid Supplies","sections":[
            {"kind":"facts","label":"Updated","rows":[{"label":"Elixirs","kind":"count","n":8}]}
        ]})),
    ]);

    let title = "Orgrimmar Raid Prep";
    let value = json!({"label":"Bag Value","value":"342g 15s","tone":"good"});
    let lotus = json!({"label":"Black Lotus","kind":"money","copper":885000});
    let leather = json!({"label":"Rugged Leather","kind":"money","copper":1435});
    let plan = |scan, post, item, mail| json!({"kind":"plan","label":"Checklist","steps":[
        {"id":"scan","label":"Scan Horde AH prices","state":scan},
        {"id":"post","label":item,"state":post},
        {"id":"mail","label":mail,"state":"queued"}
    ]});
    recording("src/bin/storyboard/draft.json", &[
        (1, json!({"title":title,"lead":"Drafting plan (1/3)...","sections":[
            {"kind":"summary","label":"Overview","items":[
                {"label":"Status","value":"Scanning","tone":"gold"}, {"label":"Steps","value":"0/3"}
            ]},
            plan("running","queued","Post Black Lotus","Collect Mailbox gold")
        ]})),
        (1, json!({"title":title,"lead":"Live AH facts loaded (2/3)","sections":[
            {"kind":"summary","label":"Overview","items":[value,{"label":"Steps","value":"1/3"}]},
            {"kind":"facts","label":"Horde Auction House","rows":[lotus,leather]},
            plan("done","running","Post Black Lotus","Collect Mailbox gold")
        ]})),
        (1, json!({"title":title,"lead":"Live market & errands snapshot over FSB2","sections":[
            {"kind":"summary","label":"Overview","items":[value,
                {"label":"Inbox Gold","value":"7g 75s","tone":"gold"}, {"label":"Ready","value":"3/4","sub":"Steps"}
            ]},
            {"kind":"facts","label":"Horde Auction House","rows":[lotus,leather,{"label":"Active Posts","kind":"count","n":2}]},
            plan("done","running","Post Black Lotus & Devilsaur Leather","Collect auction payouts from Mailbox"),
            {"kind":"table","label":"Bag Stock","columns":[
                {"title":"Item","align":"left"}, {"title":"Qty","align":"right"}, {"title":"AH Floor","align":"right"}
            ],"rows":[
                {"id":"lotus","cells":["Black Lotus","3","88g 50s"]},
                {"id":"leather","cells":["Rugged Leather","20","14s 35c"]},
                {"id":"crystal","cells":["Arcane Crystal","2","48g 50s"]}
            ]}
        ]})),
    ]);
}
