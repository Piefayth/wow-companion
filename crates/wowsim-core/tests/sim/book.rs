use super::*;
fn book(cases: &[&str]) {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.sim.tree_mut().world.position = (1451, 0.518, 0.391);
        s.sim
            .exec_host(
                r#"
            local d=debug.getregistry().dispatch
            function frames(n) for i=1,n do d.tick(.05) end end
            function tap(k) coroutine.yield(k) end
            function GetSubZoneText() return "Cenarion Hold" end
            FIRE("ZONE_CHANGED_NEW_AREA")
            Resize("medium") ShowUIPanel(WC.Window.Get()) WC.Pages.ShowTab("Compendium")
            for i=1,4 do d.tick(1/60) end
            Mode(false);frames(6)
        "#,
                "@book_setup.lua",
            )
            .unwrap();
        s.clean();
        s.lua(include_str!("../client/controls.lua"));
        s.lua(include_str!("book.lua"));
        let snap = s.sim.snapshot();
        for case in cases {
            s.sim.restore(&snap);
            s.sim
                .exec_named(
                    &format!("stepCase=coroutine.wrap(function()\n{case}\nend)"),
                    "@book_case.lua",
                )
                .unwrap();
            loop {
                let k = s.lua("return stepCase()");
                if k.is_null() {
                    break;
                }
                if k == "combat" {
                    s.sim.combat(true).unwrap();
                    continue;
                }
                let key = format!("WCWin{}", k.as_str().unwrap());
                s.sim.pad(&key, true).unwrap();
                s.sim.pad(&key, false).unwrap();
            }
            s.clean();
        }
    });
}
#[test]
fn browse() {
    book(&[include_str!("browse.lua")])
}
#[test]
fn mouse() {
    book(&[include_str!("browse_mouse.lua")])
}
#[test]
fn guides() {
    book(&[include_str!("guide.lua")])
}
#[test]
fn positions() {
    book(&[
        r#"open(P.home());settled()
        unchanged(filter(P.list("zone",1451,"Silithus"),"vendor"))"#,
        r#"open(P.home());settled();open(P.list("nearby",nil,"Nearby"));tap("Down");
        assert(loading())
        local before={selection()}
        assert(before[2]=="object:180451",before[2])
        settled();unchanged(before)"#,
        r#"open(P.home());settled();open(P.list("zone",1451,"Silithus"));tap("Down");tap("Down");
        assert(loading())
        local before={selection()}
        assert(before[2]=="npc:15178",before[2])
        settled();unchanged(before)"#,
        r#"open(P.home());settled();open(P.list("recording",nil,"Recording"));tap("Down");tap("Down");
        assert(loading())
        local before={selection()}
        assert(before[2]=="npc:15178:visit",before[2])
        settled();unchanged(before)"#,
    ])
}
#[test]
fn cold_guide() {
    book(&[
        r#"open(P.thing("npc:11737"))
        for _,mouse in ipairs({true,false}) do
            Mode(mouse)
            waitFor(function() if mouse then return verb("Guide me") end return pad().squareLabel()=="Guide me" end)
            assert(loading(),tostring(mouse));expectGuide("npc:11737");guide(mouse)
        end"#,
        r#"open(P.spell(2329));tap("Down");tap("Down")
        assert(loading());expectGuide("npc:3184");guide();settled()
        assert(R.selectedItem().key=="learn:npc:3184")"#,
        r#"open(P.list("pick","inn","Innkeeper"));assert(R.selectedItem().key=="npc:15174");guide()
        open(P.list("recording",nil,"Recording"));assert(loading())
        local key=R.selectedItem().key
        expectGuide(key:match("^(.*):"));guide();settled();assert(R.selectedItem().key==key)"#,
        r#"open(P.home());settled()
        for i=1,3 do
            local p
            if i==1 then p=P.list("nearby",nil,"Nearby") elseif i==2 then p=P.list("zone",1451,"Silithus") else p=P.map(W.BookNav:Top());p.map=1451 end
            open(p);assert(loading());guide()
        end"#,
        r#"open(P.home());settled();Mode(true)
        open(P.list("zone",1451,"Silithus"));choose("npc:15176");assert(loading());guide(true)
        open(P.thing("object:180448"));waitFor(function() return verb("Guide me") end)
        assert(loading());expectGuide("object:180448");guide(true)
        settled();guide(true);Mode(false);guide()"#,
    ])
}
#[test]
fn back_in_combat() {
    book(&[r#"open(P.home());settled()
        U.push(P.thing("npc:15174"));settled()
        coroutine.yield("combat")
        assert(W.BookNav:Top().place.id=="thing:npc:15174")
        WaitSettled(0.05, 120)
        assert(W.BookNav:Depth()==2 and pad().circle~=nil and WC.Mouse()==false)
        guide()
        step("Down","ref:Starts:quest:8307")
        step("Up","zone:1451")
        for i=1,2 do
            tap("Back");assert(WC.WindowStore.Built():IsShown() and W.BookNav:Top().place.id=="home")
        end"#])
}
