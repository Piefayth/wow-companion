use super::*;
fn book(cases: &[&str]) {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot"}));
        s.sim.tree_mut().world.position = (1451, 0.518, 0.391);
        s.sim
            .exec_host(
                r#"
            local d=debug.getregistry().dispatch
            function frame() d.tick(.05) end
            function tap(k) coroutine.yield(k) end
            function GetSubZoneText() return "Cenarion Hold" end
            FIRE("ZONE_CHANGED_NEW_AREA")
            Resize("medium") ShowUIPanel(WC.Window.Get()) WC.Pages.ShowTab("Compendium")
            Mode(false)
        "#,
                "@book_setup.lua",
            )
            .unwrap();
        s.clean();
        s.lua(include_str!("../client/controls.lua"));
        s.lua(include_str!("book.lua"));
        s.page_ready();
        let snap = s.sim.snapshot();
        for (i, case) in cases.iter().enumerate() {
            s.sim.restore(&snap);
            s.sim
                .exec_named(
                    &format!("stepCase=coroutine.wrap(function()\n{case}\nend)"),
                    &format!("@book_case_{i}.lua"),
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
        expectGuide(key:match("^(.*):"));guide();settled();assert(R.selectedItem().key==key, key.." became "..R.selectedItem().key)"#,
        r#"open(P.home());settled()
        for i=1,3 do
            local p
            if i==1 then p=P.list("nearby",nil,"Nearby") elseif i==2 then p=P.list("zone",1451,"Silithus") else p=P.map(W.BookNav:Top());p.map=1451 end
            open(p);assert(loading());guide()
        end"#,
        r#"open(P.home());settled();Mode(true)
        open(P.list("zone",1451,"Silithus"));choose("npc:15176");assert(loading());guide(true);settled()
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
        waitFor(function() return pad().circle and not WC.Mouse() end)
        assert(W.BookNav:Depth()==2 and pad().circle~=nil and WC.Mouse()==false)
        guide()
        step("Down","ref:Starts:quest:8307")
        step("Up","zone:1451")
        for i=1,2 do
            tap("Back");assert(WC.WindowStore.Built():IsShown() and W.BookNav:Top().place.id=="home")
        end"#])
}
#[test]
fn cold_home() {
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"probe","per_ms":latency::PER_MS}));
        s.do_op(json!({"op":"boot"}));
        s.sim.tree_mut().world.position = (1451, 0.518, 0.391);
        s.lua(
            r#"
            FIRE("ZONE_CHANGED_NEW_AREA")
            Resize("medium") Mode(false) WC.Pages.ShowTab("Chat")
            local c = HarvestChecklist
            c.Read()
            WaitForScreen(function() return not c.BookStore.zoneWarmed() end, 1/60, 600)
            local w = WowCompanionCompendium
            local u, rows = w.BookUI, w.BookList
            local function waiting() return u.waiting or u.model.waiting or c.BookStore.pending("Compendium paint") end
            WC.Pages.ShowTab("Compendium")
            assert(rows.paintedSelected().entry.key == "home:find")
            assert(#rows.pool() == 1 and #rows.stops() > 1, "Home built its row pool on the press")
            assert(c.BookStore.pending(u.reader.model) and not u.model.services, "inline service scan")
            u.move(0, 1)
            assert(rows.paintedSelected().entry.key == "home:here" and rows.paintedSelected().isLit)
            WC.Pages.ShowTab("Chat")
            local count = #rows.pool()
            debug.getregistry().dispatch.tick(1/60)
            assert(#rows.pool() == count, "hidden Home kept building rows")
            WC.Pages.ShowTab("Compendium")
            for _ = 1, 120 do
                debug.getregistry().dispatch.tick(1/60)
                assert(#rows.pool() <= count + 1, "Home grew by more than one button in a frame")
                count = #rows.pool()
                if not waiting() then break end
            end
            assert(not u.waiting and not u.model.waiting and u.model.services and u.model.map == 1451)
            assert(rows.paintedSelected().entry.key == "home:here")
            local selected = rows.paintedSelected()
            WC.Pages.ShowTab("Chat")
            WC.Pages.ShowTab("Compendium")
            assert(not u.waiting and rows.paintedSelected() == selected, "warm return relaid Home")
            for stop, slot in ipairs(rows.slotOf()) do
                if slot.top < rows.viewH() then assert(rows.painted()[stop]:IsVisible()) end
            end
            local prior = u.model
            WC.Pages.ShowTab("Chat")
            FIRE("QUEST_LOG_UPDATE")
            WC.Pages.ShowTab("Compendium")
            assert(c.BookStore.pending(u.reader.model) and rows.paintedSelected() == selected)
            WaitForScreen(waiting, 1/60, 120)
            assert(u.model.quests ~= prior.quests and u.model.services == prior.services)

            WC.Pages.ShowTab("Chat")
            c.BookStore.onRecord({kind="vendor", npc=15174, map=1451, x=518, y=391, rows={}}, 1, "test")
            WC.Pages.ShowTab("Compendium")
            assert(c.BookStore.pending(u.reader.model))
            WaitForScreen(waiting, 1/60, 120)
            assert(u.model.services and u.model.services ~= prior.services, "stale service candidates")

            WC.Pages.ShowTab("Chat")
            c.BookIndex.SetHomePick(1, "pet")
            WC.Pages.ShowTab("Compendium")
            assert(c.BookStore.pending(u.reader.model) and u.model.picks[1].key == "pet")
            c.BookIndex.SetHomePick(1, "riding")
            w.BookRedraw()
            assert(u.model.picks[1].key == "riding", "stale service tile during refresh")
            WaitForScreen(waiting, 1/60, 120)
            assert(u.model.services and u.model.picks[1].key == "riding")

            Resize("530x254")
            w.BookRedraw()
            rows.layAll()
            local last = #rows.stops()
            rows.choose(last - 1)
            assert(rows.scroll() > 0 and #rows.pool() < last)
            Resize("large")
            w.BookRedraw()
            assert(rows.selected() == last - 1 and rows.slotOf()[last].top < rows.viewH())
            assert(rows.painted()[last] and rows.painted()[last]:IsVisible(), "resize left the last tile unpainted")
            "#,
        );
        s.clean();
    });
}
#[test]
fn first_frame_tabs() {
    book(&[r#"
        warm()
        Mode(true); WaitSettled(0.05)
        WC.Pages.ShowTab("Chat"); WaitSettled(0.05)
        local d0 = U.draws
        WC.Pages.ShowTab("Compendium")
        local fp0 = ScreenFingerprint()
        assert(U.page:IsVisible() and not loading(), "mouse Chat -> Compendium should settle on press")
        assert(U.laidW == U.body:GetWidth() and U.laidH == U.body:GetHeight(), "body layout stale on press")
        WaitSettled(0.05)
        assert(U.draws == d0 + 1, "unexpected post-press redraw after Chat -> Compendium: " .. (U.draws - d0))
        assert(ScreenFingerprint() == fp0, "screen changed after Chat -> Compendium press")

        local tx = HarvestChecklist.JournalTx()
        local wasRestored = tx and tx.restored
        if tx then tx.restored = true end
        WC.Pages.ShowTab("Counter"); WaitSettled(0.05)
        d0 = U.draws
        WC.Pages.ShowTab("Compendium")
        fp0 = ScreenFingerprint()
        assert(not loading() and not HarvestChecklist.BookStore.pending("model:" .. tostring(U.reader)),
            "restored Counter -> Compendium(home) should settle on press")
        WaitSettled(0.05)
        assert(U.draws == d0 + 1 and ScreenFingerprint() == fp0, "restored Home changed after press")

        open(P.list("zone", 1451, "Silithus")); settled()
        d0 = U.draws
        U.setFilter("vendor")
        assert(U.model.chip == "vendor" and not loading(), "zone chip all -> vendor should settle on press")
        frame()
        local fp1 = ScreenFingerprint()
        WaitSettled(0.05)
        assert(U.draws == d0 + 1 and ScreenFingerprint() == fp1, "zone chip changed after first frame")

        Mode(false); WaitSettled(0.05)
        WC.Pages.ShowTab("Chat"); WaitSettled(0.05)
        d0 = U.draws
        WC.Pages.ShowTab("Compendium")
        fp0 = ScreenFingerprint()
        assert(not loading(), "controller Chat -> Compendium(zone) should settle on press")
        WaitSettled(0.05)
        assert(U.draws == d0 + 1 and ScreenFingerprint() == fp0, "controller Chat -> Compendium changed after press")
        if tx then tx.restored = wasRestored end
    "#])
}
