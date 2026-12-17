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
    print("Compendium provider evidence passed")


def gc_invariance():
    """Settled single-shot answers across nav.find, live_place, spotApproach, pages,
    and off-zone creature places must not regress to pending after a full GC."""
    lua, _ = setup(17, chunks=[])
    helper = Path(__file__).resolve().parents[1] / "src/mcp/live/place.lua"
    lua.execute("local a = {}\n" + helper.read_text(encoding="utf-8") + r"""
        local C = HarvestChecklist
        local S, FX, B, List, P = C.BookStore, C.BookIndex, C.Book, C.BookListModel, C.BookPlaces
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
        for i = 1, 200 do TICK(.05, true); if S.known() then break end end
        assert(S.known() and S.warmedMap ~= AWAY and S.warmedMap ~= AWAY2)

        -- 1) Off-zone creature with personal live evidence ONLY asked by providers (Store.places)
        local origLabel = C.NpcLabel
        C.NpcLabel = function(id, cl, raw)
            if id == 99101 then return "Offzone Guard" end
            if id == 99104 then return "Saved Guard" end
            return origLabel(id, cl, raw)
        end
        for _, id in ipairs({ 99101, 99104 }) do
            local npc = B.blank(id)
            npc.maps[AWAY] = 100
            S.book.npcs[id] = npc
            FX.project(npc)
            C.Places.Add(C.Facts(), {
                kind = "interaction", src = "npc", id = id, what = "merchant", map = AWAY, art = 2169,
                x = 300, y = 600, inst = C.Game.MapOrigin(AWAY), north = 60, west = 30, z = 10, ze = .1,
            }, 100, 1)
        end

        -- 2) Off-zone multi-window claimed object (Store.projections claim) on two maps, ONLY asked by providers/unowned pages
        local vaultClaim = {
            name = "Vault Box",
            windows = { guildBanker = true },
            offers = {}, takes = {},
            points = {
                [AWAY] = { { x = 200, y = 300 }, { x = 210, y = 305 } },
                [AWAY2] = { { x = 500, y = 500 }, { x = 520, y = 510 } },
            },
        }
        S.book.objects[99102] = B.blank(nil, 99102)
        C.Claims.cache.object[99102] = vaultClaim
        S.applyClaim("object", 99102, vaultClaim)

        -- 3) Off-zone multi-window claimed object ONLY asked via owned page / UI reader (separate entity!)
        local uiOnlyClaim = {
            name = "UI Only Chest",
            windows = {}, offers = {}, takes = {},
            points = { [AWAY] = { { x = 400, y = 400 }, { x = 410, y = 410 } } },
        }
        C.Claims.cache.object[99103] = uiOnlyClaim
        S.applyClaim("object", 99103, uiOnlyClaim)

        -- 4) Multi-map object for selectMaps/lastMap/bestLocation GC invariance:
        --    AWAY has multi-window claim (t=0, rank=2 once settled, rank=0 if GC'd);
        --    AWAY2 has single-point claim + personal sighting (t=100, rank=2 immediate).
        --    Once settled, AWAY2 wins (t=100 > t=0); if GC sweeps AWAY, AWAY flips to rank=0 and wrongly wins!
        local flipClaim = {
            name = "Flip Chest",
            windows = {}, offers = {}, takes = {},
            points = {
                [AWAY] = { { x = 100, y = 100 }, { x = 110, y = 110 } },
                [AWAY2] = { { x = 200, y = 200 } },
            },
        }
        local flipObj = B.blank(nil, 99105)
        flipObj.maps[AWAY2] = 100
        S.book.objects[99105] = flipObj
        C.Claims.cache.object[99105] = flipClaim
        S.applyClaim("object", 99105, flipClaim)

        local function settle()
            S.sliceEnd = math.huge
            for _ = 1, 100 do
                if not next(S.jobs) then break end
                S.solve()
            end
        end

        local pageOwner = {}
        local uiReader = S.mount()

        local function askOnce()
            local fNpc = nav.find({ kind = "npc", name = "Offzone Guard", any = true })
            local fObj = nav.find({ kind = "object", name = "Vault Box", any = true })
            local _, lpNpc = resolve("npc:99101")
            local _, lpObj = resolve("object:99102")
            local pUnowned = WC.Pages.Resolve("object:99102")
            local pOwned = WC.Pages.Resolve("object:99103", { owner = pageOwner })
            local e103 = S.entry("object", 99103)
            local e105 = S.entry("object", 99105)
            local uiSub = S.read(uiReader, P.subject, e103)
            local lastMap = S.lastMap(e105)
            local bestLoc = S.read(uiReader, S.bestLocation, e105)
            local pin = { npc = 99104, map = AWAY, x = 30, y = 60 }
            local surf, _, pt = nav.spotApproach(pin, true)
            return {
                findNpc = fNpc[1] and fNpc[1].locationKind or "none",
                findObj = fObj[1] and fObj[1].locationKind or "none",
                lpNpc = lpNpc and lpNpc.locationKind or "none",
                lpObj = lpObj and lpObj.locationKind or "none",
                pUnowned = pUnowned and pUnowned.placeSpot and pUnowned.placeSpot.locationKind or "pending",
                pOwned = pOwned and pOwned.placeSpot and pOwned.placeSpot.locationKind or "pending",
                uiSub = uiSub and (uiSub.pending and "pending" or uiSub.placed and "spot") or "none",
                lastMap = lastMap,
                bestMap = bestLoc and bestLoc.map or nil,
                spotApproach = (surf ~= false and pt ~= nil) and "ready" or "pending",
            }
        end

        -- Settle everything once
        for _ = 1, 10 do
            local r = askOnce()
            if r.findNpc == "spot" and r.findObj == "spot" and r.lpNpc == "spot" and r.lpObj == "spot"
                and r.pUnowned == "spot" and r.pOwned == "spot" and r.uiSub == "spot"
                and r.lastMap == AWAY2 and r.bestMap == AWAY2 and r.spotApproach == "ready" then break end
            settle()
        end
        local before = askOnce()
        assert(before.findNpc == "spot", "setup findNpc: " .. tostring(before.findNpc))
        assert(before.findObj == "spot", "setup findObj: " .. tostring(before.findObj))
        assert(before.lpNpc == "spot", "setup lpNpc: " .. tostring(before.lpNpc))
        assert(before.lpObj == "spot", "setup lpObj: " .. tostring(before.lpObj))
        assert(before.pUnowned == "spot", "setup pUnowned: " .. tostring(before.pUnowned))
        assert(before.pOwned == "spot", "setup pOwned: " .. tostring(before.pOwned))
        assert(before.uiSub == "spot", "setup uiSub: " .. tostring(before.uiSub))
        assert(before.lastMap == AWAY2, "setup lastMap: " .. tostring(before.lastMap))
        assert(before.bestMap == AWAY2, "setup bestMap: " .. tostring(before.bestMap))
        assert(before.spotApproach == "ready", "setup spotApproach: " .. tostring(before.spotApproach))

        -- Force full GC, then ask ONCE with zero settling
        collectgarbage("collect")
        collectgarbage("collect")
        local after = askOnce()
        for k, v in pairs(before) do
            assert(after[k] == v, "GC changed " .. k .. ": " .. tostring(v) .. " -> " .. tostring(after[k]))
        end

        -- Closing both UI/page owners of 99103 releases its exclusive weak projection (memory stays bounded)
        uiReader.close()
        WC.Kept("Core/Pages").providers.compendium.close(pageOwner)
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.projections["claim:object:99103:" .. AWAY] == nil,
            "closing UI/page readers must release their exclusive projection")
        WC.Use = use
    """)


if __name__ == "__main__":
    main()
