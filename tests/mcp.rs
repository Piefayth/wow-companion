//! Real stdio clients sharing one private launch with the CLI.
use serde_json::{Value, json};
use std::{fs, io::{BufRead, BufReader, Write}, process::{Command, Stdio}};

fn start(mut cmd: Command) -> (std::process::Child, impl FnMut(&str, Value) -> Value + Send) {
    let mut child = cmd.arg("mcp").stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
    let mut input = child.stdin.take().unwrap();
    let mut output = BufReader::new(child.stdout.take().unwrap()).lines();
    let call = move |name: &str, arguments: Value| {
        writeln!(input, "{}", json!({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":name,"arguments":arguments}})).unwrap();
        let reply: Value = serde_json::from_str(&output.next().unwrap().unwrap()).unwrap();
        assert_eq!(reply["id"], 1);
        assert_eq!(reply["jsonrpc"], "2.0");
        reply["result"].clone()
    };
    (child, call)
}

#[test]
fn bundled_records_need_no_launch() {
    let mut command = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    for key in ["WOW_COMPANION_SLOT", "WOW_COMPANION_LAUNCH", "WOW_COMPANION_SOURCE_EXE", "WOW_COMPANION_WATCH_SOURCE"] {
        command.env_remove(key);
    }
    let (mut child, mut call) = start(command);
    assert_eq!(call("chat_draft",json!({"text":"no launch"}))["isError"],true);
    let mut read = |name: &str, args: Value| -> Value {
        let response = call(name,args);
        assert_eq!(response["isError"],false,"{response}");
        serde_json::from_str(response["content"][0]["text"].as_str().unwrap()).unwrap()
    };
    for id in [4742,4743,7848] {
        let q = read("compendium_lookup",json!({"kind":"quest","id":id}));
        let b = &q["baseline_unverified"];
        let npc = if id == 7848 {14387} else {10299};
        assert_eq!(b["source"], "QuestieDB-Forever v1.1.14");
        assert_eq!(b["givers"][0]["id"], npc);
        assert_eq!(b["enders"][0]["id"], npc);
        assert!(b["givers"][0]["name"].is_string());
        if id == 7848 {
            assert_eq!(q["name_tier"],"baseline_unverified");
            assert_eq!(b["objectives"][0]["name"],"Core Fragment");
        } else {
            assert_eq!(q["name_tier"],"forever_crowd");
            let link = if id==4742 {"next"} else {"pre"};
            assert!(!q["forever_crowd"][link].is_null());
            assert!(b[link].is_null() && b["objectives"].is_null());
        }
    }
    let npc = read("compendium_lookup",json!({"kind":"npc","id":10296}));
    assert_eq!(npc["name"],"Vaelan");
    assert_eq!(npc["baseline_unverified"]["instances"][0]["area"],1583);
    assert!(npc["baseline_unverified"]["spawns"].is_null());
    let item = read("compendium_lookup",json!({"kind":"item","id":11815}));
    assert_eq!(item["name"],"Hand of Justice");
    let boss = &item["baseline_unverified"]["npcDrops"][0];
    assert_eq!(boss["id"],9019);
    assert_eq!(boss["name"],"Emperor Dagran Thaurissan");
    let object = read("compendium_lookup",json!({"kind":"object","id":31}));
    assert!(object["forever_crowd"]["spawns"].is_array());
    assert!(object["baseline_unverified"]["spawns"].is_null());
    for (query,kind,id) in [("Seal of Ascension","quest",4742),("Vaelan","npc",10296),("Hand of Justice","item",11815)] {
        let found = read("compendium_search",json!({"query":query,"kind":kind}));
        assert_eq!(found[0]["id"],id,"{found}");
        assert_eq!(found[0]["name"],query);
    }
    let found = read("compendium_search",json!({"query":"justice HAND","limit":1}));
    assert_eq!(found.as_array().unwrap().len(),1);
    for bad in [json!({"query":" "}),json!({"query":"abc","limit":41}),json!({"query":"a","kind":"vendor"})] {
        assert_eq!(call("compendium_search",bad)["isError"],true);
    }
    drop(call);
    assert!(child.wait().unwrap().success());
}

#[test]
fn drafts_share_claims_and_recheck_the_leader_on_every_call() {
    let root = std::env::temp_dir().join(format!("wc-mcp-{}", std::process::id()));
    let local = root.join("wow-companion");
    let run = local.join("runs/42");
    fs::create_dir_all(&run).unwrap();
    let leader = |attempt| fs::write(local.join("ledger.json"), json!({
        "claims":{}, "words":{"42":["player","test"]}, "withdrawn":{}, "modules":{}, "resets":{},
        "actions":[], "next":{}, "lines":[], "jobs":[[42,"","running"]],
        "leaders":{"":{"lead":42,"attempt":attempt,"interrupted":false,"sent":0,"last":[0,0]}}
    }).to_string()).unwrap();
    leader(1);
    let command = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
        cmd.env("LOCALAPPDATA", &root).env("WOW_COMPANION_SLOT","").env("WOW_COMPANION_LAUNCH",":42:1")
            .env_remove("WOW_COMPANION_SOURCE_EXE").env_remove("WOW_COMPANION_WATCH_SOURCE");
        cmd
    };
    let (mut child, mut call) = start(command());
    for (key, value) in [
        ("WOW_COMPANION_SLOT", None), ("WOW_COMPANION_LAUNCH", None),
        ("WOW_COMPANION_LAUNCH", Some("r1:42:1")), ("WOW_COMPANION_LAUNCH", Some(":43:1")),
    ] {
        let mut cmd = command();
        if let Some(value) = value { cmd.env(key, value); } else { cmd.env_remove(key); }
        let (mut client, mut wrong) = start(cmd);
        assert_eq!(wrong("chat_draft",json!({"text":"late"}))["isError"], true);
        drop(wrong);
        assert!(client.wait().unwrap().success());
    }
    let panel = run.join("panel-1.json");
    let snapshot = |file: &str| serde_json::from_slice::<Value>(&fs::read(run.join(file)).unwrap()).unwrap();
    let section = json!({"kind":"map","map":1});
    assert_eq!(call("panel_draft",json!({"sections":[section]}))["isError"], false);
    fs::rename(&panel, panel.with_extension("claimed")).unwrap();
    assert_eq!(call("panel_draft",json!({"title":"Route"}))["isError"], false);
    let saved = snapshot("panel-1.json");
    assert_eq!(saved, json!([":42:1",2,{"sections":[section],"title":"Route"}]));
    let error = call("panel_draft",json!({"sections":[{"kind":"map"}]}));
    assert_eq!(error["content"][0]["text"], "panel.sections[2].map: required");
    for invalid in [json!({"title":null}), json!({"clear":true,"title":"lost"}), json!({"slot":"r1"})] {
        assert_eq!(call("panel_draft",invalid)["isError"], true);
    }
    assert_eq!(snapshot("panel-1.json"), saved);
    assert_eq!(call("panel_draft",json!({"replace":true,"views":[{"label":"Gear","to":"item:1"}]}))["isError"], false);
    assert!(snapshot("panel-1.json")[2].get("sections").is_none());
    assert!(command().args(["panel-draft","main","--clear"]).status().unwrap().success());
    assert!(snapshot("panel-1.json")[2].is_null());

    assert_eq!(call("chat_draft",json!({"text":"**Hi**"}))["isError"], false);
    std::thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                let (mut client, mut append) = start(command());
                assert_eq!(append("chat_draft",json!({"append":true,"text":"!"}))["isError"], false);
                assert_eq!(append("panel_draft",json!({"sections":[section]}))["isError"], false);
                drop(append);
                assert!(client.wait().unwrap().success());
            });
        }
    });
    assert_eq!(snapshot("panel-1.json")[2]["sections"], json!(vec![section; 4]));
    let error = call("chat_draft",json!({"append":true,"text":"x".repeat(16384)}));
    assert_eq!(error["content"][0]["text"], "Chat draft exceeds 16 KiB");
    assert_eq!(snapshot("chat-1.json"), json!([":42:1",5,"**Hi**!!!!"]));
    assert!(command().args(["chat-draft","main","--clear"]).status().unwrap().success());
    assert_eq!(snapshot("chat-1.json")[2], "");
    leader(2);
    for name in ["panel_draft","chat_draft"] {
        let error = call(name,json!({"clear":true}));
        assert_eq!(error["isError"], true);
        assert_eq!(error["content"][0]["text"], "draft must belong to this running launch");
    }
    assert!(!run.join("chat-2.json").exists() && !run.join("panel-2.json").exists());
    drop(call);
    assert!(child.wait().unwrap().success());
    fs::remove_dir_all(root).unwrap();
}
