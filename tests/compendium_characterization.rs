//! Step 0 characterization tests for Rust offline `compendium_lookup` and `compendium_search`
//! (`src/compendium.rs`). Records exact current behaviour across every sampled entity of §3.2
//! and explicitly marks known-wrong answers K9a-K9e (design.md §1.2 Disagreement 8, §2.7, §3.3 K9,
//! and Decision 5.5) for deliberate updates in Step 7. That it catches the fixes of K9a-K9c is
//! proved by `wc-dev plant tools/plants/compendium_characterization/rust -- wc-dev verify --suite compendium_int -- rust_compendium_characterization --nocapture`.

#[macro_use]
extern crate wc_tickets;

use serde_json::{Map, Value, json};
use std::{
    fs,
    io::{BufRead, BufReader, Write},
    path::Path,
    process::{Command, Stdio},
};

fn start_mcp() -> (std::process::Child, impl FnMut(&str, Value) -> Value) {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_wow-companion"));
    cmd.current_dir(env!("CARGO_MANIFEST_DIR"));
    for key in [
        "WOW_COMPANION_SLOT",
        "WOW_COMPANION_LAUNCH",
        "WOW_COMPANION_SOURCE_EXE",
        "WOW_COMPANION_WATCH_SOURCE",
    ] {
        cmd.env_remove(key);
    }
    let mut child = cmd
        .arg("mcp")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("spawn wow-companion mcp");
    let mut input = child.stdin.take().unwrap();
    let mut output = BufReader::new(child.stdout.take().unwrap()).lines();
    let mut id = 0u64;
    let call = move |name: &str, arguments: Value| -> Value {
        id += 1;
        writeln!(
            input,
            "{}",
            json!({
                "jsonrpc": "2.0",
                "id": id,
                "method": "tools/call",
                "params": { "name": name, "arguments": arguments }
            })
        )
        .unwrap();
        let line = output.next().expect("mcp response line").unwrap();
        let reply: Value = serde_json::from_str(&line).unwrap();
        assert_eq!(reply["id"], id);
        let result = &reply["result"];
        assert_eq!(result["isError"], false, "MCP error on {name}: {result}");
        serde_json::from_str(result["content"][0]["text"].as_str().unwrap()).unwrap()
    };
    (child, call)
}

#[test]
fn rust_compendium_characterization() {
    let (mut child, mut read) = start_mcp();

    // 1. Sampled entities across every kind (§3.2)
    let sampled: &[(&str, &[u32])] = &[
        ("npc", &[467, 1776, 54, 228, 1, 3128, 7156, 9033, 227853, 11098]),
        ("object", &[656399, 644437, 1731, 33]),
        ("quest", &[109, 4941, 376]),
        ("item", &[11816, 252850, 271994, 4870, 18675, 5966]),
    ];

    let mut lookups = Map::new();
    for &(kind, ids) in sampled {
        let mut group = Map::new();
        for &id in ids {
            let record = read("compendium_lookup", json!({ "kind": kind, "id": id }));
            group.insert(id.to_string(), record);
        }
        lookups.insert(kind.to_string(), Value::Object(group));
    }

    // 2. Search queries: names, prefixes, fragments, multi-word, kind-filtered, and role/title words
    let search_cases: &[(&str, Option<&str>, usize)] = &[
        ("Corina Steele", Some("npc"), 10),
        ("Avette Fellwood", Some("npc"), 10),
        ("Avette", Some("npc"), 10),
        ("Fellwood", Some("npc"), 10),
        ("Guild Vault", Some("object"), 10),
        ("Report to Gryan Stoutmantle", Some("quest"), 10),
        ("Hand of Justice", Some("item"), 10),
        ("justice HAND", None, 5),
        ("General Angerforge", Some("npc"), 10),
        ("Kul Tiras Sailor", Some("npc"), 10),
        ("Deadwood Den Watcher", Some("npc"), 10),
        ("Guardian Gloves", Some("item"), 10),
        ("Copper Vein", Some("object"), 10),
        ("Locked Chest", Some("object"), 10),
        ("Mailbox", Some("object"), 10),
        // Role & title queries (K9e / Decision 5.5: today name-only; Step 7 adds title + services)
        ("Bowyer", Some("npc"), 10),
        ("Riding Trainer", Some("npc"), 10),
        ("Guild bank", None, 10),
        ("Weaponsmith", Some("npc"), 10),
        ("Repair", Some("npc"), 10),
        ("Innkeeper", Some("npc"), 10),
        ("Auctioneer", Some("npc"), 10),
        ("Flight Master", Some("npc"), 10),
        ("Blacksmith", Some("npc"), 10),
        ("Leatherworking Trainer", Some("npc"), 10),
    ];

    let mut searches = Map::new();
    for &(query, kind, limit) in search_cases {
        let mut args = Map::new();
        args.insert("query".into(), json!(query));
        args.insert("limit".into(), json!(limit));
        if let Some(k) = kind {
            args.insert("kind".into(), json!(k));
        }
        let hits = read("compendium_search", Value::Object(args));
        let key = format!("{}:{}:{}", kind.unwrap_or("all"), limit, query);
        searches.insert(key, hits);
    }

    drop(read);
    assert!(child.wait().unwrap().success());

    // 3. Explicit K9a-K9e known-wrong summaries (design.md §1.2 Disagreement 8, §2.7, §3.3 K9, Decision 5.5)
    let npc3128 = &lookups["npc"]["3128"];
    let npc3128_drops_ids: Vec<u64> = npc3128["forever_crowd"]["drops"]
        .as_array()
        .map(|a| a.iter().filter_map(|x| x["id"].as_u64()).collect())
        .unwrap_or_default();
    let npc3128_drops_truncated = npc3128["forever_crowd"]["truncated"]["drops"].as_u64();
    let npc3128_has_quest_drops_field = !npc3128["forever_crowd"]["questDrops"].is_null();
    let item4870 = &lookups["item"]["4870"];
    let item4870_plain_npc_drops_has_3128 = item4870["forever_crowd"]["npcDrops"]
        .as_array()
        .is_some_and(|a| a.iter().any(|x| x["id"] == 3128));

    let npc9033 = &lookups["npc"]["9033"];
    let npc9033_drops_has_11816 = npc9033["forever_crowd"]["drops"]
        .as_array()
        .is_some_and(|a| a.iter().any(|x| x["id"] == 11816));
    let npc9033_has_group_drops_field = !npc9033["forever_crowd"]["groupDrops"].is_null();

    let quest109 = &lookups["quest"]["109"];
    let quest109_crowd_givers: Vec<u64> = quest109["forever_crowd"]["givers"]
        .as_array()
        .map(|a| a.iter().filter_map(|x| x["id"].as_u64()).collect())
        .unwrap_or_default();
    let quest109_baseline_givers: Vec<u64> = quest109["baseline_unverified"]["givers"]
        .as_array()
        .map(|a| a.iter().filter_map(|x| x["id"].as_u64()).collect())
        .unwrap_or_default();

    let npc7156 = &lookups["npc"]["7156"];
    let npc7156_crowd_deaths_maps: Vec<u64> = npc7156["forever_crowd"]["deaths"]
        .as_array()
        .map(|a| a.iter().filter_map(|x| x[0].as_u64()).collect())
        .unwrap_or_default();
    let npc7156_crowd_kill_cells_maps: Vec<u64> = npc7156["forever_crowd"]["kill_cells"]
        .as_array()
        .map(|a| a.iter().filter_map(|x| x[0].as_u64()).collect())
        .unwrap_or_default();
    let npc7156_baseline_spawns_on_1448 = npc7156["baseline_unverified"]["spawns"]
        .as_array()
        .map(|a| a.iter().filter(|x| x[0] == 1448).count())
        .unwrap_or(0);

    let search_bowyer_has_228 = searches["npc:10:Bowyer"]
        .as_array()
        .is_some_and(|a| a.iter().any(|x| x["id"] == 228));
    let search_guild_bank_has_656399 = searches["all:10:Guild bank"]
        .as_array()
        .is_some_and(|a| a.iter().any(|x| x["id"] == 656399));

    let known_wrong = json!({
        "K9a_qualified_loot_folded": {
            "finding": "Disagreement 8A (src/compendium.rs:222-240): discards |quest and |group qualifiers and folds them into plain drops / npcDrops",
            "decision": "Design §2.7.1 & §3.3 K9: parse |quest and |group into distinct structured fields (questDrops, groupDrops)",
            "target_step": "Step 7",
            "npc3128_plain_drops_has_item_118": npc3128_drops_ids.contains(&118),
            "npc3128_plain_drops_truncated": npc3128_drops_truncated,
            "npc3128_has_questDrops_field": npc3128_has_quest_drops_field,
            "item4870_plain_npcDrops_has_3128": item4870_plain_npc_drops_has_3128,
            "npc9033_plain_drops_has_group_item_11816": npc9033_drops_has_11816,
            "npc9033_has_groupDrops_field": npc9033_has_group_drops_field,
        },
        "K9b_quest109_baseline_givers_dropped": {
            "finding": "Disagreement 8B (src/compendium.rs:401-406): suppresses ALL Baseline givers whenever EG Link has any giver (drops npc:233, npc:237 on Quest 109)",
            "decision": "Design §2.7.3 & §3.3 K9: per-entity quest giver/ender Baseline gap-fill matching Lua BookZoneModel.reference",
            "target_step": "Step 7",
            "quest109_crowd_givers": quest109_crowd_givers,
            "quest109_baseline_givers": quest109_baseline_givers,
        },
        "K9c_npc7156_baseline_spawns_not_suppressed_by_died_or_kill_cells": {
            "finding": "Disagreement 8C (src/compendium.rs:542): suppresses Baseline spawns using eg.points only, ignoring eg.deaths and DropTables kill_cells (12 Baseline spawns leaked on map 1448)",
            "decision": "Design §2.7.2 & §3.3 K9: include eg.deaths, eg.near, and DropTables kill_cells in map suppression set",
            "target_step": "Step 7",
            "npc7156_crowd_has_1448_deaths": npc7156_crowd_deaths_maps.contains(&1448),
            "npc7156_crowd_has_1448_kill_cells": npc7156_crowd_kill_cells_maps.contains(&1448),
            "npc7156_baseline_spawns_on_1448": npc7156_baseline_spawns_on_1448,
        },
        "K9e_search_name_only_no_title_or_services": {
            "finding": "Design §5.5 (src/compendium.rs:634-660): compendium_search indexes entity names only, missing titles ('Bowyer') and services ('Guild bank')",
            "decision": "Decision 5.5: add title and services tokens to Rust compendium_search",
            "target_step": "Step 7",
            "search_bowyer_includes_228": search_bowyer_has_228,
            "search_guild_bank_includes_656399": search_guild_bank_has_656399,
        }
    });

    // Direct sanity assertions on today's known-wrong behaviour (Step 0 baseline)
    assert!(item4870_plain_npc_drops_has_3128 && !npc3128_has_quest_drops_field, "K9a item 4870 / NPC 3128 baseline");
    assert!(npc9033_drops_has_11816 && !npc9033_has_group_drops_field, "K9a NPC 9033 baseline");
    assert!(quest109_baseline_givers.is_empty(), "K9b Quest 109 baseline");
    assert_eq!(npc7156_baseline_spawns_on_1448, 12, "K9c NPC 7156 baseline");
    assert!(!search_bowyer_has_228, "K9e Bowyer baseline");
    assert!(!search_guild_bank_has_656399, "K9e Guild bank baseline");

    let actual = json!({
        "schema_version": 1,
        "known_wrong": known_wrong,
        "lookups": Value::Object(lookups),
        "searches": Value::Object(searches),
    });

    let golden_path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/compendium_rust_golden.json");
    if std::env::var("WC_RECORD_GOLDEN").as_deref() == Ok("1") {
        let mut text = serde_json::to_string_pretty(&actual).unwrap();
        text.push('\n');
        fs::write(&golden_path, text).unwrap();
        return;
    }

    let expected_text = fs::read_to_string(&golden_path)
        .unwrap_or_else(|e| panic!("Missing golden {}: {e} (run with WC_RECORD_GOLDEN=1)", golden_path.display()));
    let expected: Value = serde_json::from_str(&expected_text).unwrap();
    if expected != actual {
        let mut diffs = Vec::new();
        collect_diffs(&expected, &actual, "$", &mut diffs);
        panic!(
            "Rust compendium characterization diverged ({} diffs):\n{}",
            diffs.len(),
            diffs.iter().take(40).cloned().collect::<Vec<_>>().join("\n")
        );
    }
}

fn collect_diffs(expected: &Value, actual: &Value, path: &str, out: &mut Vec<String>) {
    if expected == actual {
        return;
    }
    match (expected, actual) {
        (Value::Object(em), Value::Object(am)) => {
            for (k, ev) in em {
                match am.get(k) {
                    Some(av) => collect_diffs(ev, av, &format!("{path}.{k}"), out),
                    None => out.push(format!("{path}.{k}: missing key (expected {ev})")),
                }
            }
            for (k, av) in am {
                if !em.contains_key(k) {
                    out.push(format!("{path}.{k}: unexpected key ({av})"));
                }
            }
        }
        (Value::Array(ea), Value::Array(aa)) => {
            if ea.len() != aa.len() {
                out.push(format!("{path}: len {} != {}", ea.len(), aa.len()));
                return;
            }
            for (i, (ev, av)) in ea.iter().zip(aa.iter()).enumerate() {
                collect_diffs(ev, av, &format!("{path}[{i}]"), out);
            }
        }
        _ => out.push(format!("{path}: {expected} != {actual}")),
    }
}
