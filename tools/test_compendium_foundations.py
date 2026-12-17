"""Cold direct reads, invalidated work, reward applicability and interaction-qualified maps."""
from wowsim.compendium import setup


def main():
    lua, _ = setup(17, plant=True, claims=True, closed=50)
    lua.execute("""
        local c = HarvestChecklist
        local ui, store = WowCompanionCompendium.BookUI, c.BookStore
        -- Hold only the bulk pass. The quest reads its own claims by ID.
        local claimWork = store.claimWork
        store.claimWork = function() return false end
        WC.SLICE = 0.3
        BOOKPAGE:Show()
        ui.push(c.BookPlaces.thing("quest:777"))
        local function reward()
            for _, row in ipairs(ui.model.items) do
                if row.key == "reward:item:2589" then return row.right end
            end
        end
        local shown = assert(reward())
        assert(not c.Ready() and store.catalogue.npcs[901] and not store.book.npcs[901])
        for i=1,10000 do
            TICK(.05,true)
            assert(reward() == shown, "quest reward changed during journal replay")
            if not ui.waiting then break end
        end
        assert(not ui.waiting and c.Ready() and not store.claimsReady() and reward() == shown,
            ("waiting=%s ready=%s bulk=%s reason=%s error=%s"):format(tostring(ui.waiting), tostring(c.Ready()),
                tostring(store.claimsReady()), tostring(WowCompanionCompendium.BookReader().state()), tostring(c.LoadLog.jobError)))
        store.claimWork = claimWork
        for i=1,10000 do
            TICK(.05,true)
            assert(not ui.waiting and reward() == shown, "bulk claims disturbed the settled quest")
            if store.claimsReady() and not ui.listDirty then break end
        end
        assert(store.claimsReady() and not ui.listDirty and not store.book.npcs[901])
    """)
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute("""
        local C = HarvestChecklist
        local S, FX, R, Z = C.BookStore, C.BookIndex, C.Game, C.BookZoneModel
        assert(not C.Ready())
        local external = assert(S.entryOf("npc:901"))
        assert(external.unseen and external.claims and not S.book.npcs[901])
        assert(not S.claimsReady() and not C.Ready())
        S.sliceEnd = math.huge
        S.placeOf(external, MAP)
        S.solve()
        assert(S.placeOf(external, MAP) and not C.Ready())
        local published, owner = 1, {}
        local token = owner
        S.want("case","case",0,function()
            coroutine.yield()
            return function() published = 2 end
        end, token, nil, function() return token == owner end)
        S.heatWork("case")
        owner = {}
        S.heatWork("case")
        assert(published == 1 and not S.pending("case"))

        local level, off = 42, false
        R.PlayerLevel = function() return level end
        R.PlayerXPDisabled = function() return off end
        C.Claims.TurnIn = function()
            return {obs={
                {level=42,xp=735,money=250,xpDisabled=false,rep={}},
                {level=42,xp=1,money=999,legacy=true,rep={}},
                {level=60,xp=0,money=9900,maxLevel=true,rep={}}
            }, rewards={{faction=1,amount=125}}}
        end
        local function rewards()
            local rows = {}
            for _, section in ipairs(Z.questSections(777)) do
                assert(section.label ~= "Turn-in payouts")
                for _, row in ipairs(section.rows) do rows[row.key] = row.right end
            end
            assert(rows["reward:item:2589"] and rows["reward:rep:1:1"])
            return rows["reward:xp"], rows["reward:coin"]
        end
        local xp, money = rewards()
        assert(xp == "735 XP" and money)
        off = true
        assert(not rewards())
        level, off = 60, false
        local capped, coin = rewards()
        assert(not capped and coin == money, "level cap changed listed coin")

        local fight, asks, was = true, 0, WC.InCombat
        WC.InCombat = function() return fight end
        C_QuestLog.RequestLoadQuestByID = function() asks = asks + 1 end
        R.LoadQuest(999001)
        assert(asks == 0)
        fight = false
        R.Resume()
        R.LoadQuest(999001)
        assert(asks == 1)
        R.Arrived("quest",999001,false)
        R.LoadQuest(999001)
        assert(asks == 2)
        WC.InCombat = was

        BOOKPAGE:Show()
        for i=1,10000 do
            TICK(.05,true)
            if C.LoadLog.read.ended and FX.built then break end
        end
        assert(C.LoadLog.read.ended and FX.built)
        local inst = assert(R.MapOrigin(MAP))
        HARVEST_ON({kind="session",time=NOW,start="chunk",schema=30,character="c1",install="A"})
        HARVEST_ON({kind="interaction",src="npc",id=8,what="merchant",repair=true,
            map=MAP,art=2169,x=300,y=600,inst=inst,north=60,west=30,z=17,ze=0.1})
        HARVEST_ON({kind="interaction",src="npc",id=8,what="merchant",repair=false,
            map=MAP,art=2169,x=780,y=200,inst=inst,north=20,west=78,z=51,ze=0.1})
        local e = S.entry("npc",8)
        local surfaces = assert(S.surfaces(e,MAP,"repair"))
        assert(#surfaces==1 and surfaces[1].z==17 and surfaces[1].ze>0.1)
        assert(not S.surfaces(e,MAP,"bank") and not S.surfaces(e,MAP+1))
        local pin, arrived
        WC.Aim.Set = function(_,_,pins) pin=pins[1] end
        WC.Aim.Arrived = function() return arrived end
        for i=1,100 do
            local p, pending, stale = S.placeOf(e,MAP)
            if p and not (pending or stale) then break end
            TICK(.05,true)
        end
        local sub = {e=e,name="Vendor",map=MAP,service="repair",placed=assert(S.placeOf(e,MAP))}
        local repair=S.anchors(sub.placed,MAP,e,"repair")
        assert(#sub.placed.spots>=2 and #repair==1 and repair[1].surfaces[1].z==17)
        local merchant=S.anchors(sub.placed,MAP,e,"vendor")
        assert(#merchant==2 and merchant[1].surfaces[1].z~=merchant[2].surfaces[1].z)
        WowCompanionCompendium.BookGuide.start(sub)
        assert(pin and pin.npc==8 and pin.surfaces[1].z==17 and math.abs(pin.x-30)<1e-5)
        arrived=true
        WowCompanionCompendium.BookGuide.step()
        assert(not WowCompanionCompendium.BookGuide.cur)
        local map = WowCompanionCompendium.BookMap
        map.drawMap(sub)
        local camera, marks, rev = map.E.cur, map.E.marks, map.E.pinRevision
        assert(camera and #marks>0)
        for i=1,5 do map.drawMap(sub) end
        assert(camera==map.E.cur and marks==map.E.marks and rev==map.E.pinRevision)
        assert(not C.LoadLog.jobError)
    """)
    print("Cold catalogue, stale work, Forever rewards, retry, interaction surfaces and redraws passed.")


if __name__ == "__main__":
    main()
