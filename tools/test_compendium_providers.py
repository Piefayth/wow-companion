"""Exercise the agent capabilities against the shipped records and a simulated character."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.compendium import setup


def quest_evidence():
    lua, _ = setup(17, plant=True, packs=True)
    baseline = Path(__file__).resolve().parents[1] / "addon/Compendium_Baseline"
    for file in ("Data_Init.lua", "Data_quest.lua", "Data_npc.lua"):
        lua.execute((baseline / file).read_bytes())
    lua.execute("""
        local C,api,nav=HarvestChecklist,PROVIDED.compendium,PROVIDED.nav
        local S,B=C.BookStore,C.Book
        local cold=api.zone(1429)
        assert(cold.pending and not cold.known and not cold.seen)
        C.Game.MapInfo=function(m) return {mapID=m,mapType=3,name="Zone "..m} end
        C.Map=function() return {w=1000,h=1000,cols=250,rows=250} end
        C.Game.PlayerFaction=function() return "Alliance" end
        C.Game.OnQuest=function() return false end
        local function quest(id) return api.thing("quest",id) end
        local q=quest(16)
        assert(q.givers[1].id==255 and q.givers[1].reference and not q.givers[1].spot)
        assert(q.givers[1].name:find(C.Claims.REFERENCE,1,true))
        assert(not q.starts.spots[1] and q.turnins[1].id==255 and q.turnins[1].claimed)
        assert(q.ends.pending)
        C.Read()
        for i=1,100 do TICK(.05,true); if C.Ready() then break end end
        S.sliceEnd=math.huge
        S.solve()
        q=quest(16)
        assert(q.ends.spots[1].locationKind=="spot" and q.ends.spots[1].role=="ends")
        assert(not WC.Pages.Resolve("quest:16").placeSpot)
        C.Game.OnQuest=function() end
        assert(not WC.Pages.Resolve("quest:16").placeSpot)
        C.Game.OnQuest=function() return true end
        assert(WC.Pages.Resolve("quest:16").placeSpot.role=="ends")
        local direct=api.thing("npc",255)
        assert(direct.spots[1].locationKind=="spot" and direct.spots[1].map==1429)
        assert(direct.quests[1].id==16 and direct.quests[1].role=="take")
        for _,role in ipairs({"starts","ends"}) do
            local found=nav.find({kind="quest",name="Give Gerard a Drink",role=role})
            if role=="starts" then assert(#found==0)
            else assert(found[1].id==255 and found[1].locationKind=="spot") end
        end
        for _,x in ipairs({100,104}) do
            B.Add(S.book,{kind="questmap",map=MAP,rows={{quest=99005,x=x,y=150,type=0}}},1,"c1")
            local page=WC.Pages.Resolve("quest:99005")
            local row
            for _,r in ipairs(page.items) do if r.key=="q:area:"..MAP then row=r end end
            assert(row and row.spot.locationKind=="area" and row.spot.source=="questmap")
            assert(not row.placed.spots[1] and not page.placeSpot)
            local layers={marks={}}
            C.BookLayers.placeLayers(row,layers)
            assert(not layers.marks[1] and layers.shapes[1].shape)
            local aim
            WC.Aim.Holds=function() return true end
            WC.Aim.Hold=function() end
            WC.Aim.Arrived=function() error("arrival for a hint") end
            WC.Aim.Set=function(_,_,points) aim=points[1] end
            WowCompanionCompendium.BookGuide.start(row)
            WowCompanionCompendium.BookGuide.step()
            assert(aim and aim.locationKind=="area" and not aim.radius)
        end
    """)


def postings():
    lua, _ = setup(17, chunks=[])
    baseline = Path(__file__).resolve().parents[1] / "addon/Compendium_Baseline"
    for file in ("Data_Init.lua", "Data_npc.lua"):
        lua.execute((baseline / file).read_bytes())
    lua.execute("""
        local C,api,nav=HarvestChecklist,PROVIDED.compendium,PROVIDED.nav
        local S,X=C.BookStore,C.BookIndex
        C.Game.MapInfo=function(m) return {mapID=m,mapType=3,name="Zone "..m} end
        C.Map=function() return {w=1000,h=1000,cols=250,rows=250} end
        C.Read()
        for i=1,100 do TICK(.05,true) if S.known() then break end end
        assert(S.known() and S.claimsPlaced())
        local function check(map,known,seen)
            local z=api.zone(map)
            assert(not z.pending and z.known==known and z.seen==seen,map)
        end
        local function sight(map)
            S.onRecord({kind="unit",npc=68,map=map,x=500,y=500,level=3},10,"c1")
        end
        sight(1453)
        local e=S.entry("npc",68)
        assert(C.Claims.BaselineNpc(68).points[1429] and not e.maps[1429])
        assert(S.locations(e,1429)[1].placed.reference)
        check(1453,1,1)
        check(1429,0,0)
        sight(1429)
        check(1429,1,1)
        local function replace(map)
            local pack={schema=4,step=4,maps={},entries={}}
            if map then
                pack.maps[map]={}
                pack.entries["99005:"..map]="1,1,1,spot,1,1\t100,200\t"
            end
            CompendiumPlaces={shipped=pack}
            assert(not S.known() and api.zone(7).pending)
            for i=1,100 do TICK(.05,true) if S.known() then break end end
            assert(S.known())
        end
        replace(7)
        check(7,1,0)
        replace(8)
        check(7,0,0)
        check(8,1,0)
        assert(not C.Fused.Lookup(99005,7) and C.Fused.Lookup(99005,8))
        assert(not S.catalogue.npcs[99005].maps[7] and not X.forMap(7))
        replace(nil)
        check(8,0,0)
        assert(not S.catalogue.npcs[99005] and not X.forMap(8))

        C.Game.PlayerMap=function() end
        local home=C.BookListModel.homeItems({})
        for _,row in ipairs(home.items) do
            if row.key=="home:here" then assert(row.right=="") end
            assert(row.right~="none on this map")
        end
        local function flight(who,node,t)
            S.onRecord({kind="flight",src="npc",id=900,node=node,rows={{node=5}}},t,who)
        end
        flight("c1",1,55)
        flight("alt",2,60)
        flight("c1",3,55)
        flight("c1",4,54)
        C.Checkpoint.Each=function() error("scanned a directory for flight charts") end
        assert(#nav.flightCharts()==1 and nav.flightCharts()[1].node==3)
        HarvestCharacterDB.id="alt"
        assert(nav.flightCharts()[1].node==2)
        HarvestCharacterDB.id="new"
        assert(#nav.flightCharts()==0)
    """)


def reference_answers():
    """A vendor with unknown repair stays unchecked in both the list and Home."""
    lua, _ = setup(17, chunks=[])
    baseline = Path(__file__).resolve().parents[1] / "addon/Compendium_Baseline"
    for file in ("Data_Init.lua", "Data_npc.lua"):
        lua.execute((baseline / file).read_bytes())
    lua.execute("""
        local C=HarvestChecklist
        local S,X=C.BookStore,C.BookIndex
        C.Game.MapInfo=function(m) return {mapID=m,mapType=3,name="Zone "..m} end
        C.Game.PlayerFaction=function() return "Alliance" end
        C.Read()
        for i=1,100 do TICK(.05,true) if S.known() then break end end
        local repair=X.pick("repair")
        local b=C.Claims.BaselineNpc(228)
        local seen=C.Book.blank(228)
        seen.windows.merchant=true
        seen.facts={}
        assert(X.answers(seen,repair)=="unchecked" and X.serviceHints(seen,b).repair)
        local row=C.BookListModel.pickRow(seen,repair)
        assert(row.unchecked and row.why=="? Open its shop" and not row.relation,
            "a seen vendor's unchecked repair must not become the pack's reference answer")
        local tally=C.BookListModel.nearestAll({seen}).repair
        assert(tally.unchecked==1 and tally.all==0)
        local unseen=C.Book.blank(228)
        assert(X.answers(unseen,repair)=="no")
        row=C.BookListModel.pickRow(unseen,repair)
        assert(row.relation=="baseline_unverified" and not row.unchecked)
    """)


def personal_evidence():
    import luagame
    lua = luagame.runtime()
    lua.execute("""
        EVENTS = {}
        WC = {
            Saved=function() end,
            Module=function() return {On=function(_,_,fn) SCAN=fn end,
                Event=function(_,event,fn) EVENTS[event]=fn end} end,
            Use=function() error("factual query requested a valuation") end
        }
        Harvest = { On=function() end, Model={KEEP=600} }
        function wipe(t) for k in pairs(t) do t[k]=nil end end
        WowCompanionLootDB={party={}}
    """)
    lua.execute((Path(__file__).resolve().parents[1] / "addon/WowCompanion_Loot/Loot.lua").read_bytes())
    lua.execute((Path(__file__).resolve().parents[1] / "addon/WowCompanion_Loot/LootData.lua").read_bytes())
    lua.execute("""
        local D=WC.LootData
        WowCompanionLootDB.party[4000]={n=3,e=1,i={[99]={n=2,q=5}}}
        local function window(item)
            local counts={[item]={n=1,q=2}}
            return {n=3,i=counts,r={[20]={n=2,i=counts}}}
        end
        WowCompanionLootDB.fish={[7]={[444]=window(101)}}
        WowCompanionLootDB.containers={[445]=window(102)}
        local chest=window(103)
        chest.kind="object"
        WowCompanionLootDB.nodes={[446]=chest}
        local sample=D.LootSamples(99)[1]
        assert(sample.npc==4000 and sample.group and sample.of==4 and sample.quantity==5)
        local rows,rev=D.ItemSamples(99),D.revision
        assert(#rows==1 and rows[1].npc==4000)
        local seen={}
        D.EachItem(function(id) seen[id]=true end,function() end)
        rows=D.ItemSamples(99)
        assert(seen[99] and #rows==1 and rows[1].npc==4000)
        for i,kind in ipairs({"fish","inside","open"}) do
            local r=D.ItemSamples(100+i)
            assert(seen[100+i] and #r==1 and r[1].type==kind and r[1].of==3)
            assert((r[1].object or r[1].container)==443+i and r[1].quantity==2)
        end
        SCAN()
        EVENTS.SKILL_LINES_CHANGED()
        EVENTS.ITEM_DATA_LOAD_RESULT()
        assert(D.revision==rev and D.ItemSamples(99)==rows)
        WowCompanionLootDB.party[4000]=nil
        D.Changed()
        assert(D.revision>rev and #D.ItemSamples(99)==0)
    """)
    lua, _ = setup(17, chunks=[])
    lua.execute("""
        local C,nav=HarvestChecklist,PROVIDED.nav
        local S=C.BookStore
        C.Read()
        for i=1,100 do TICK(.05,true) if S.known() then break end end
        local rec={kind="trainer",npc=900,type=2,rows={{spell=2660}},map=MAP,x=100,y=200}
        C.journal.fold(rec,20)
        local line=assert(CompendiumProfessions.ProfessionSpells[2660])
        assert(C.BookIndex.professionsOf(S.entry("npc",900))[line]=="ours")
        nav.nearest("trainer",line)
        S.sliceEnd=math.huge
        S.solve()
        local nearest=assert(nav.nearest("trainer",line))
        assert(nearest.npc==900 and not nav.nearest("trainer",line+1))
    """)


def archive_evidence():
    from wowsim.compendium import world, snapshot

    header = "0 session schema=31 start=login install=A character=c1 time=100000"
    prefix = "\n".join([header, "1 loot fish o444 - - 7 0 0 - 424241:1",
                        "2 container 445 - 424242:1", "3 loot open o446 - - 7 0 0 - 424243:2",
                        "4 vendor 447 7 0 0 - 424244/40/1/-1", "5 handin 448 n449 - - - 424245:1",
                        "6 made 424246 2", "7 variant kill n450 424247 3 -", "8 recipes 1 1 0 19049/1",
                        "9 count"])
    first = world(17, [prefix])
    archive = snapshot(first.globals().HarvestChecklistDB.checkpoint)
    lua = world(17, [prefix, header + "\n1 made 424248 1\n2 count"], start=False)
    lua.globals().HarvestArchiveDB = lua.table_from(archive, recursive=True)
    lua.execute(r"""
        local d=HarvestDB
        d.manifest={cut=0,bytes=0,roots={}}
        for i=1,d.seq do
            local s=d.chunks[i]
            Harvest.Model.Commit(d.manifest,i,#s,Harvest.Model.Digest(s))
        end
        d.chunks[1]=nil
        local I, R = C.BookItemModel, C.BookRecipeModel
        WowCompanionItems.data="\n"
        for i=1,15 do
            local id=424240+i
            WowCompanionItems.data=WowCompanionItems.data..id.."\tWitness "..id.."\t\t\t0\n"
        end
        WowCompanionItems.baked="shared"
        WowCompanionItems.evidence="\n1\tOther\tobserved:eglink-use=Used by a player\n"
        local tally={type="fish",item=424241,map=7,object=444,drops=1,of=97,denominator="windows"}
        WC.LootData.ItemSamples=function(id) return id==424241 and {tally} or {} end
        -- Either the first read or the scan before dropping chunks hashes each archive block.
        assert(HarvestArchiveDB.blocks["book.items"][424241], "missing archived fish")
        local digest,hashed=C.Sources.Digest,{}
        C.Sources.Digest=function(text,sum,pause)
            local result=digest(text,sum,pause)
            if sum then hashed[result]=(hashed[result] or 0)+1 end
            return result
        end
        C.Read()
        finish()
        assert(C.LoadLog.read.restoredFrom=="archive" and C.ReadRestored()==1)
        local q={}
        X.search("Witness",q)
        local function settle()
            S.wake()
            untilDone(function() return S.known() and X.namesDone and X.indexIdle() and not q.job end)
            assert(not C.LoadLog.jobError,C.LoadLog.jobError)
        end
        settle()
        assert(X.ix.entries["recipe:19049"] and X.knownBy(19049)=="you")
        local function check(id,kind,t)
            assert(q.hits["item:"..id] and S.itemSeen(id),id)
            local ways
            untilDone(function() ways=I.itemWays(id) return ways and not ways.localPending end)
            assert(not select(2,R.itemWayShort(id)),id)
            assert(I.getItSection(id,ways).rows[1].note~=I.NO_WAY,id)
            local how=I.howSections(id)[1].rows
            assert(#how==1 and how[1].note:find("2 Jan"),how[1].note)
            local rec=PROVIDED.compendium.thing("item",id)
            assert(not rec.pending and #rec.sources==1 and rec.sources[1].type==kind and rec.sources[1].at==t,id)
            return rec.sources[1]
        end
        local kinds={"fish","inside","open","vendor","reward","made","variant"}
        for i,kind in ipairs(kinds) do
            local r=check(424240+i,kind,100000+i)
            if i==1 then assert(r.drops==1 and r.of==97 and r.object==444 and not tally.at) end
            if i==5 then assert(r.quest==448 and r.choice) end
        end
        check(424248,"made",100001)
        C.Sources.Digest=digest
        local function checked(address,blob)
            local hash=tonumber(blob:match("^(%d+):"))
            assert(hashed[hash]==1,address.." hashed "..(hashed[hash] or 0).." times")
            hashed[hash]=nil
        end
        checked("head",HarvestArchiveDB.head)
        for name,blocks in pairs(HarvestArchiveDB.blocks) do
            for key,blob in pairs(blocks) do checked(name..":"..key,blob) end
        end
        C.journal.fold({kind="vendor",npc=447,rows={}},100010)
        assert(not check(424244,"vendor",100004).offer)
        for i,r in ipairs({
            {kind="loot",window="fish",src="object",id=444,map=7,items={[424249]=1}},
            {kind="container",id=445,items={[424250]=1}},
            {kind="loot",window="open",src="object",id=446,items={[424251]=1}},
            {kind="vendor",npc=447,rows={{item=424252,price=100}}},
            {kind="handin",quest=448,rewards={[424253]=1}},
            {kind="made",item=424254,quantity=2},
            {kind="variant",item=424255,suffix=3},
        }) do C.journal.fold(r,100010+i) end
        C.journal.fold({kind="craft",spell=18244},100020)
        settle()
        assert(X.ix.entries["recipe:18244"] and not X.knownBy(18244))
        for i,kind in ipairs(kinds) do check(424248+i,kind,100010+i) end
    """)


def fishing_evidence_and_version_tokens():
    """Cover r6-review-data-packs fishing regression, Book.items.trainers, and monotonic version tokens."""
    lua, _ = setup(17, chunks=[])
    lua.execute(r"""
        local C = HarvestChecklist
        local B, S, X, I, R = C.Book, C.BookStore, C.BookIndex, C.BookItemModel, C.BookRecipeModel
        C.Read()
        for i = 1, 100 do TICK(.05, true) if S.known() then break end end
        assert(S.known())

        -- Fishing regression (r6-review-data-packs.md): fishing catches go into b.items[id].loot,
        -- NEVER into e.gave on the fishing bobber object (or FX.fields(bobber).gave).
        local itemRev0 = B.ItemRev(6645)
        local objRev0 = B.EntityRev("object:35591")
        C.journal.fold({kind="loot", window="fish", src="object", id=35591, map=1431, x=500, y=500, items={[6645]=1}}, 200001)
        C.journal.fold({kind="loot", window="open", src="object", id=175802, map=1431, x=500, y=500, items={[12638]=2}}, 200002)
        local bobber = S.entry("object", 35591)
        assert(bobber.fish == true and bobber.opened == 0)
        assert(next(bobber.gave) == nil, "fishing catch must not populate e.gave on fishing bobber")
        assert(#X.fields(bobber).gave == 0, "fishing catch must not leak into search fields.gave")
        local chest = S.entry("object", 175802)
        assert(not chest.fish and chest.opened == 1 and chest.gave[12638] == 2)
        assert(X.hasPersonalItem(6645) and S.itemSeen(6645))
        assert(S.observations(6645).loot["fish:object:35591:1431:0"] ~= nil)
        local psrc = S.personalSources(6645)
        assert(#psrc == 1 and psrc[1].type == "fish" and psrc[1].object == 35591 and psrc[1].map == 1431)
        assert(R.itemWayShort(6645) == "fished")
        assert(B.ItemRev(6645) > itemRev0 and B.EntityRev("object:35591") > objRev0)
        assert(B.EntityRev("object", 35591) == B.EntityRev("object:35591"))
        assert(B.EntityRev("quest:35591") == 0 and B.EntityRev("quest", 35591) == 0 and B.EntityRev("item:35591") == 0)

        -- Book.items[id].trainers replaces FX.personal.byItem for trainer-taught item refs.
        assert(X.personal.byItem == nil and X.personal.rewards == nil)
        local trItemRev0, recRev0 = B.ItemRev(77777), B.RecipeRev()
        C.journal.fold({kind="trainer", npc=901, map=1431, rows={{item=77777, spell=2660}}}, 200003)
        assert(X.hasPersonalItem(77777) and S.observations(77777).trainers[901] ~= nil)
        assert(B.ItemRev(77777) == trItemRev0 + 1 and B.RecipeRev() > recRev0)
        local ways = I.itemWaySections(77777)
        local foundTaught = false
        for _, sec in ipairs(ways) do
            if sec.label == "Taught by" and sec.rows[1] and sec.rows[1].e and sec.rows[1].e.npc == 901 then
                foundTaught = true
            end
        end
        assert(foundTaught, "trainer-taught item must appear in Taught by via Book.items.trainers")
        -- Nit 3: trainer-only item is included in personalSources, howDoorSection, and itemWayShort.
        local tsrc = S.personalSources(77777)
        assert(#tsrc == 1 and tsrc[1].type == "trainer" and tsrc[1].npc == 901 and tsrc[1].offer ~= nil)
        local shortWay, unseen = R.itemWayShort(77777)
        assert(shortWay == "taught by a trainer" and not unseen, tostring(shortWay))
        local door = I.howDoorSection(77777, ways)
        assert(door.rows[1].name:find("your journal", 1, true), door.rows[1].name)

        -- Nit 8: pre-schema-27 shifted variant (nil suffix/bonus) witnesses sighting without rendering in Variants seen.
        C.journal.fold({kind="variant", item=77778}, 200004)
        assert(S.itemSeen(77778) and #S.personalSources(77778) == 1 and S.personalSources(77778)[1].type == "variant")
        for _, sec in ipairs(I.craftSections(77778)) do
            assert(sec.part ~= "variants-seen", "unidentified pre-schema-27 variant must not render in Variants seen")
        end

        -- QuestRev, Gen, and Creatures.NpcVersion monotonic counters.
        local qRev0, gen0 = B.QuestRev(448), B.Gen()
        C.journal.fold({kind="turnin", quest=448, coin=100, xp=50}, 200004)
        assert(B.QuestRev(448) > qRev0)
        -- Whole offer list lapsing a previously-offered quest must bump B.QuestRev(q).
        C.journal.fold({kind="offer", src="npc", id=902, window="gossip", rows={{quest=449, state="offer"}}}, 200005)
        local q449Offer = B.QuestRev(449)
        assert(q449Offer > 0 and B.Gives(S.book.npcs[902], 449))
        C.journal.fold({kind="offer", src="npc", id=902, window="gossip", rows={}}, 200006)
        assert(not B.Gives(S.book.npcs[902], 449))
        assert(B.QuestRev(449) > q449Offer, "lapsing an offer via whole list must bump B.QuestRev")
        assert(B.TouchGen() > gen0 and B.Gen() > gen0)
        local v0 = C.NpcVersion(999123)
        assert(C.NpcLabel(999123, { name = "Packed" }, true) == "Packed")
        assert(C.NpcVersion(999123) == v0)
        local origId = C.Game.CreatureIdentity
        local curName, curTitle = "First Name", nil
        C.Game.CreatureIdentity = function(id)
            if id == 999123 then return curName, curTitle, 9991230, true end
            return origId(id)
        end
        -- First live tooltip read must advance NpcVersion past the knownOnly fallback.
        assert(C.NpcName(999123) == "First Name")
        local v1 = C.NpcVersion(999123)
        assert(v1 > v0, "initial tooltip read must advance C.NpcVersion")
        assert(C.NpcVersion(999123) == v1)
        -- Global TOOLTIP_DATA_UPDATE must advance NpcVersion BEFORE C.NpcTitle is called (no cache deadlock).
        curTitle = "Riding Trainer"
        C.NpcUpdate("TOOLTIP_DATA_UPDATE", nil, false)
        local v2 = C.NpcVersion(999123)
        assert(v2 > v1, "global TOOLTIP_DATA_UPDATE must advance C.NpcVersion before lazy read")
        assert(C.NpcTitle(999123) == "Riding Trainer")
        local v3 = C.NpcVersion(999123)
        assert(v3 >= v2 and C.NpcVersion(999123) == v3)
        -- Handle-specific TOOLTIP_DATA_UPDATE must also advance NpcVersion BEFORE lazy read / refresh.
        curTitle = "Master Riding Trainer"
        C.NpcUpdate("TOOLTIP_DATA_UPDATE", 9991230, false)
        local v4 = C.NpcVersion(999123)
        assert(v4 > v3, "handle TOOLTIP_DATA_UPDATE must advance C.NpcVersion before lazy read")
        assert(C.NpcTitle(999123) == "Master Riding Trainer")
        local v5 = C.NpcVersion(999123)
        assert(v5 >= v4 and C.NpcVersion(999123) == v5)
        C.Game.CreatureIdentity = origId
    """)


def main():
    archive_evidence()
    fishing_evidence_and_version_tokens()
    reference_answers()
    personal_evidence()
    quest_evidence()
    postings()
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
        local cold = PROVIDED.compendium.thing("npc",9033)
        assert(cold.pending and cold.kills==nil and cold.corpses==nil)
        HarvestChecklist.Read()
        for i=1,200 do TICK(.05,true); if HarvestChecklist.Ready() then break end end
        local npc = PROVIDED.compendium.thing("npc", 9033)
        assert(npc.kills==0 and npc.corpses==0)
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
        assert(b.travel.c1.count==3 and b.travel["c1:0"][3].seconds==9)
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
    lua,_=setup(17, chunks=[])
    helper = Path(__file__).resolve().parents[1] / "src/mcp/live/place.lua"
    lua.execute("local a = {}\n" + helper.read_text(encoding="utf-8") + """
        local c=HarvestChecklist
        local fx,s=c.BookIndex,c.BookStore
        c.Read()
        for i=1,200 do TICK(.05,true); if s.known() then break end end
        assert(s.known())
        local giver,taker=c.Book.blank(99001),c.Book.blank(99002)
        giver.maps[MAP],taker.maps[MAP]=1,1
        giver.offers[99003]={other="offer"}
        taker.offers[99003]={other="ready"}
        s.book.npcs[99001],s.book.npcs[99002]=giver,taker
        fx.project(taker)
        fx.project(giver)
        local f=c.Facts()
        for _,id in ipairs({99001,99002}) do
            c.Places.Add(f,{kind="interaction",src="npc",id=id,what="merchant",map=MAP,art=2169,
                x=300,y=600,inst=c.Game.MapOrigin(MAP),north=60,west=30,z=id-98984,ze=.1},50,1)
            s.placeOf(s.entry("npc",id),MAP)
        end
        s.sliceEnd=math.huge
        s.solve()
        local q=PROVIDED.compendium.thing("quest",99003)
        assert(#q.givers==1 and q.givers[1].id==99001)
        assert(#q.turnins==1 and q.turnins[1].id==99002)
        local api=PROVIDED.compendium
        local use=WC.Use
        WC.Use=function(k) if k=="compendium" then return api end return use(k) end
        c.Game.OnQuest=function() end
        local p,v=resolve("quest:99003")
        assert(not p and v.locationKind=="role_unknown" and v.starts and v.ends)
        assert(not WC.Pages.Row("quest:99003").spot)
        for _,role in ipairs({"starts","ends"}) do
            a.role=role
            local p,v=resolve("quest:99003")
            assert(p and p.id==q[role].spots[1].id and v.role==role and v.locationKind=="spot",role)
            local floor=assert(p.surfaces[1])
            assert(floor.x and floor.y and floor.c and floor.z==p.id-98984)
            a.role=nil
            c.Game.OnQuest=function() return role=="ends" end
            assert(resolve("quest:99003").id==p.id and WC.Pages.Row("quest:99003").spot.id==p.id)
        end
        WC.Use=use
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
    gc_invariance()
    warmed_map_gc_invariance_and_admits_window()
    long_session_memory_bounds()
    print("Compendium provider evidence passed")


def gc_invariance():
    """Every answer kind tested on its own isolated entity (no overlapping asks
    masking an owner): settle, force a full GC, ask once, exact equality.
    Drawing geometry stays weak-cached and is held only by drawing owners."""
    lua, _ = setup(17, chunks=[])
    helper = Path(__file__).resolve().parents[1] / "src/mcp/live/place.lua"
    lua.execute("local a = {}\n" + helper.read_text(encoding="utf-8") + r"""
        local C = HarvestChecklist
        local S, FX, B, List, P, Layers = C.BookStore, C.BookIndex, C.Book, C.BookListModel, C.BookPlaces, C.BookLayers
        local nav, api = PROVIDED.nav, PROVIDED.compendium
        local use = WC.Use
        WC.Use = function(k) if k == "compendium" then return api end return use(k) end
        local AWAY = 1453
        local AWAY2 = 1454
        C_Map.GetMapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. m } end
        C.Game.MapInfo = C_Map.GetMapInfo
        C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
        C.Game.PlayerFaction = function() return "Alliance" end
        C.Read()
        for i = 1, 200 do TICK(.05, true); if S.mapsReady() and S.during and S.during.warmed then break end end
        assert(S.mapsReady() and S.warmedMap and S.warmedMap ~= AWAY and S.warmedMap ~= AWAY2)
        local HERE = S.warmedMap

        -- Distinct labels so every asker queries its own isolated entity (zero overlap!)
        local LABELS = {
            [99101] = "FindPlace Guard",
            [99104] = "NearestVendor Guard",
            [99105] = "LivePlace Guard",
            [99108] = "SpotApproach Guard",
            [99118] = "PackedPatrol Wolf",
        }
        local origLabel = C.NpcLabel
        C.NpcLabel = function(id, cl, raw)
            if LABELS[id] then return LABELS[id] end
            return origLabel(id, cl, raw)
        end

        local function seedPersonalNpc(id, map, x, y)
            local npc = B.blank(id)
            npc.maps[map] = 100
            S.book.npcs[id] = npc
            FX.project(npc)
            C.Places.Add(C.Facts(), {
                kind = "interaction", src = "npc", id = id, what = "merchant", map = map, art = 2169,
                x = x, y = y, inst = C.Game.MapOrigin(map), north = y / 10, west = x / 10, z = 10, ze = .1,
            }, 100, 1)
        end
        local syntheticClaims = {} -- simulates immutable pack backing store for synthetic test claims
        local function seedClaimObj(id, name, ptsByMap, extra)
            local cl = { name = name, windows = {}, offers = {}, takes = {}, points = ptsByMap }
            for k, v in pairs(extra or {}) do cl[k] = v end
            syntheticClaims[#syntheticClaims + 1] = cl
            C.Claims.cache.object[id] = cl
            return S.applyClaim("object", id, cl)
        end
        local function seedHabitatObj(id, name, map, diedPts)
            local cl = { name = name, windows = {}, offers = {}, takes = {}, died = { [map] = diedPts } }
            syntheticClaims[#syntheticClaims + 1] = cl
            C.Claims.cache.object[id] = cl
            return S.applyClaim("object", id, cl)
        end
        local function seedFlipObj(id, name)
            local cl = {
                name = name, windows = {}, offers = {}, takes = {},
                points = {
                    [AWAY] = { { x = 100, y = 100 }, { x = 110, y = 110 } },
                    [AWAY2] = { { x = 200, y = 200 } },
                },
            }
            syntheticClaims[#syntheticClaims + 1] = cl
            local obj = B.blank(nil, id)
            obj.maps[AWAY2] = 100
            S.book.objects[id] = obj
            C.Claims.cache.object[id] = cl
            return S.applyClaim("object", id, cl)
        end

        -- 1) nav.find: personal live NPC (99101), multi-window claim object (99102), habitat object (99103)
        seedPersonalNpc(99101, AWAY, 300, 600)
        S.book.objects[99102] = B.blank(nil, 99102)
        seedClaimObj(99102, "FindClaim Box", { [AWAY] = { { x = 200, y = 300 }, { x = 210, y = 305 } } })
        S.book.objects[99103] = B.blank(nil, 99103)
        seedHabitatObj(99103, "FindHabitat Ore", AWAY, { { x = 420, y = 440 }, { x = 460, y = 450 } })

        -- 2) nav.nearest: isolated off-zone multi-window auctioneer NPC (99104)
        local nearClaim = {
            name = "NearestVendor Guard",
            windows = { auctioneer = true },
            react = { A = 5, H = 5 },
            offers = {}, takes = {},
            points = { [AWAY] = { { x = 310, y = 320 }, { x = 325, y = 330 } } },
        }
        local nearNpc = B.blank(99104)
        nearNpc.windows.auctioneer = 100
        nearNpc.maps[AWAY] = 100
        S.book.npcs[99104] = nearNpc
        C.Claims.cache.npc[99104] = nearClaim
        local eNear = S.applyClaim("npc", 99104, nearClaim)
        FX.project(eNear)
        FX.mark(eNear)

        -- 3) live_place: personal live NPC (99105), multi-window claim object (99106), habitat object (99107)
        seedPersonalNpc(99105, AWAY, 350, 620)
        seedClaimObj(99106, "LiveClaim Box", { [AWAY] = { { x = 230, y = 330 }, { x = 240, y = 335 } } })
        seedHabitatObj(99107, "LiveHabitat Ore", AWAY, { { x = 510, y = 520 }, { x = 540, y = 530 } })

        -- 4) nav.spotApproach: isolated personal live NPC (99108)
        seedPersonalNpc(99108, AWAY, 300, 600)

        -- 5) Unowned WC.Pages.Resolve: multi-window claim object (99109) and habitat object (99110)
        seedClaimObj(99109, "UnownedClaim Box", { [AWAY] = { { x = 260, y = 360 }, { x = 270, y = 365 } } })
        seedHabitatObj(99110, "UnownedHabitat Ore", AWAY, { { x = 610, y = 620 }, { x = 630, y = 635 } })

        -- 6) Owned WC.Pages.Resolve: habitat object (99111)
        seedHabitatObj(99111, "OwnedHabitat Ore", AWAY, { { x = 710, y = 720 }, { x = 735, y = 730 } })

        -- 7) Mounted UI reader + BookLayers draw: habitat object (99112)
        seedHabitatObj(99112, "UiHabitat Ore", AWAY, { { x = 810, y = 820 }, { x = 835, y = 830 } })

        -- 8) Store.lastMap (99113), Store.bestLocation unowned (99114), searchWork scoring (99115)
        seedFlipObj(99113, "LastMapFlip Chest")
        seedFlipObj(99114, "BestLocFlip Chest")
        local eSearch = seedFlipObj(99115, "SearchFlipZebra Chest")
        S.book.objects[99115].name = "SearchFlipZebra Chest"
        S.book.objects[99115].opened = 1
        FX.project(eSearch)
        FX.mark(eSearch)
        FX.search("SearchFlipZebra")
        for _ = 1, 50 do
            FX.work(function() return false end, function() end, S.claimsDone)
            if FX.isNamesDone() and FX.indexIdle() then break end
        end
        FX.search("")

        -- 9) Store.localRow (99116)
        seedClaimObj(99116, "LocalRow Box", { [AWAY] = { { x = 150, y = 160 }, { x = 165, y = 175 } } })

        -- 10) Store.eachWarmedPlace on HERE (99117)
        local wObj = B.blank(nil, 99117)
        wObj.maps[HERE] = 100
        S.book.objects[99117] = wObj
        FX.project(wObj)
        local eWarmed = seedClaimObj(99117, "WarmedHere Box", { [HERE] = { { x = 410, y = 410 }, { x = 425, y = 420 } } })
        FX.projectMaps(eWarmed)
        FX.resetPostings()
        FX.mark(eWarmed)
        -- Re-prewarm HERE so 99117 is warmed under "zone"
        S.during.warmed = false
        for i = 1, 200 do
            S.wake()
            TICK(.05, true)
            if S.during and S.during.warmed then break end
        end
        assert(S.during and S.during.warmed, "HERE did not re-warm")

        -- 11) Packed moving NPC (99118) via live_place
        local packedHeader = {
            npc = 99118, ui = AWAY, source = "mine",
            stationary = false, pins = {},
            meta = { motion = "speed", origin = "packed" },
            map = { nx = 250, ny = 250, exposure = "" },
        }
        local fakePack = { entries = { ["99118:" .. AWAY] = true } }
        local origLookup, origHeader, origGround = C.Fused.Lookup, C.Fused.Header, C.Fused.Ground
        C.Fused.Lookup = function(id, map)
            if id == 99118 and map == AWAY then return fakePack, "99118:" .. AWAY, "mine" end
            return origLookup(id, map)
        end
        C.Fused.Header = function(id, map)
            if id == 99118 and map == AWAY then return packedHeader end
            return origHeader(id, map)
        end
        C.Fused.Ground = function(id, map, facts, m, paced)
            if id == 99118 and map == AWAY then return C.Grid.BoxShape(120, 140, 160, 180) end
            return origGround(id, map, facts, m, paced)
        end
        FX.packedMaps[99118] = { [AWAY] = true }

        local function settle()
            S.sliceEnd = math.huge
            for _ = 1, 200 do
                if not next(S.jobs) then break end
                for _, j in pairs(S.jobs) do
                    if j.place or j.key:match("^fill:") then S.resolve(j) end
                end
                TICK(.05, true)
            end
        end

        local pageOwner = {}
        local uiReader = S.mount()

        local function runSearchOnce()
            FX.search("")
            FX.search("SearchFlipZebra")
            S.sliceEnd = math.huge
            for _ = 1, 50 do
                if not FX.job then break end
                S.searchWork(FX)
            end
            local row = FX.top and FX.top[1]
            return row and row.away or nil
        end

        local function askOnce(checkDraw)
            local fPlace = nav.find({ kind = "npc", name = "FindPlace Guard", any = true })
            local fClaim = nav.find({ kind = "object", name = "FindClaim Box", any = true })
            local fHab = nav.find({ kind = "object", name = "FindHabitat Ore", any = true })
            local nearBest, _, nearPend = nav.nearest("auction")
            local _, lpPlace = resolve("npc:99105")
            local _, lpClaim = resolve("object:99106")
            local _, lpHab = resolve("object:99107")
            local _, lpPacked = resolve("npc:99118")
            local pin = { npc = 99108, map = AWAY, x = 30, y = 60 }
            local surf, _, pt = nav.spotApproach(pin, true)
            local pUnownedClaim = WC.Pages.Resolve("object:99109")
            local pUnownedHab = WC.Pages.Resolve("object:99110")
            local pOwnedHab = WC.Pages.Resolve("object:99111", { owner = pageOwner })
            local e112 = S.entry("object", 99112)
            local uiSub = S.read(uiReader, P.subject, e112)
            local uiLayers = { marks = {} }
            if uiSub and uiSub.placed then Layers.placeLayers(uiSub, uiLayers, uiReader) end
            local e113 = S.entry("object", 99113)
            local e114 = S.entry("object", 99114)
            local e116 = S.entry("object", 99116)
            local lastMap = S.lastMap(e113)
            local bestUnowned = S.bestLocation(e114)
            local searchAway = runSearchOnce()
            local localRow = S.localRow(e116, AWAY)
            local warmedRank
            S.eachWarmedPlace(function(e, p)
                if e.object == 99117 then warmedRank = p.rank end
            end)
            return {
                findPlace = fPlace[1] and fPlace[1].locationKind or "none",
                findClaim = fClaim[1] and fClaim[1].locationKind or "none",
                findHab = fHab[1] and fHab[1].x and (fHab[1].locationKind .. ":" .. math.floor(fHab[1].x * 10 + 0.5) .. ":" .. math.floor(fHab[1].y * 10 + 0.5)) or (fHab[1] and fHab[1].locationKind or "none"),
                nearest = (not nearPend and nearBest and nearBest.npc == 99104) and "ready" or "pending",
                lpPlace = lpPlace and lpPlace.locationKind or "none",
                lpClaim = lpClaim and lpClaim.locationKind or "none",
                lpHab = lpHab and (lpHab.locationKind .. ":" .. tostring(lpHab.x) .. ":" .. tostring(lpHab.y)) or "none",
                lpPacked = lpPacked and (lpPacked.locationKind .. ":" .. tostring(lpPacked.x) .. ":" .. tostring(lpPacked.y)) or "none",
                spotApproach = (surf ~= false and pt ~= nil) and "ready" or "pending",
                pUnownedClaim = pUnownedClaim and not pUnownedClaim.waiting and pUnownedClaim.placeSpot and pUnownedClaim.placeSpot.locationKind or "pending",
                pUnownedHabAnswer = pUnownedHab and pUnownedHab.placeSpot and pUnownedHab.placeSpot.x and (pUnownedHab.placeSpot.locationKind .. ":" .. math.floor(pUnownedHab.placeSpot.x * 10 + 0.5)) or "none",
                pOwnedHab = pOwnedHab and not pOwnedHab.waiting and pOwnedHab.map and #pOwnedHab.map.areas == 1 and pOwnedHab.placeSpot and pOwnedHab.placeSpot.locationKind or "pending",
                uiHabDrawn = (uiSub and not uiSub.pending and uiLayers.shapes[1] and not uiLayers.waiting) and "drawn" or "pending",
                lastMap = lastMap,
                bestUnowned = bestUnowned and bestUnowned.map or nil,
                searchAway = searchAway,
                localRow = localRow and not localRow.pending and localRow.placed and localRow.placed.rank or "pending",
                warmedRank = warmedRank,
            }
        end

        -- Settle everything once (pre-settle searchFlip/bestLocation maps via placeOf since unowned bestLocation peeks)
        S.placeOf(S.entry("object", 99114), AWAY)
        S.placeOf(S.entry("object", 99115), AWAY)
        for _ = 1, 20 do
            local r = askOnce()
            if r.findPlace == "spot" and r.findClaim == "spot" and r.findHab:match("^area:")
                and r.nearest == "ready" and r.lpPlace == "spot" and r.lpClaim == "spot"
                and r.lpHab:match("^area:") and r.lpPacked:match("^area:")
                and r.spotApproach == "ready" and r.pUnownedClaim == "spot"
                and r.pUnownedHabAnswer:match("^area:") and r.pOwnedHab == "area"
                and r.uiHabDrawn == "drawn" and r.lastMap == AWAY2
                and r.bestUnowned == AWAY2 and r.searchAway == ("Zone " .. AWAY2)
                and r.localRow == 2 and r.warmedRank == 2 then break end
            settle()
        end
        local before = askOnce()
        assert(before.findPlace == "spot", "setup findPlace: " .. tostring(before.findPlace))
        assert(before.findClaim == "spot", "setup findClaim: " .. tostring(before.findClaim))
        assert(before.findHab:match("^area:"), "setup findHab: " .. tostring(before.findHab))
        assert(before.nearest == "ready", "setup nearest: " .. tostring(before.nearest))
        assert(before.lpPlace == "spot", "setup lpPlace: " .. tostring(before.lpPlace))
        assert(before.lpClaim == "spot", "setup lpClaim: " .. tostring(before.lpClaim))
        assert(before.lpHab:match("^area:"), "setup lpHab: " .. tostring(before.lpHab))
        assert(before.lpPacked:match("^area:"), "setup lpPacked: " .. tostring(before.lpPacked))
        assert(before.spotApproach == "ready", "setup spotApproach: " .. tostring(before.spotApproach))
        assert(before.pUnownedClaim == "spot", "setup pUnownedClaim: " .. tostring(before.pUnownedClaim))
        assert(before.pUnownedHabAnswer:match("^area:"), "setup pUnownedHabAnswer: " .. tostring(before.pUnownedHabAnswer))
        assert(before.pOwnedHab == "area", "setup pOwnedHab: " .. tostring(before.pOwnedHab))
        assert(before.uiHabDrawn == "drawn", "setup uiHabDrawn: " .. tostring(before.uiHabDrawn))
        assert(before.lastMap == AWAY2, "setup lastMap: " .. tostring(before.lastMap))
        assert(before.bestUnowned == AWAY2, "setup bestUnowned: " .. tostring(before.bestUnowned))
        assert(before.searchAway == ("Zone " .. AWAY2), "setup searchAway: " .. tostring(before.searchAway))
        assert(before.localRow == 2, "setup localRow: " .. tostring(before.localRow))
        assert(before.warmedRank == 2, "setup warmedRank: " .. tostring(before.warmedRank))
        assert(S.owners.provider == nil, "provider owner must not exist")

        -- Force full GC, verify unowned off-zone geometry was freed while drawn geometry survived, then ask ONCE
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.projections["habitat:object:99103:" .. AWAY] == nil, "unowned nav.find habitat geometry must be GC-collected")
        assert(S.projections["habitat:object:99107:" .. AWAY] == nil, "unowned live_place habitat geometry must be GC-collected")
        assert(S.projections["habitat:object:99110:" .. AWAY] == nil, "unowned page habitat geometry must be GC-collected")
        assert(S.projections["packed:npc:99118:" .. AWAY] == nil, "unowned packed geometry must be GC-collected")
        assert(S.places["99101:" .. AWAY] == nil and S.places["99105:" .. AWAY] == nil, "unowned off-zone personal geometry must be GC-collected")
        assert(S.projections["habitat:object:99111:" .. AWAY] ~= nil, "owned page must retain its habitat geometry")
        assert(S.projections["habitat:object:99112:" .. AWAY] ~= nil, "mounted UI reader must retain its habitat geometry")

        local after = askOnce()
        for k, v in pairs(before) do
            assert(after[k] == v, "GC changed " .. k .. ": " .. tostring(v) .. " -> " .. tostring(after[k]))
        end
        assert(S.owners.provider == nil, "provider owner must not be created after GC")

        -- Closing drawing owners releases their weak geometry while compact answers remain in S.answers
        uiReader.close()
        WC.Kept("Core/Pages").providers.compendium.close(pageOwner)
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.projections["habitat:object:99111:" .. AWAY] == nil, "closing pageOwner must release habitat geometry")
        assert(S.projections["habitat:object:99112:" .. AWAY] == nil, "closing uiReader must release habitat geometry")
        assert(S.answers["habitat:object:99111:" .. AWAY] ~= nil and S.answers["habitat:object:99112:" .. AWAY] ~= nil,
            "compact answers must remain after drawing owners close")

        -- Re-decoding a pack claim into a fresh table (as Claims.cache does after GC) must still hit Store.answers
        local freshCopy = { name = "LiveClaim Box", windows = {}, offers = {}, takes = {},
            points = { [AWAY] = { { x = 230, y = 330 }, { x = 240, y = 335 } } } }
        syntheticClaims[#syntheticClaims + 1] = freshCopy
        S.catalogue.objects[99106] = nil
        C.Claims.cache.object[99106] = freshCopy
        local _, lpReDecoded = resolve("object:99106")
        assert(lpReDecoded and lpReDecoded.locationKind == "spot" and not next(S.jobs),
            "re-decoded pack claim after Claims.cache GC must still hit Store.answers without re-solving")

        C.Fused.Lookup, C.Fused.Header, C.Fused.Ground = origLookup, origHeader, origGround
        WC.Use = use
    """)


def warmed_map_gc_invariance_and_admits_window():
    """Warmed-map GC invariance with an active player position (habitat, personal area,
    personal moving tiers, packed ground, direct spot, multi-window claim) plus the
    planted admitsWindow divergence case (spot + area reaching that spot)."""
    lua, _ = setup(17, chunks=[])
    helper = Path(__file__).resolve().parents[1] / "src/mcp/live/place.lua"
    lua.execute("local a = {}\n" + helper.read_text(encoding="utf-8") + r"""
        local C = HarvestChecklist
        local S, FX, B, T = C.BookStore, C.BookIndex, C.Book, C.Places
        local nav, api = PROVIDED.nav, PROVIDED.compendium
        local use = WC.Use
        WC.Use = function(k) if k == "compendium" then return api end return use(k) end
        local AWAY = 1453
        C_Map.GetMapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. m } end
        C.Game.MapInfo = C_Map.GetMapInfo
        C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
        C.Game.PlayerFaction = function() return "Alliance" end
        C.Read()
        for i = 1, 200 do TICK(.05, true); if S.mapsReady() and S.during and S.during.warmed then break end end
        assert(S.mapsReady() and S.warmedMap and S.warmedMap ~= AWAY)
        local HERE = S.warmedMap

        -- Player stands on HERE at (0.10, 0.10) = (100, 100) yd so B.Ground/B.Place measure player-relative boundary points.
        C_Map.GetBestMapForUnit = function() return HERE end
        C_Map.GetPlayerMapPosition = function(map) if map == HERE then return { x = 0.10, y = 0.10 } end end
        local px, py = 100, 100

        local LABELS = {
            [99121] = "WarmedArea Wolf",
            [99122] = "WarmedMover Stag",
            [99123] = "WarmedPacked Bear",
            [99124] = "WarmedSpot Guard",
        }
        local origLabel = C.NpcLabel
        C.NpcLabel = function(id, cl, raw)
            if LABELS[id] then return LABELS[id] end
            return origLabel(id, cl, raw)
        end

        local syntheticClaims = {}
        local function addMap(e, map)
            e.maps[map] = 100
            FX.project(e)
            FX.projectMaps(e)
        end

        -- Enable trusted plates in C.Facts() so edge sightings produce area / moving shapes.
        T.Add(C.Facts(), {
            kind = "session", schema = 31, start = "login", install = "A",
            nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
            nameplateShowAll = "1", nameplateShowEnemyMinus = "1",
            nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
        }, 50, 1, 45)

        -- 1) Habitat on HERE (planted bug: player at (0.10,0.10), zone release + GC moved nav.find 421.45 -> 427.13 yd)
        local habClaim = {
            name = "WarmedHabitat Ore", windows = {}, offers = {}, takes = {},
            died = { [HERE] = { { x = 420, y = 440 }, { x = 460, y = 450 } } },
        }
        syntheticClaims[#syntheticClaims + 1] = habClaim
        local habObj = B.blank(nil, 99120)
        habObj.maps[HERE] = 100
        S.book.objects[99120] = habObj
        C.Claims.cache.object[99120] = habClaim
        local eHab = S.applyClaim("object", 99120, habClaim)
        addMap(eHab, HERE)

        -- 2) Personal live area NPC on HERE (range sighting, no spot)
        local areaNpc = B.blank(99121)
        areaNpc.maps[HERE] = 100
        S.book.npcs[99121] = areaNpc
        FX.project(areaNpc)
        T.Add(C.Facts(), {
            kind = "edge", edge = "in", loading = false, dead = false, npc = 99121, life = 101,
            map = HERE, x = 500, y = 400, near = 9, combat = false, threat = -1, tap = false, mine = false, speed = 0,
        }, 100, 1, 45)

        -- 3) Personal live moving NPC on HERE (with tiers)
        local moverNpc = B.blank(99122)
        moverNpc.maps[HERE] = 100
        S.book.npcs[99122] = moverNpc
        FX.project(moverNpc)
        T.Add(C.Facts(), {
            kind = "edge", edge = "in", loading = false, dead = false, npc = 99122, life = 201,
            map = HERE, x = 350, y = 300, near = 15, combat = false, threat = -1, tap = false, mine = false, speed = 3,
        }, 101, 1, 45)
        T.Add(C.Facts(), {
            kind = "edge", edge = "in", loading = false, dead = false, npc = 99122, life = 201,
            map = HERE, x = 410, y = 320, near = 15, combat = false, threat = -1, tap = false, mine = false, speed = 3,
        }, 102, 1, 45)

        -- 4) Packed moving NPC on HERE
        local packedHeader = {
            npc = 99123, ui = HERE, source = "mine",
            stationary = false, pins = {},
            meta = { motion = "speed", origin = "packed" },
            map = { nx = 250, ny = 250, exposure = "" },
        }
        local fakePack = { entries = { ["99123:" .. HERE] = true } }
        local origLookup, origHeader, origGround = C.Fused.Lookup, C.Fused.Header, C.Fused.Ground
        C.Fused.Lookup = function(id, map)
            if id == 99123 and map == HERE then return fakePack, "99123:" .. HERE, "mine" end
            return origLookup(id, map)
        end
        C.Fused.Header = function(id, map)
            if id == 99123 and map == HERE then return packedHeader end
            return origHeader(id, map)
        end
        C.Fused.Ground = function(id, map, facts, m, paced)
            if id == 99123 and map == HERE then return C.Grid.BoxShape(320, 340, 380, 400) end
            return origGround(id, map, facts, m, paced)
        end
        local packedNpc = B.blank(99123)
        packedNpc.maps[HERE] = 100
        S.book.npcs[99123] = packedNpc
        FX.project(packedNpc)
        FX.packedMaps[99123] = { [HERE] = true }
        local ePacked = S.entry("npc", 99123)
        FX.projectMaps(ePacked)

        -- 5) Personal direct-window spot NPC on HERE
        local spotNpc = B.blank(99124)
        spotNpc.maps[HERE] = 100
        S.book.npcs[99124] = spotNpc
        FX.project(spotNpc)
        T.Add(C.Facts(), {
            kind = "interaction", src = "npc", id = 99124, what = "merchant", map = HERE, art = 2169,
            x = 260, y = 310, inst = C.Game.MapOrigin(HERE), north = 31, west = 26, z = 10, ze = .1,
        }, 105, 1)

        -- 6) Multi-window claim object on HERE
        local claimHere = {
            name = "WarmedClaim Box", windows = {}, offers = {}, takes = {},
            points = { [HERE] = { { x = 220, y = 260 }, { x = 232, y = 264 } } },
        }
        syntheticClaims[#syntheticClaims + 1] = claimHere
        local claimObj = B.blank(nil, 99125)
        claimObj.maps[HERE] = 100
        S.book.objects[99125] = claimObj
        C.Claims.cache.object[99125] = claimHere
        local eClaim = S.applyClaim("object", 99125, claimHere)
        addMap(eClaim, HERE)

        -- Re-prewarm HERE so "zone" holds weak drawing geometry for every warmed entity.
        FX.resetPostings()
        S.during.warmed = false
        for _ = 1, 200 do
            S.wake()
            TICK(.05, true)
            if S.during and S.during.warmed then break end
        end
        assert(S.during and S.during.warmed, "HERE did not re-warm")

        local function settle()
            S.sliceEnd = math.huge
            for _ = 1, 200 do
                if not next(S.jobs) then break end
                for _, j in pairs(S.jobs) do S.resolve(j) end
                TICK(.05, true)
            end
        end

        local function fmtSpot(s)
            if not s then return "none" end
            return ("%s:%.6f:%.6f:%s"):format(
                tostring(s.locationKind), s.x or -1, s.y or -1,
                s.yards and ("%.6f"):format(s.yards) or "nil")
        end
        local function fmtPlace(p)
            if not p then return "none" end
            local k, near, far = B.Place(p, px, py)
            return ("%s:%s:%s"):format(
                tostring(k),
                near and ("%.6f"):format(near) or "nil",
                far and ("%.6f"):format(far) or "nil")
        end

        local function askWarmedOnce(includeMapPage)
            local fHab = nav.find({ kind = "object", name = "WarmedHabitat Ore", any = true })[1]
            local fArea = nav.find({ kind = "npc", name = "WarmedArea Wolf", any = true })[1]
            local fMover = nav.find({ kind = "npc", name = "WarmedMover Stag", any = true })[1]
            local fPacked = nav.find({ kind = "npc", name = "WarmedPacked Bear", any = true })[1]
            local fSpot = nav.find({ kind = "npc", name = "WarmedSpot Guard", any = true })[1]
            local fClaim = nav.find({ kind = "object", name = "WarmedClaim Box", any = true })[1]
            local _, lpHab = resolve("object:99120")
            local _, lpArea = resolve("npc:99121")
            local _, lpMover = resolve("npc:99122")
            local _, lpPacked = resolve("npc:99123")
            local _, lpSpot = resolve("npc:99124")
            local _, lpClaim = resolve("object:99125")
            local pClaim = WC.Pages.Resolve("object:99125")
            local rHab = S.localRow(S.entry("object", 99120), HERE, px, py)
            local rArea = S.localRow(S.entry("npc", 99121), HERE, px, py)
            local rMover = S.localRow(S.entry("npc", 99122), HERE, px, py)
            local rPacked = S.localRow(S.entry("npc", 99123), HERE, px, py)
            local rSpot = S.localRow(S.entry("npc", 99124), HERE, px, py)
            local rClaim = S.localRow(S.entry("object", 99125), HERE, px, py)
            local out = {
                fHab = fmtSpot(fHab),
                fArea = fmtSpot(fArea),
                fMover = fmtSpot(fMover),
                fPacked = fmtSpot(fPacked),
                fSpot = fmtSpot(fSpot),
                fClaim = fmtSpot(fClaim),
                lpHab = fmtSpot(lpHab),
                lpArea = fmtSpot(lpArea),
                lpMover = fmtSpot(lpMover),
                lpPacked = fmtSpot(lpPacked),
                lpSpot = fmtSpot(lpSpot),
                lpClaim = fmtSpot(lpClaim),
                pClaim = fmtSpot(pClaim and pClaim.placeSpot),
                rowHab = fmtPlace(rHab and rHab.placed) .. ":" .. tostring(rHab and rHab.dist and ("%.6f"):format(rHab.dist)),
                rowArea = fmtPlace(rArea and rArea.placed) .. ":" .. tostring(rArea and rArea.dist and ("%.6f"):format(rArea.dist)),
                rowMover = fmtPlace(rMover and rMover.placed) .. ":" .. tostring(rMover and rMover.dist and ("%.6f"):format(rMover.dist)),
                rowPacked = fmtPlace(rPacked and rPacked.placed) .. ":" .. tostring(rPacked and rPacked.dist and ("%.6f"):format(rPacked.dist)),
                rowSpot = fmtPlace(rSpot and rSpot.placed) .. ":" .. tostring(rSpot and rSpot.dist and ("%.6f"):format(rSpot.dist)),
                rowClaim = fmtPlace(rClaim and rClaim.placed) .. ":" .. tostring(rClaim and rClaim.dist and ("%.6f"):format(rClaim.dist)),
            }
            if includeMapPage then
                local pHab = WC.Pages.Resolve("object:99120")
                out.pHab = fmtSpot(pHab and pHab.placeSpot)
            end
            return out
        end

        -- Settle all warmed-map answers (including moving tiers on HERE).
        for _ = 1, 20 do
            local r = askWarmedOnce()
            if r.fHab:match("^area:") and r.fArea:match("^area:") and r.fMover:match("^area:")
                and r.fPacked:match("^area:") and r.fSpot:match("^spot:") and r.fClaim:match("^spot:") then
                break
            end
            settle()
        end
        -- Ensure weak geometry for every warmed entity is alive BEFORE zone release.
        assert(S.projections["habitat:object:99120:" .. HERE] ~= nil, "warmed habitat geometry should be alive before zone release")
        assert(S.places["99121:" .. HERE] ~= nil, "warmed area geometry should be alive before zone release")
        assert(S.places["99122:" .. HERE] ~= nil, "warmed mover geometry should be alive before zone release")
        assert(S.projections["packed:npc:99123:" .. HERE] ~= nil, "warmed packed geometry should be alive before zone release")
        assert(S.places["99124:" .. HERE] ~= nil, "warmed spot geometry should be alive before zone release")

        -- Verify boundary-point measurement (habitat nearest boundary is closer than first occupied cell).
        local habAns = S.answers["habitat:object:99120:" .. HERE].value
        local firstX, firstY = B.Ground(habAns.areas[1].shape)
        local nearX, nearY, nearD = B.Ground(habAns.areas[1].shape, px, py)
        local firstD = math.sqrt((firstX - px) ^ 2 + (firstY - py) ^ 2)
        assert(nearD < firstD - 1, ("expected nearest boundary (%.2f) strictly closer than first cell (%.2f)"):format(nearD, firstD))

        local before = askWarmedOnce(true)
        settle()
        assert(not next(S.jobs), "expected settled jobs before zone release, got: " .. tostring(next(S.jobs)))
        assert(before.fHab:match("^area:"), "before.fHab=" .. tostring(before.fHab))
        assert(before.fArea:match("^area:"), "before.fArea=" .. tostring(before.fArea))
        assert(before.fMover:match("^area:"), "before.fMover=" .. tostring(before.fMover))
        assert(before.fPacked:match("^area:"), "before.fPacked=" .. tostring(before.fPacked))
        assert(before.fSpot:match("^spot:"), "before.fSpot=" .. tostring(before.fSpot))
        assert(before.fClaim:match("^spot:"), "before.fClaim=" .. tostring(before.fClaim))
        -- Verify B.Place returned distinct near < far for area on warmed map.
        local kArea, nearArea, farArea = B.Place(S.answers["place:npc:99121:" .. HERE].value, px, py)
        assert(kArea == "area" and farArea > nearArea + 1, "B.Place on compact area must preserve near < far")

        -- Release zone retention and force full GC while player stays on HERE at (0.10, 0.10).
        S.asking("zone", nil)
        S.during = nil
        eHab, ePacked, eClaim, habAns = nil, nil, nil, nil
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.projections["habitat:object:99120:" .. HERE] == nil, "habitat geometry must be GC-collected after zone release")
        assert(S.places["99121:" .. HERE] == nil, "area geometry must be GC-collected after zone release")
        assert(S.places["99122:" .. HERE] == nil, "mover geometry must be GC-collected after zone release")
        assert(S.projections["packed:npc:99123:" .. HERE] == nil, "packed geometry must be GC-collected after zone release")
        assert(S.places["99124:" .. HERE] == nil, "spot geometry must be GC-collected after zone release")

        -- Ask ONCE after GC: every answer must match bit-for-bit, queue zero jobs, and rebuild zero geometry.
        local after = askWarmedOnce(false)
        for k, v in pairs(after) do
            assert(before[k] == v, "warmed-map GC changed " .. k .. ": " .. tostring(before[k]) .. " -> " .. tostring(v))
        end
        assert(not next(S.jobs), "post-GC warmed-map answer asks must queue zero jobs, got: " .. tostring(next(S.jobs)))
        assert(S.projections["habitat:object:99120:" .. HERE] == nil, "post-GC answer must not rebuild habitat geometry")
        assert(S.places["99121:" .. HERE] == nil and S.places["99122:" .. HERE] == nil,
            "post-GC answer must not rebuild personal geometry")
        -- Unowned page with a habitat map still returns the identical placeSpot immediately (while queuing drawing geometry).
        local pHabAfter = WC.Pages.Resolve("object:99120")
        assert(fmtSpot(pHabAfter and pHabAfter.placeSpot) == before.pHab,
            "post-GC page placeSpot changed: " .. tostring(before.pHab) .. " -> " .. tostring(fmtSpot(pHabAfter and pHabAfter.placeSpot)))
        settle()

        -- Planted admitsWindow divergence case:
        -- Two identical NPCs (99130 kept live in S.places, 99131 GC'd from S.places), each with
        -- 1 direct window spot AND 1 unlinked range area that reaches that spot (so B.Apart is empty).
        -- Feeding an unlinked range observation admitting the spot MUST behave identically regardless of GC:
        -- neither may skip re-solving or bump ans.rev.
        local function seedSpotPlusReachingArea(id)
            local npc = B.blank(id)
            npc.maps[AWAY] = 100
            S.book.npcs[id] = npc
            FX.project(npc)
            T.Add(C.Facts(), {
                kind = "interaction", src = "npc", id = id, what = "merchant", map = AWAY, art = 2169,
                x = 300, y = 300, inst = C.Game.MapOrigin(AWAY), north = 30, west = 30, z = 10, ze = .1,
            }, 200, 1)
            T.Add(C.Facts(), {
                kind = "edge", edge = "in", loading = false, dead = false, npc = id, life = id,
                map = AWAY, x = 325, y = 300, near = 9, combat = false, threat = -1, tap = false, mine = false, speed = 0,
            }, 201, 1, 45)
        end
        seedSpotPlusReachingArea(99130)
        seedSpotPlusReachingArea(99131)
        -- Control NPC 99132: direct window spot ONLY (no areas), GC'd -> admitsWindow MUST admit.
        local ctrlNpc = B.blank(99132)
        ctrlNpc.maps[AWAY] = 100
        S.book.npcs[99132] = ctrlNpc
        FX.project(ctrlNpc)
        T.Add(C.Facts(), {
            kind = "interaction", src = "npc", id = 99132, what = "merchant", map = AWAY, art = 2169,
            x = 300, y = 300, inst = C.Game.MapOrigin(AWAY), north = 30, west = 30, z = 10, ze = .1,
        }, 200, 1)

        S.placeOf(S.entry("npc", 99130), AWAY)
        S.placeOf(S.entry("npc", 99131), AWAY)
        S.placeOf(S.entry("npc", 99132), AWAY)
        settle()

        local keepGeom = assert(S.places["99130:" .. AWAY], "expected live geometry for 99130")
        local ans130 = assert(S.answers["place:npc:99130:" .. AWAY])
        local ans131 = assert(S.answers["place:npc:99131:" .. AWAY])
        local ans132 = assert(S.answers["place:npc:99132:" .. AWAY])
        -- Verify the exact planted precondition: 1 direct spot, 1 area, 0 apart areas.
        for _, p in ipairs({ keepGeom, ans130.value, ans131.value }) do
            assert(#p.spots == 1 and p.spots[1].direct and not p.moved and not p.conflict and not p.measured_motion,
                ("unexpected place flags: spots=%d moved=%s conflict=%s"):format(#p.spots, tostring(p.moved), tostring(p.conflict)))
            assert(#p.areas == 1 and #B.Apart(p) == 0,
                ("expected 1 spot-reaching area (apart=0), got areas=%d apart=%d"):format(#p.areas, #B.Apart(p)))
        end
        assert(#ans132.value.spots == 1 and ans132.value.spots[1].direct and #ans132.value.areas == 0)

        -- GC collects 99131 and 99132 weak geometry while keepGeom keeps 99130 alive.
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.places["99130:" .. AWAY] == keepGeom, "99130 geometry must stay alive")
        assert(S.places["99131:" .. AWAY] == nil, "99131 geometry must be GC-collected")
        assert(S.places["99132:" .. AWAY] == nil, "99132 geometry must be GC-collected")

        local rev130Before, rev131Before, rev132Before = ans130.rev, ans131.rev, ans132.rev
        -- Feed an unlinked range observation admitting the (300,300) spot to all three.
        for _, id in ipairs({ 99130, 99131, 99132 }) do
            T.Add(C.Facts(), {
                kind = "unit", npc = id, map = AWAY, x = 315, y = 300, near = 9,
                dead = false, combat = false, threat = -1, tap = false, mine = false, speed = 0,
            }, 210, 1, 45)
        end
        assert(S.stale["99130:" .. AWAY] == true and ans130.rev == rev130Before,
            "live 99130 with spot-reaching area must mark stale and not bump ans.rev")
        assert(S.stale["99131:" .. AWAY] == true and ans131.rev == rev131Before,
            "GC'd 99131 with spot-reaching area must also mark stale and not bump ans.rev")
        assert(not S.stale["99132:" .. AWAY] and ans132.rev > rev132Before,
            "GC'd 99132 with direct spot only must be admitted and advance ans.rev")
        local p130, pend130, stale130 = S.placeOf(S.entry("npc", 99130), AWAY)
        local p131, pend131, stale131 = S.placeOf(S.entry("npc", 99131), AWAY)
        local p132, pend132, stale132 = S.placeOf(S.entry("npc", 99132), AWAY)
        assert(p130 and p131 and not (pend130 or pend131) and stale130 and stale131,
            "both 99130 and 99131 keep their place, stale, while a background re-solve runs")
        assert(p132 and not (pend132 or stale132), "admitted 99132 must stay fresh without re-solving")

        -- Reference-only entries never form claim/habitat answers in S.answers.
        local refNpc = B.blank(99135)
        refNpc.unseen, refNpc.referenceOnly = true, true
        refNpc.claims = { died = { [AWAY] = { { x = 400, y = 400 } } } }
        local refP, refPend = S.placeOf(refNpc, AWAY)
        assert(not refPend and (refP == nil or refP.reference), "referenceOnly must never resolve to claim/habitat")
        assert(S.answers["claim:npc:99135:" .. AWAY] == nil and S.answers["habitat:npc:99135:" .. AWAY] == nil,
            "referenceOnly must never populate S.answers")

        C.Fused.Lookup, C.Fused.Header, C.Fused.Ground = origLookup, origHeader, origGround
        WC.Use = use
    """)


def long_session_memory_bounds():
    """A long simulated session of many distinct provider asks keeps Store.answers
    bounded strictly by facts and weak geometry bounded strictly by what is drawn."""
    lua, _ = setup(17, chunks=[])
    lua.execute(r"""
        local C = HarvestChecklist
        local S, P, Layers = C.BookStore, C.BookPlaces, C.BookLayers
        local api = PROVIDED.compendium
        local MAPS = { 1453, 1454, 1455, 1456 }
        C_Map.GetMapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. m } end
        C.Game.MapInfo = C_Map.GetMapInfo
        C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
        C.Game.PlayerFaction = function() return "Alliance" end
        C.Read()
        for i = 1, 200 do TICK(.05, true); if S.mapsReady() and not next(S.jobs) then break end end
        assert(S.mapsReady() and not next(S.jobs))

        local function count(t)
            local n = 0
            for _ in pairs(t) do n = n + 1 end
            return n
        end
        local function drain()
            S.sliceEnd = math.huge
            for _ = 1, 100 do
                local any = false
                for _, j in pairs(S.jobs) do
                    if j.place or j.key:match("^fill:") then any = true; S.resolve(j) end
                end
                if not any then break end
            end
        end

        local baseAnswers = count(S.answers)
        local N_HAB, N_CLAIM = 120, 40
        local habIds, claimIds, packClaims = {}, {}, {}
        for i = 1, N_HAB do
            local id = 98000 + i
            local m = MAPS[(i - 1) % #MAPS + 1]
            local cl = { name = "Hab " .. id, windows = {}, offers = {}, takes = {},
                died = { [m] = { { x = 100 + (i % 700), y = 100 + ((i * 7) % 700) } } } }
            packClaims[id] = cl
            C.Claims.cache.object[id] = cl
            S.applyClaim("object", id, cl)
            habIds[i] = { id = id, map = m }
        end
        for i = 1, N_CLAIM do
            local id = 98500 + i
            local m = MAPS[(i - 1) % #MAPS + 1]
            local cl = { name = "Claim " .. id, windows = {}, offers = {}, takes = {},
                points = { [m] = { { x = 200, y = 200 }, { x = 220, y = 210 } } } }
            packClaims[id] = cl
            C.Claims.cache.object[id] = cl
            S.applyClaim("object", id, cl)
            claimIds[i] = { id = id, map = m }
        end

        -- One drawn habitat owned by an active mounted reader
        local drawnId, drawnMap = 98999, MAPS[1]
        local drawnClaim = { name = "Drawn Hab", windows = {}, offers = {}, takes = {},
            died = { [drawnMap] = { { x = 400, y = 400 }, { x = 430, y = 420 } } } }
        C.Claims.cache.object[drawnId] = drawnClaim
        local eDrawn = S.applyClaim("object", drawnId, drawnClaim)
        local drawReader = S.mount()
        local function drawOnce()
            local sub = S.read(drawReader, P.subject, eDrawn, drawnMap)
            local layers = { marks = {} }
            if sub and sub.placed then Layers.placeLayers(sub, layers, drawReader) end
            return sub, layers
        end
        drawOnce(); drain(); drawOnce(); drain()

        -- Simulate long session: ask all 160 distinct entities via providers, twice
        local firstPass = {}
        for pass = 1, 2 do
            for i = 1, N_HAB do
                local id = habIds[i].id
                api.thing("object", id)
                if pass == 1 then drain() end
                local r = api.thing("object", id)
                assert(r and r.locationKind == "area", "habitat " .. id .. " did not settle")
                if pass == 1 then firstPass[id] = r.spots[1].x .. ":" .. r.spots[1].y
                else assert(firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y, "habitat answer drifted on pass 2") end
            end
            for i = 1, N_CLAIM do
                local id = claimIds[i].id
                api.thing("object", id)
                if pass == 1 then drain() end
                local r = api.thing("object", id)
                assert(r and r.locationKind == "spot", "claim " .. id .. " did not settle")
                if pass == 1 then firstPass[id] = r.spots[1].x .. ":" .. r.spots[1].y
                else assert(firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y, "claim answer drifted on pass 2") end
            end
        end

        -- Full GC: answer table bounded strictly by facts, geometry bounded strictly by the 1 drawn page
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.owners.provider == nil, "provider owner must never be created")
        assert(count(S.answers) == baseAnswers + N_HAB + N_CLAIM + 1,
            ("answer table not bounded by facts: got %d, expected %d"):format(count(S.answers), baseAnswers + N_HAB + N_CLAIM + 1))
        assert(count(S.projections) == 1 and S.projections["habitat:object:" .. drawnId .. ":" .. drawnMap] ~= nil,
            ("geometry cache not bounded by drawn pages: got %d projections"):format(count(S.projections)))

        -- Close the drawing reader -> geometry cache drops to 0, while all 160 provider answers stay instant and identical
        drawReader.close()
        collectgarbage("collect")
        collectgarbage("collect")
        assert(count(S.projections) == 0, "geometry cache must drop to 0 once nothing is drawn, got " .. count(S.projections))

        for i = 1, N_HAB do
            local id = habIds[i].id
            local r = api.thing("object", id)
            assert(r and r.locationKind == "area" and firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y,
                "post-GC habitat answer changed for " .. id)
        end
        for i = 1, N_CLAIM do
            local id = claimIds[i].id
            local r = api.thing("object", id)
            assert(r and r.locationKind == "spot" and firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y,
                "post-GC claim answer changed for " .. id)
        end
        assert(not next(S.jobs), "post-GC single-shot provider answers must queue zero jobs")
        assert(count(S.projections) == 0, "post-GC provider answers must not rebuild geometry")
    """)


if __name__ == "__main__":
    main()
