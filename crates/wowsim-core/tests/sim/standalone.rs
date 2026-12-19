//! Carry the actual logout files across independent clients without Link or an archive.
use super::*;
#[path = "../shared/limits.rs"]
mod limits;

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
    let V::String(text) = text else {
        panic!("expected SavedVariables text")
    };
    text.into_bytes()
}

// One week, the original journal and thirteen weeks at the same rate.
const SIZES: [usize; 3] = [540, 1587, 7021];

fn journals(names: &V) -> [(usize, Vec<u8>, V); SIZES.len()] {
    session(&root(), &[], |s| {
        s.sim.manage_addons(&root(), &[], Saves::new()).unwrap();
        s.sim.load_addon("Harvest").unwrap();
        s.sim.event("PLAYER_ENTERING_WORLD", true).unwrap();
        s.lua(include_str!("record.lua"));
        SIZES.map(|chunks| {
            let kills = s.lua(&format!("return Record({chunks})"));
            // Fork at each logout so the longer journals keep recording uninterrupted.
            let live = (chunks != SIZES[SIZES.len() - 1]).then(|| s.sim.snapshot());
            s.sim.event("PLAYER_LOGOUT", ()).unwrap();
            s.lua(&format!("assert(Harvest.Chunks() == {chunks})"));
            s.clean();
            let data = save(s, names);
            if let Some(live) = live {
                s.sim.restore(&live);
            }
            (chunks, data, kills)
        })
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
        s.wait_until(
            1. / 60.,
            600,
            "local u=WowCompanionCompendium.BookUI return not (u.waiting or (u.model and u.model.waiting) or HarvestChecklist.BookStore.pending('Compendium paint'))",
        )
        .unwrap();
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
    let mut eager: Vec<_> = installed
        .iter()
        .filter(|(_, meta)| meta["eager"] == true)
        .map(|(name, _)| name.clone())
        .collect();
    eager.sort();
    let mut footprint = None;
    for (chunks, data, kills) in journals(&installed["Harvest"]["account"]) {
        let mut saves: Saves = installed.keys().map(|k| (k.clone(), vec![])).collect();
        saves.insert("Harvest".into(), data);
        for (phase, restored) in [("cold", 0), ("warm", chunks), ("patched", chunks + 1)] {
            saves = session(&root(), &[], |s| {
                s.do_op(json!({"op":"probe","per_ms":latency::PER_MS}));
                if phase == "patched" {
                    s.lua("local v,b=GetBuildInfo() SetBuildInfo(v,tostring(tonumber(b)+1))");
                }
                s.sim.eval_json(TRACE, "@trace", &spec["owners"]).unwrap();
                let mut loaded = s.pack.boot_installed(s.sim, saves).unwrap();
                loaded.sort();
                assert_eq!(loaded, eager);
                s.lua("WaitJournal()");
                let cut = if restored == 0 { chunks } else { restored + 1 };
                s.lua(&format!("CheckJournal({cut},{restored},{kills})"));
                pages(s);
                if phase == "cold" {
                    s.lua(include_str!("../checklist/spatial.lua"));
                    s.lua("Survey()");
                }
                if phase != "patched" {
                    let cells = s.lua(&format!("return GridCells({chunks})"));
                    assert_eq!(&cells, footprint.get_or_insert_with(|| cells.clone()));
                }
                s.sim.event("PLAYER_LOGOUT", ()).unwrap();
                s.lua("CheckReads()");
                s.clean();
                let mut next = Saves::new();
                for (addon, meta) in installed {
                    let mut data = save(s, &meta["account"]);
                    if addon == "Harvest" || addon == "Harvest_Checklist" {
                        assert!(!data.is_empty());
                        println!("{chunks} {phase} {addon}.lua {} bytes", data.len());
                        if addon == "Harvest" {
                            assert!(data.len() < 4096);
                        } else {
                            assert!(data.len() < limits::LUA_FILE_BYTES);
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
