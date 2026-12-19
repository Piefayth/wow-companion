//! Carry the actual logout files across independent clients without Link or an archive.
use super::*;

const TRACE: &str = include_str!("standalone.lua");
type Saves = BTreeMap<String, Vec<u8>>;

fn save(s: &mut Session, names: &V) -> Vec<u8> {
    if !names.is_array() {
        return vec![];
    }
    let text = s
        .sim
        .eval_json(
            include_str!("../../src/bin/latency/save.lua"),
            "@save",
            names,
        )
        .unwrap();
    s.sim
        .eval_json(
            "assert(loadstring(..., '@SavedVariables'))",
            "@compile",
            &text,
        )
        .unwrap();
    text.as_str().unwrap().as_bytes().to_vec()
}

fn journal(chunks: usize, names: &V) -> Vec<u8> {
    session(&root(), &[], |s| {
        s.sim.manage_addons(&root(), &[], Saves::new()).unwrap();
        s.sim.load_addon("Harvest").unwrap();
        s.sim.event("PLAYER_ENTERING_WORLD", true).unwrap();
        s.sim
            .eval_json(include_str!("record.lua"), "@journal", &json!(chunks))
            .unwrap();
        s.clean();
        save(s, names)
    })
}

fn pages(s: &mut Session) {
    s.do_op(json!({"op":"size","size":"medium"}));
    for (page, want) in [
        ("home", "home"),
        ("zone", "list:zone:1454"),
        ("services", "list:services:"),
        ("item", "thing:item:8170"),
    ] {
        s.do_op(json!({"op":"goto","screen":format!("compendium:{page}")}));
        s.frames(60);
        assert_eq!(s.lua("return Page()"), want);
        s.clean();
    }
}

#[test]
fn bounded_standalone_saves() {
    let spec = session(&root(), &[], |s| {
        s.lua(TRACE);
        s.do_op(json!({"op":"boot"}));
        s.lua("return Standalone()")
    });
    let installed = spec["installed"].as_object().unwrap();
    // One week, the original 1,587-chunk journal, and thirteen weeks at its rate.
    for chunks in [540, 1587, 7021] {
        let mut saves: Saves = installed.keys().map(|k| (k.clone(), vec![])).collect();
        saves.insert(
            "Harvest".into(),
            journal(chunks, &spec["installed"]["Harvest"]["account"]),
        );
        for (phase, restored) in [("cold", 0), ("warm", chunks), ("patched", chunks + 1)] {
            saves = session(&root(), &[], |s| {
                s.do_op(json!({"op":"probe","per_ms":latency::PER_MS}));
                if phase == "patched" {
                    s.lua("local v,b=GetBuildInfo() SetBuildInfo(v,tostring(tonumber(b)+1))");
                }
                s.sim.eval_json(TRACE, "@trace", &spec["owners"]).unwrap();
                let loaded = s.pack.boot_installed(s.sim, saves).unwrap();
                let mut last = V::Null;
                loop {
                    let work = s.lua("return JournalProgress()");
                    if work.is_null() {
                        break;
                    }
                    assert_ne!(work, last, "journal stalled during {phase}");
                    last = work;
                    s.frames(60);
                }
                let cut = if restored == 0 { chunks } else { restored + 1 };
                s.lua(&format!("CheckJournal({cut},{restored},{chunks})"));
                pages(s);
                s.sim.event("PLAYER_LOGOUT", ()).unwrap();
                s.lua("CheckReads()");
                s.clean();
                let mut next = Saves::new();
                for (addon, meta) in installed {
                    if meta["eager"] == true {
                        assert!(loaded.contains(addon), "{addon}");
                    }
                    let mut data = save(s, &meta["account"]);
                    if addon == "Harvest" || addon == "Harvest_Checklist" {
                        assert!(!data.is_empty());
                        println!("{chunks} {phase} {addon}.lua {} bytes", data.len());
                        if addon == "Harvest" {
                            assert!(data.len() < 4096);
                        } else {
                            assert!(data.len() < 32_000_000);
                        }
                    }
                    data.extend(save(s, &meta["character"]));
                    next.insert(addon.clone(), data);
                }
                next
            });
        }
    }
}
