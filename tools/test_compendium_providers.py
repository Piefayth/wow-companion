"""Exercise the agent capabilities against the shipped records and a simulated character."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup


def main():
    lua, _ = setup(17, plant=True, packs=True)
    lua.execute("""
        local c, id = HarvestChecklist, 12336
        local original = C_Item.GetItemIconByID
        C_Item.GetItemIconByID = function() end
        assert(c.BookFormat.itemName(id))
        assert(c.BookPlaces.itemRow(id).icon == c.BookFormat.NO_ICON)
        assert(c.BookFormat.askedItems[id], "the icon alone must subscribe the row to item arrival")
        C_Item.GetItemIconByID = original
        c.BookStore.dirty("item", id)
        assert(not c.BookFormat.askedItems[id])
        assert(c.BookPlaces.itemRow(id).icon == original(id))
    """)
    lua.execute("""
        local claims = HarvestChecklist.Claims
        local group = claims.Loot("npc:9033|group")
        local drops
        for _, item in ipairs(group.items) do
            if item.item == 11816 then drops = item.drops end
        end
        assert(drops and drops > 0 and group.windows >= drops)
        local npc = PROVIDED.compendium.thing("npc", 9033)
        local same
        for _, r in ipairs(npc.drops) do
            if r.item == 11816 and r.group then same = r.drops == drops and r.of == group.windows end
        end
        assert(same, "General Angerforge's NPC summary lost his grouped sample")
        assert(npc.atlas == "vignettekill" and npc.claimed and npc.claimed.kills == 4 and npc.claimed.windows == group.windows and npc.claimed.place == "Blackrock Depths",
            "General Angerforge summary must expose real claimed kills, loot windows and instance place")
        local emp = PROVIDED.compendium.thing("npc", 9019)
        assert(emp and emp.claimed and emp.claimed.kills == 2 and emp.claimed.windows == claims.Loot("npc:9019|group").windows and emp.claimed.place == "Blackrock Depths",
            "Emperor Dagran Thaurissan summary must expose real claimed kills, loot windows and instance place")
        local raw = claims.Encounter(236)
        local enc = PROVIDED.compendium.thing("encounter", 236)
        assert(enc and enc.name == "General Angerforge" and enc.kills == raw.kills and enc.kills > 0 and enc.place == "Blackrock Depths")
        -- the encounter's pull spots (EG Link's positions), placed as a creature's spots are, with no yards
        assert(#enc.spots == #raw.positions and #enc.spots > 0, "encounter summary must carry each pull position as a spot")
        for _, sp in ipairs(enc.spots) do
            assert(sp.pulled and sp.instance == 230 and sp.zone == "Blackrock Depths" and sp.yards == nil)
        end
        -- a boss's claimed places are its encounters' pull spots, beside Harvest's own (none here)
        assert(#npc.spots == 0 and npc.claimed.spots and npc.claimed.spots[1].pulled and npc.claimed.spots[1].zone == "Blackrock Depths",
            "a boss summary must carry its encounters' pull spots as claimed spots")
        -- one source of a thing's place words: the summary, the encounter page's row and a boss's row say it alike
        local words = HarvestChecklist.BookFormat.placeWords(enc.spots)
        assert(words and words:match(" in Blackrock Depths$") and enc.where == words and npc.where == words,
            "the encounter's and its boss's place words must be one: " .. tostring(enc.where) .. " / " .. tostring(npc.where))
        local e = HarvestChecklist.BookStore.entry("npc", 9033)
        if e then
            local _, seen = HarvestChecklist.BookFormat.lastSeen(e)
            assert(seen == words, "a boss's row says where its pulls put it, got " .. tostring(seen))
        end
        local inst = PROVIDED.compendium.thing("instance", 230)
        assert(inst and inst.name == "Blackrock Depths")
        local sources = PROVIDED.itemSource.sources(11816)
        for _, r in ipairs(sources or {}) do
            if r.npc == 9033 and r.group and r.source.name == "Efficient Games" then
                assert(r.drops == drops and r.of == group.windows and r.denominator == "windows" and r.source.build)
                return
            end
        end
        error("Missing General Angerforge's grouped Hand of Justice windows")
    """)
    lua.execute("""
        local c = HarvestChecklist
        local rewards = c.Claims.Item(271994).rewards
        assert(#rewards == 4)
        for _, r in ipairs(PROVIDED.itemSource.sources(271994) or {}) do
            assert(r.type ~= "reward", "a cached definition was presented as an observed reward")
        end
        c.BookStore.onRecord({kind="handin",src="npc",id=900,quest=96075,rewards={[271994]=1}},1,"c1")
        local observed = assert(PROVIDED.itemSource.sources(271994))
        assert(observed[1].quest == 96075 and observed[1].quantity == 1 and observed[1].character=="c1")
    """)
    lua.execute("""
        local q = PROVIDED.compendium.thing("quest", 4941)
        assert(q.prev[1] == 4903 and q.next == 4974 and q.source.build)
        local a = PROVIDED.compendium.thing("quest", 376).alsoDone
        assert(a.members >= 2 and a.characters >= a.members and a.before[1] == 363)
        -- a quest's title while the game has sent none: the one other players' games were sent, the
        -- game asked for its own (R16 brd-3: the panel's "Quest 3981" while the Compendium named it)
        local asks = QUEST_ASKS or 0
        assert(PROVIDED.compendium.questName(4061) == HarvestChecklist.Claims.Quest(4061).title and (QUEST_ASKS or 0) > asks,
            "a quest's name from other players' records, the game asked for its own: " .. tostring(PROVIDED.compendium.questName(4061)))
        assert(PROVIDED.compendium.questName(999999) == nil, "a quest nobody names has no name")
    """)
    lua.execute("""
        local c = HarvestChecklist
        local function npc(id)
            return PROVIDED.compendium.thing("npc", id)
        end
        local pix = npc(227853)
        assert(#pix.wares > 0 and #pix.wares == #c.Claims.Vendor(227853).rows)
        for _, w in ipairs(pix.wares) do assert(w.key and w.costs[1].currency == 3469 and w.source.build) end
        local sellers = c.Claims.Item(252850).vendors
        assert(#sellers == 2)
        for _, id in ipairs(sellers) do
            local found
            for _, w in ipairs(npc(id).wares) do
                if w.item == 252850 then found = w.costs[1].currency == 3402 and w.costs[1].n == 60 end
            end
            assert(found)
        end
        assert(#npc(11098).lessons > 0)
    """)
    lua.execute("""
        local c, b = HarvestChecklist, HarvestChecklist.BookStore.book
        local function add(r, t, who) c.Book.Add(b, r, t, who or "c1") end
        add({kind="taxi", map=MAP, rows={{node=5,x=350,y=450,known=true},{node=6,x=410,y=480,known=false}}}, 50)
        add({kind="taxi", map=MAP, rows={{node=6,x=410,y=480,known=true}}}, 60, "alt")
        add({kind="flight",src="npc",id=900,node=5,rows={{node=6,reach=c.Game.FlightState("Unreachable")}}}, 55)
        add({kind="flew",node=5,seconds=74,map=MAP,x=640,y=700}, 100)
        add({kind="jump",from=MAP,fx=100,fy=200,map=MAP,x=300,y=400,spell=8690,ago=1,load=2}, 103)
        add({kind="bound",map=MAP,x=310,y=410,src="npc",id=9}, 104)
        add({kind="ride",inst=1,rows={{t=11,x=5,y=7},{t=2,x=10,y=12}}}, 105)
        assert(b.travel.c1[#b.travel.c1].seconds == 9)
        WC.Travel = { Data = { transports = { [293] = { stops = {
            {c=0,x=-20,y=-30,wait=60}, {c=0,x=-120,y=-180,wait=45}
        } } } } }
        local facts = PROVIDED.compendium.travel(MAP)
        assert(facts.bound.id == 9)
        local found = {}
        for _, r in ipairs(facts.legs) do
            if r.kind == "flight" and r.from.node == 5 and r.to.node == 6 then
                assert(r.usable == false and r.to.known == false and r.chartAt == 55)
                found.flight = true
            elseif r.kind == "flew" then found.flew = r.evidence.seconds == 74 and not r.to.node
            elseif r.kind == "jump" then found.jump = r.evidence.spell == 8690 and r.from.x == 100
            elseif r.transport == 293 and r.from.wait == 60 then
                found.stops = r.shore == false and r.sideAllows == nil and r.finish and r.to.wait == 45
            end
        end
        assert(found.flight and found.flew and found.jump and found.stops)
        for _, section in ipairs(c.BookZoneModel.mapSections(MAP)) do
            for _, row in ipairs(section.rows) do
                if row.name == "transport 293" then
                    assert(#row.points == 2 and row.points[1].x ~= row.points[2].x)
                    return
                end
            end
        end
        error("missing transport stops on the zone map")
    """)
    # Run the MCP helper against the provider's actual candidates, retaining the chosen floor.
    helper = Path(__file__).resolve().parents[1] / "src/mcp/live/place.lua"
    lua.execute("local a = {}\n" + helper.read_text(encoding="utf-8") + """
        local c=HarvestChecklist
        local fx,s=c.BookIndex,c.BookStore
        local giver,taker=c.Book.blank(99001),c.Book.blank(99002)
        giver.maps[MAP],taker.maps[MAP]=1,1
        giver.offers[99003]={other="offer"}
        taker.offers[99003]={other="ready"}
        s.book.npcs[99001],s.book.npcs[99002]=giver,taker
        fx.byQuest[99003]={s.entry("npc",99002),s.entry("npc",99001)}
        local f=c.Facts()
        for _,id in ipairs({99001,99002}) do
            c.Places.Add(f,{kind="vendor",npc=id,map=MAP,x=id-98900,y=250},50,1)
            s.placeOf(s.catalogue.npcs[id],MAP)
        end
        s.sliceEnd=math.huge
        s.solve()
        local q=PROVIDED.compendium.thing("quest",99003)
        assert(#q.givers==1 and q.givers[1].id==99001)
        assert(#q.turnins==1 and q.turnins[1].id==99002)
        local api=PROVIDED.compendium
        local use=WC.Use
        WC.Use=function(k) if k=="compendium" then return api end return use(k) end
        local thing=api.thing
        api.thing=function() return q end
        q.starts.spots[1].surfaces={{z=17}}
        for _,role in ipairs({"starts","ends"}) do
            a.role=role
            local p,v=resolve("quest:99003")
            assert(p==q[role].spots[1] and v.role==role and v.locationKind=="spot",role)
            if role=="starts" then assert(p.surfaces[1].z==17) end
        end
        q.inLog=true
        a.role=nil
        assert(resolve("quest:99003")==q.ends.spots[1])
        api.thing,WC.Use=thing,use
    """)
    import contextlib
    import io
    import harvest
    result = io.StringIO()
    with contextlib.redirect_stdout(result):
        harvest.quest_lookup(["Eitrigg's", "Wisdom"], [
            {"kind": "session", "character": "fixture"},
            {"kind": "done", "base": True, "add": [4903], "drop": [], "at": 100},
            {"kind": "offer", "window": "detail", "src": "npc", "id": 9077, "at": 110,
             "rows": [{"quest": 4941, "state": "offer"}]},
            {"kind": "log", "at": 120, "rows": [{"quest": 4941, "state": "held"}]},
        ])
    evidence = result.getvalue()
    assert all(s in evidence for s in ("[4903]", "successor 4974", "fixture log", "held", "detail npc 9077 offer"))
    import recipes
    assert len(list(recipes.seller_terms(252850))) == 2
    print("Compendium provider evidence passed")


if __name__ == "__main__":
    main()
