//! Standalone lifecycle, journal pruning, and pass-grid storage invariants.
use super::*;
use std::sync::OnceLock;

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

fn standalone_spec() -> &'static V {
    static SPEC: OnceLock<V> = OnceLock::new();
    SPEC.get_or_init(|| {
        session(&root(), &[], |s| {
            s.lua(TRACE);
            s.do_op(json!({"op":"boot"}));
            s.lua("return Standalone()")
        })
    })
}

fn collect_saves(s: &mut Session, installed: &serde_json::Map<String, V>) -> Saves {
    let mut next = Saves::new();
    for (addon, meta) in installed {
        let mut data = save(s, &meta["account"]);
        if addon == "Harvest" || addon == "Harvest_Checklist" {
            assert!(!data.is_empty(), "{addon} SavedVariables unexpectedly empty");
        }
        data.extend(save(s, &meta["character"]));
        next.insert(addon.clone(), data);
    }
    next
}

fn record_journal(names: &V, chunks: usize, maps: usize, species: usize, with_kills: bool) -> (Vec<u8>, V) {
    session(&root(), &[], |s| {
        s.sim.manage_addons(&root(), &[], Saves::new()).unwrap();
        s.sim.load_addon("Harvest").unwrap();
        s.sim.event("PLAYER_ENTERING_WORLD", true).unwrap();
        s.lua(TRACE);
        let kills = s.lua(&format!("return RecordChunks({chunks},{maps},{species},{with_kills})"));
        s.sim.event("PLAYER_LOGOUT", ()).unwrap();
        s.lua(&format!("assert(Harvest.Chunks() == {chunks})"));
        s.clean();
        (save(s, names), kills)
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
fn standalone_lifecycle() {
    let spec = standalone_spec();
    let installed = spec["installed"].as_object().unwrap();
    let mut eager: Vec<_> = installed
        .iter()
        .filter(|(_, meta)| meta["eager"] == true)
        .map(|(name, _)| name.clone())
        .collect();
    eager.sort();

    let chunks = 3;
    let (data, kills) = record_journal(&installed["Harvest"]["account"], chunks, 2, 2, true);
    let mut saves: Saves = installed.keys().map(|k| (k.clone(), vec![])).collect();
    saves.insert("Harvest".into(), data);

    let mut original_build = String::new();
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
            let build = s.lua("return select(2, GetBuildInfo())").as_str().unwrap().to_string();
            match phase {
                "cold" => {
                    original_build = build.clone();
                    s.lua(include_str!("../checklist/spatial.lua"));
                    s.lua("Survey()");
                    s.lua(&format!(
                        "assert(HarvestChecklistDB.later.build == {build:?} and next(HarvestChecklistDB.later.places))"
                    ));
                }
                "warm" => {
                    assert_eq!(build, original_build);
                    s.lua(&format!(
                        "assert(HarvestChecklistDB.later.build == {build:?} and next(HarvestChecklistDB.later.places))"
                    ));
                    s.lua(include_str!("../checklist/spatial.lua"));
                    s.lua("Survey()");
                }
                "patched" => {
                    assert_ne!(build, original_build);
                    // Trigger later-cache access after the build bump; stale build cache must be
                    // invalidated and rebuilt under the new build.
                    s.lua(include_str!("../checklist/spatial.lua"));
                    s.lua(&format!(
                        "assert(HarvestChecklistDB.later.build == {original_build:?})"
                    ));
                    s.lua("Survey()");
                    s.lua(&format!(
                        "local k = HarvestChecklistDB.later assert(k.build == {build:?} and next(k.places))"
                    ));
                }
                _ => unreachable!(),
            }
            s.sim.event("PLAYER_LOGOUT", ()).unwrap();
            s.lua("CheckReads()");
            s.clean();
            collect_saves(s, installed)
        });
    }
}

fn harvest_session(chunks: usize, body: &str) {
    session(&root(), &[], |s| {
        s.sim.manage_addons(&root(), &[], Saves::new()).unwrap();
        s.sim.load_addon("Harvest").unwrap();
        s.sim.event("PLAYER_ENTERING_WORLD", true).unwrap();
        s.lua(TRACE);
        s.lua(&format!("RecordChunks({chunks}, 1, 1, false)"));
        s.sim.event("PLAYER_LOGOUT", ()).unwrap();
        s.lua(
            r#"
            function Keys(t)
                local out = {}
                for k in pairs(t) do out[#out + 1] = k end
                table.sort(out)
                return table.concat(out, ",")
            end
            "#,
        );
        s.lua(body);
        s.clean();
    });
}

#[test]
fn harvest_pruning() {
    // Without a copier: H.Covered drops chunks <= cut and roots < cut, ignoring bad cuts/roots.
    harvest_session(
        4,
        r#"
        local seq, chunks, _, m = Harvest.Chunks()
        assert(seq == 4 and Keys(chunks) == "1,2,3,4" and Keys(m.roots) == "1,2,3,4")
        local r = {}
        for k, v in pairs(m.roots) do r[k] = v end

        -- Bad arguments or mismatched roots must drop nothing.
        Harvest.Covered("2", r[2])
        Harvest.Covered(2, r[2] + 1)
        Harvest.Covered(99, r[2])
        assert(Keys(chunks) == "1,2,3,4" and Keys(m.roots) == "1,2,3,4")

        -- Partial cut drops chunks <= 2 and roots < 2, preserving root 2 and later.
        Harvest.Covered(2, r[2])
        assert(Keys(chunks) == "3,4", "chunks after Covered(2): " .. Keys(chunks))
        assert(Keys(m.roots) == "2,3,4", "roots after Covered(2): " .. Keys(m.roots))
        assert(m.roots[2] == r[2] and m.roots[3] == r[3] and m.roots[4] == r[4])

        -- Full cut drops all chunks and keeps only the final root.
        Harvest.Covered(4, r[4])
        assert(Keys(chunks) == "", "chunks after Covered(4): " .. Keys(chunks))
        assert(Keys(m.roots) == "4", "roots after Covered(4): " .. Keys(m.roots))
        assert(m.roots[4] == r[4])
        "#,
    );

    // With a copier: chunks and roots are held back until min(covered, copied).
    harvest_session(
        4,
        r#"
        local _, chunks, install, m = Harvest.Chunks()
        local gen = m.generation
        local r = {}
        for k, v in pairs(m.roots) do r[k] = v end

        -- Copier declares itself with no progress yet; H.Covered alone must hold everything back.
        Harvest.Copied()
        Harvest.Covered(3, r[3])
        assert(Keys(chunks) == "1,2,3,4" and Keys(m.roots) == "1,2,3,4")

        -- Mismatched install, generation, or root must not advance the copier.
        Harvest.Copied("wrong", gen, 2, r[2])
        Harvest.Copied(install, "wrong", 2, r[2])
        Harvest.Copied(install, gen, 2, r[2] + 1)
        assert(Keys(chunks) == "1,2,3,4" and Keys(m.roots) == "1,2,3,4")

        -- copied(2) < covered(3) => drop through min(3, 2) = 2.
        Harvest.Copied(install, gen, 2, r[2])
        assert(Keys(chunks) == "3,4", "chunks at min(3,2): " .. Keys(chunks))
        assert(Keys(m.roots) == "2,3,4", "roots at min(3,2): " .. Keys(m.roots))

        -- copied(4) > covered(3) => drop through min(3, 4) = 3, holding chunk 4 back.
        Harvest.Copied(install, gen, 4, r[4])
        assert(Keys(chunks) == "4", "chunks at min(3,4): " .. Keys(chunks))
        assert(Keys(m.roots) == "3,4", "roots at min(3,4): " .. Keys(m.roots))

        -- covered catches up to 4 => drop through min(4, 4) = 4.
        Harvest.Covered(4, r[4])
        assert(Keys(chunks) == "", "chunks at min(4,4): " .. Keys(chunks))
        assert(Keys(m.roots) == "4", "roots at min(4,4): " .. Keys(m.roots))
        "#,
    );

    // Copier reporting before any H.Covered must hold everything back until H.Covered arrives.
    harvest_session(
        3,
        r#"
        local _, chunks, install, m = Harvest.Chunks()
        local r = {}
        for k, v in pairs(m.roots) do r[k] = v end

        Harvest.Copied(install, m.generation, 2, r[2])
        assert(Keys(chunks) == "1,2,3" and Keys(m.roots) == "1,2,3")

        Harvest.Covered(3, r[3])
        assert(Keys(chunks) == "3" and Keys(m.roots) == "2,3")
        "#,
    );
}

fn check_revisit(
    label: &str,
    before: &V,
    after: &V,
    want_entries: usize,
    expected: impl Fn(u64) -> u64,
) {
    let b = before.as_object().unwrap();
    let a = after.as_object().unwrap();
    assert_eq!(b.len(), want_entries, "{label} entry count");
    assert_eq!(b.len(), a.len(), "{label} added/removed entries");
    for (key, cells1) in b {
        let c1 = cells1.as_object().unwrap();
        let c2 = a
            .get(key)
            .unwrap_or_else(|| panic!("missing {label} key {key}"))
            .as_object()
            .unwrap();
        assert!(!c1.is_empty());
        assert_eq!(c1.len(), c2.len(), "{label} {key} added/removed cells");
        for (cell, v1) in c1 {
            let n1 = v1.as_u64().unwrap();
            let n2 = c2
                .get(cell)
                .unwrap_or_else(|| panic!("{label} {key} missing cell {cell}"))
                .as_u64()
                .unwrap();
            assert_eq!(n2, expected(n1), "{label} {key} cell {cell}: {n1} -> {n2}");
        }
    }
}

#[test]
fn grid_storage() {
    let spec = standalone_spec();
    let installed = spec["installed"].as_object().unwrap();

    // Chunk 1: 2 maps x 2 species at fixed coordinates.
    let (data, _) = record_journal(&installed["Harvest"]["account"], 1, 2, 2, false);
    let mut saves: Saves = installed.keys().map(|k| (k.clone(), vec![])).collect();
    saves.insert("Harvest".into(), data);

    // Session 1 (cold): resolve all 4 species, verify one exposure per source:map,
    // one passes per npc:map, shared in-memory exposure, then revisit the exact same
    // coordinates in chunk 2 before logging out.
    let (saves, first) = session(&root(), &[], |s| {
        s.sim.eval_json(TRACE, "@trace", &spec["owners"]).unwrap();
        s.pack.boot_installed(s.sim, saves).unwrap();
        s.lua("WaitJournal()");
        s.lua(include_str!("../checklist/spatial.lua"));
        s.lua("Survey()");
        let first = s.lua("return GridSnapshot(2, 4, 1)");
        s.lua("RecordPass(2, 2, false)");
        s.sim.event("PLAYER_LOGOUT", ()).unwrap();
        s.lua("CheckReads()");
        s.clean();
        (collect_saves(s, installed), first)
    });

    // Session 2 (warm): fold chunk 2, resume from saved later.places and merge pass 2.
    // Revisiting the same cells must increment E and Y counts without adding any keys.
    let second = session(&root(), &[], |s| {
        s.sim.eval_json(TRACE, "@trace", &spec["owners"]).unwrap();
        s.pack.boot_installed(s.sim, saves).unwrap();
        s.lua("WaitJournal()");
        s.lua(include_str!("../checklist/spatial.lua"));
        s.lua("Survey()");
        let second = s.lua("return GridSnapshot(2, 4, 2)");
        s.sim.event("PLAYER_LOGOUT", ()).unwrap();
        s.lua("CheckReads()");
        s.clean();
        second
    });

    // Exposure E counts visits (+1); sighting weights Y (UNIT = 2^32 per pass) double on an identical revisit.
    check_revisit("exposure", &first["exposures"], &second["exposures"], 2, |n| n + 1);
    check_revisit("passes", &first["passes"], &second["passes"], 4, |n| n * 2);
}
