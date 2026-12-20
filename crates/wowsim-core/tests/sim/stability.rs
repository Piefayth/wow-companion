use super::*;
fn stability(test: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.lua(
            r#"
            C_Minimap.GetViewRadius=function() return 140 end
            local instant=C_Item.GetItemInfoInstant
            function C_Item.GetItemInfoInstant(id)
                if id==17020 then return id,"Reagent","Reagent","",134400,5,0 end
                if id==117 then return id,"Consumable","Food & Drink","",134400,0,5 end
                return instant(id)
            end
        "#,
        );
        s.do_op(json!({"op":"boot"}));
        s.sim.tree_mut().world.position = (1451, 0.518, 0.391);
        s.sim
            .exec_host("TICK=debug.getregistry().dispatch.tick", "@tick")
            .unwrap();
        s.sim.exec_named(include_str!("stability.lua"), "@stability").unwrap();
        test(s);
        s.audit_client();
        s.lua("assert(#draws==0,draws[1])");
    });
}
#[test]
fn tool_tabs() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.sim
            .exec_host("TICK=debug.getregistry().dispatch.tick", "@tick")
            .unwrap();
        s.lua(include_str!("tool_tabs.lua"));
        s.audit_client();
    })
}
#[test]
fn settings_descriptions() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.lua(include_str!("settings.lua"));
        s.clean();
    })
}
#[test]
fn nearest_refresh() {
    stability(|s| {
        s.lua(include_str!("nearest.lua"));
    })
}
#[test]
fn compendium() {
    stability(|s| {
        s.lua(include_str!("layers.lua"));
        s.lua(include_str!("guard.lua"));
        s.lua(include_str!("compendium.lua"));
    })
}
#[test]
fn navigation_and_live_panel() {
    stability(|s| {
        s.lua(include_str!("navigation.lua"));
        s.sim.tree_mut().world.position = (1454, 0.518, 0.391);
        s.lua(include_str!("pins.lua"));
    })
}

#[test]
fn forced_yields() {
    let temp = Temp::new("forced");
    let guards: &[(&str, &[&str])] = &[
        (
            "Harvest_Checklist/BookStore.lua",
            &[
                "spent() then coroutine.yield()",
                "debugprofilestop() >= stop then coroutine.yield()",
                "Store.sliceEnd < math.huge then coroutine.yield",
            ],
        ),
        (
            "Harvest_Checklist/Checklist.lua",
            &[
                "spent() then coroutine.yield()",
                "left() <= 0 then resumeNextFrame()",
                "debugprofilestop() >= stop then stop = coroutine.yield(false)",
            ],
        ),
        (
            "WowCompanion_Travel/Walk.lua",
            &["not task.more()", "not running.more() then coroutine.yield()"],
        ),
        ("WowCompanion_Nav/Arrow.lua", &["not more()"]),
        ("WowCompanion_Errands/Route.lua", &["not more()"]),
        (
            "WowCompanion_Counter/AuctionBuying.lua",
            &["debugprofilestop() > deadline then"],
        ),
        (
            "WowCompanion_Market/Market.lua",
            &["debugprofilestop() >= stop then stop = coroutine.yield()"],
        ),
        ("WowCompanion/MapView.lua", &["debugprofilestop() >= mv.layStop"]),
    ];
    let mut sites = BTreeMap::new();
    for &(file, predicates) in guards {
        let folder = Path::new(file).parent().unwrap();
        let target = temp.0.join(folder);
        if !wowsim_core::record::exists(&target) {
            mirror(&root().join(folder), &target, |a, b| {
                fs::write(b, wowsim_core::record::read(a).unwrap()).unwrap();
            });
        }
        let path = temp.0.join(file);
        let mut source = wowsim_core::record::read_to_string(&path).unwrap();
        for &guard in predicates {
            assert!(source.contains(guard), "{file}: {guard}");
            let predicate = guard.split(" then").next().unwrap();
            source = source
                .split_inclusive('\n')
                .enumerate()
                .map(|(i, line)| {
                    if !line.contains(guard) {
                        return line.to_owned();
                    }
                    sites.insert(format!("{file}:{}", i + 1), true);
                    line.replacen(predicate, "expire()", 1)
                })
                .collect();
        }
        fs::write(path, source).unwrap();
    }
    let extra: Vec<_> = wowsim_core::record::read_dir(root())
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| {
            !wowsim_core::record::exists(temp.0.join(p.file_name().unwrap()))
                && wowsim_core::record::is_file(p.join(p.file_name().unwrap()).with_extension("toc"))
        })
        .collect();
    session(&temp.0, &extra, |s| {
        s.sim.exec_host("TICK=debug.getregistry().dispatch.tick function clean() local d=Diagnostics() assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1]) end","@tick").unwrap();
        s.sim.exec_host(include_str!("detector.lua"), "@detector").unwrap();
        s.sim.exec("Harvest={}").unwrap();
        s.sim.exec_file(&root().join("Harvest/Model.lua")).unwrap();
        s.lua(include_str!("journal.lua"));
        s.lua("Harvest=nil");
        s.do_op(json!({"op":"boot"}));
        s.clean();
        let snap = s.sim.snapshot();
        s.lua(include_str!("traps.lua"));
        s.sim.restore(&snap);
        s.lua(include_str!("guard.lua"));
        s.lua(include_str!("jobs.lua"));
        s.sim.tree_mut().world.position = (1451, 0.518, 0.391);
        s.lua("FIRE('ZONE_CHANGED_NEW_AREA')");
        s.lua(include_str!("models.lua"));
        assert_eq!(s.lua("return hits"), json!(sites));
        s.lua("assert(#violations==0,violations[1])");
        s.clean();
        s.lua(include_str!("failure.lua"));
    });
}
