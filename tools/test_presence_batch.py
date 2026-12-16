"""Verify the actual PC and in-game projections. Optional argv[1]: frozen audit control directory."""
from pathlib import Path
import json
import sys
from time import perf_counter
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import game
import item_availability
import luagame
from make_profession_spells import player_casts


def main():
    pack = Path(item_availability.PACK)
    lua = luagame.runtime()
    def run(p):
        lua.execute(p.read_text(encoding="utf-8-sig"))
    run(pack / "Items.lua")
    reader = lua.globals().WowCompanionItems
    assert reader.Availability(1) == (None, None, "Evidence not loaded")
    run(pack / "Availability.lua")
    rows, stamp = item_availability.read_status()
    for i, evidence in rows.items():
        facts, date, label, types = reader.Availability(int(i))
        assert {t.key: t.text for t in types.values()} == evidence
        assert date == stamp
        assert facts.split("\t") == [v for _, v in sorted(evidence.items())], i
        assert "observed:eglink-quest" not in evidence
        direct = {k for k in evidence if k.startswith("observed:")}
        assert label == ("Recorded in play" if direct - {"observed:ah"} else
                         "Seen at auction" if direct else "Game data only"), i
    assert len(rows) == reader.evidence.count("\n") - 1
    # Absence from the definition census does not erase a witnessed item.
    import os
    import subprocess
    proc = subprocess.run([game.companion(), "items", "--", "1000000"], capture_output=True, text=True, encoding="utf-8")
    assert proc.returncode == 0 and "1000000: definition unknown" in proc.stdout, proc.stderr
    assert reader.Availability(1_000_000)[2] == "Unconfirmed"
    reader.evidence = "\n1000000\tRecorded in play\tobserved:test=New observation\n"
    assert reader.Availability(1_000_000)[0] == "New observation"
    assert reader.Availability(int(next(iter(rows))))[2] == "Unconfirmed"
    with TemporaryDirectory() as tmp:
        p = Path(tmp) / "status"
        assert item_availability.availability(1, p)[1] == "not baked"
        for n in ("a", "b"):
            item_availability.publish({1: {"observed:test": n}}, "test / now", p)
            assert item_availability.availability(1, p)[0] == {"observed:test": n}
        # Rust bake-build rejects mismatched client build vs game export.
        (Path(tmp) / ".build.info").write_text(
            "Active!DEC:1|Product!STRING:0|Version!STRING:0\n0|wowf|1.60.1.71091\n1|wowf|1.60.1.71309\n1|wowt|1.60.1.99999\n"
        )
        cfg_dir = Path(tmp) / "wow-companion"
        cfg_dir.mkdir()
        addons_dir = (Path(tmp) / "_forever_" / "Interface" / "AddOns")
        addons_dir.mkdir(parents=True)
        (cfg_dir / "settings.toml").write_text(
            'schema_version = "1"\naddons = "%s"\n' % str(addons_dir).replace("\\", "\\\\"),
            encoding="utf-8",
        )
        export = cfg_dir / "character.txt"
        env = dict(os.environ, LOCALAPPDATA=tmp)
        export.write_text("client 1.60.1 build 71309")
        ok_bake = subprocess.run([game.companion(), "items", "bake-build"], env=env, capture_output=True, text=True)
        assert ok_bake.returncode == 0 and ok_bake.stdout.strip() == "1.60.1.71309", ok_bake.stderr
        export.write_text("client 1.60.1 build 99999")
        ok_build = subprocess.run([game.companion(), "items", "build"], env=env, capture_output=True, text=True)
        assert ok_build.returncode == 0 and ok_build.stdout.split()[0] == "1.60.1.71309", ok_build.stderr
        bad_bake = subprocess.run([game.companion(), "items", "bake-build"], env=env, capture_output=True, text=True)
        assert bad_bake.returncode != 0, "published with a mismatched game build"
        log = Path(tmp) / "log"
        head = "t  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1,PROJECT_ID,"
        cast = 't  SPELL_CAST_SUCCESS,Player-1,"Test",0,0,0,nil,0,0,'
        log.write_text("\n".join([cast+"1,x", head+"18", cast+"2,x", cast.replace("Player-", "Creature-")+"3,x",
                                  cast.replace("SUCCESS","FAILED")+"4,x",head+"1",cast+"5,x"])+"\n")
        assert player_casts([log]) == {2}
    run(pack.parent / "Compendium_Professions" / "Data.lua")
    recipes = lua.globals().CompendiumProfessions.Recipes
    witnessed = {s for s, row in recipes.items() if row[4]}
    print(f"{len(rows)} item projections agree; {len(witnessed)}/{sum(1 for _ in recipes.keys())} recipes witnessed")
    # Search is a different consumer from the item page. Compare it against the
    # independent PC evidence, including items absent from the drop/vendor indexes.
    for folder in ("Compendium_EGLink", "Compendium_DropTables", "WowCompanion_Items"):
        root = pack.parent / folder
        for line in (root / (folder + ".toc")).read_text(encoding="utf-8-sig").splitlines():
            if line.endswith(".lua"):
                run(root / line)
    for name in ("Sources", "Claims", "Find"):
        run(pack.parent / "Harvest_Checklist" / (name + ".lua"))
    build = lua.eval("""function()
        local c=HarvestChecklist
        return c.Find.Catalogue(c.Claims.ItemIds(), c.Sources.Professions().Recipes, c.Sources.ItemNames())
    end""")
    mem = lua.eval('function() collectgarbage();return collectgarbage("count") end')
    base = mem()
    t = perf_counter()
    ix = build()
    cold = perf_counter() - t
    kb = mem() - base
    live = lua.globals().WowCompanionItems
    direct = [int(i) for i, facts in rows.items() if any(k.startswith("observed:") for k in facts)]
    named = {i: v[0] for i in direct if (v := live.Get(i))}
    assert all(ix.entries[f"item:{i}"].texts[1].text == name for i, name in named.items())
    assert all(ix.entries[f"item:{i}"].texts[1].text == f"Item {i}" for i in direct if i not in named)
    print(f"search: {len(named)} witnessed names, {len(direct)-len(named)} without a packed name; "
          f"offline first build {cold*1000:.0f} ms, retained {kb:.0f} KiB")
    p = lua.globals().CompendiumProfessions
    assert 7994 in p.RecipePatterns[9957].values() and 274491 not in p.RecipePatterns[9957].values()
    assert 274491 in p.RecipePatterns[1294289].values()
    assert p.RecipeNotices[13240][2] and not p.RecipeNotices[3372]  # product buff, not a lesson
    assert p.RecipeNoticeSource.endswith("/24315281")
    # A fresh live lesson is usable before the next bake; neither a shipped pattern
    # nor a publisher statement on its own changes the gameplay default.
    from wowsim import compendium as window
    w, _ = window.setup(71309, plant=True, claims=True)
    w.execute("""local c,p=HarvestChecklist,CompendiumProfessions;local b=c.BookStore.book
        local s=987654;p.Recipes[s]={"Test",{},{}}
        local spellKnown=c.Game.SpellKnown
        c.Game.SpellKnown=function(id) return id==s end
        local model=c.BookRecipeModel
        local row=model.recipeRow(s)
        assert(row.mark and row.right=="you know this")
        assert(model.recipeAnswer(s).witness=="Known by a player")
        assert(model.learnItSection(s).rows[1].key=="learn:you")
        assert(c.BookItemModel.recipePeek(s).facts[2].text=="You know this")
        assert(model.recipeHowSections(s)[1].rows[1].note=="One of your characters knows it.")
        c.Game.SpellKnown=spellKnown
        p.RecipePatterns[s]={1};p.RecipeNotices[s]={"test date"}
        assert(not c.BookRecipeModel.recipeAnswer(s).witness and not next(c.BookRecipeModel.recipeAnswer(s).listedBy))
        c.Book.Add(b,{kind="trainer",npc=22,map=7,rows={{spell=s}}},1000,"test")
        assert(c.BookRecipeModel.recipeAnswer(s).witness=="Trainer offered" and c.BookRecipeModel.recipeAnswer(s).listedBy[22])
        c.Book.Add(b,{kind="recipes",rows={{spell=s}}},1001,"test")
        assert(c.BookRecipeModel.recipeAnswer(s).witness=="Known by a player")
        c.Game.Recipe=function()return nil end;assert(not c.BookRecipeModel.recipe(s))
        c.Game.Recipe=function()return {name="now loaded"} end;assert(c.BookRecipeModel.recipe(s).name=="now loaded")
    """)
    # An item page's Get it (player/research/presence-user-first-2026-12-08.md): loading says it is
    # checking, never "No known way"; an item nobody was seen with says so, in the design's words.
    w.execute(r"""local c=HarvestChecklist;local I=WowCompanionItems
        local function rows(id) local s=c.BookItemModel.getItSection(id,c.BookItemModel.itemWaySections(id));assert(s.label=="Get it");return s.rows end
        local function notes(id) local t={} for _,r in ipairs(rows(id)) do if r.note then t[#t+1]=r.note end end return table.concat(t,"|") end
        local function keys(id) local t={} for _,r in ipairs(rows(id)) do t[#t+1]=r.key end return table.concat(t,",") end
        c.Game.Recipe=function() return nil end;c.BookRecipeModel.recipes[987654]=nil -- the stub above's schematic has no reagents
        BOOKPAGE:Show()
        for _=1,400 do
            if c.Ready() then break end
            TICK(0.6)
        end
        assert(c.Ready(), "the journal is read")
        -- and other players' records applied, the book known (c.BookStore.known): their reader driven
        -- on between frames too (the stand-in's clock gives it one record a frame)
        for _=1,4000 do
            if c.BookStore.claimsReady() then break end
            TICK(0.6)
            for _=1,20 do c.BookStore.claimWork() end
        end
        assert(c.BookStore.claimsReady(), "the book is known")
        -- the evidence pack not loaded (once local records are ready): explicit absence, never spinning forever
        assert(notes(424242)=="No source recorded. The item evidence pack is unavailable.", notes(424242))
        I.baked="1.60.1.71309 / 2026-12-07 21:15"
        I.evidence="\n25\tRecorded by EG Link players\tobserved:eglink-use=Used by a player (EG Link, Forever 1.60.1.71139 dataset)"
            .."\n424243\tGame data only\tclient:recipe=Recipe in client data: 424299"
            .."\n424244\tGame data only\tclient:quest=Listed in quest 424245 reward data (not an observed offer)\n"
        -- the journal still read: packed per-item facts show immediately while pending local evidence stays explicit;
        -- items with no packed facts never emit a false definitive negative while local records are pending
        local ready=c.Ready;c.Ready=function() return false end
        local k159=keys(159)
        assert(k159:find("get:sell:npc:900",1,true) and k159:find("get:drop",1,true) and k159:find("get:local",1,true), k159)
        assert(notes(159)=="Reading your journal", notes(159))
        assert(notes(424242)=="Checking what is known…" and #rows(424242)==1, notes(424242))
        assert(select(1,c.BookRecipeModel.itemWayShort(424242))=="")
        assert(select(1,c.BookRecipeModel.itemWayShort(159))~="", "packed vendor answers itemWayShort before local journal finishes")
        c.Ready=ready
        -- no record at all
        assert(notes(424242)=="No known way to get one.|The game describes this item, but nobody has been seen with one, and nothing known drops, sells, rewards or makes it.", notes(424242))
        local short,slate=c.BookRecipeModel.itemWayShort(424242);assert(short=="no known source" and slate)
        CompendiumProfessions.Recipes[424299]={"Test",{424243,1},{}}
        CompendiumProfessions.RecipesMaking[424243]={424299}
        -- a recipe only listed, its product never seen
        assert(notes(424243):find("^No known way to get one%.|The game lists a .- recipe; nobody has been seen making it%.$"), notes(424243))
        -- A client listing alone cannot identify an available quest.
        c.Claims.cache.item[424244]={rewards={424245},loot={},vendors={},dropped={},skinned={}}
        local claim={items={{item=424244}},choices={},givers={},enders={}}
        c.Claims.cache.quest[424245]=claim
        assert(#c.BookRecipeModel.rewardQuests(424244)==0)
        claim.givers[1]=900
        local q;for _,r in ipairs(rows(424244)) do if r.key=="get:quest:424245" then q=r end end
        assert(q and q.unseen and q.dest and q.name:find("^Reward from "), keys(424244))
        assert(notes(424244)=="", notes(424244))
        -- seen only used by other players: where it comes from not known, said once
        assert(keys(25)=="get:note:1" and notes(25)=="Where it comes from: not known.", keys(25).." "..notes(25))
        -- other players' records of 159: its seller by name and zone, a door; drops a door to their list
        local k=keys(159)
        assert(k:find("get:sell:npc:900",1,true) and k:find("get:drop",1,true), k)
        for _,r in ipairs(rows(159)) do
            assert(r.note or r.dest, r.key)
            if r.key=="get:drop" then assert(r.dest.place.key=="getdrop:159" and r.name:find("^Drops from 2 creatures"), r.name) end
        end
        -- (an item's ways are made a slice at a time in the page's background: c.BookItemModel.itemWays)
        local function made(key,id)
            for _=1,4000 do
                if c.BookItemModel.itemWays(id) then break end
                TICK(0.6)
            end
            return c.BookListModel.sectionsOf(key)
        end
        assert(#made("getdrop:159",159)>0 and c.BookPlaces.thingName("getdrop:159"):find("Dropped by$"))
        -- the page: Get it first after the item, How we know last, no Availability evidence
        local labels={} for _,s in ipairs(c.BookItemModel.itemSections(159)) do labels[#labels+1]=s.label end
        local all=table.concat(labels,",")
        assert(not all:find("Availability evidence",1,true) and labels[#labels]=="How we know" and (labels[1]=="Get it" or labels[2]=="Get it"), all)
        -- How we know: plain sentences and when they were gathered
        local recs=made("known:25",25)[1]
        assert(recs.label=="Records" and recs.rows[1].note=="Other players used one (EG Link)." and recs.rows[2].note=="These facts were gathered on 7 Dec at 21:15.", recs.rows[1].note)
        -- a search's item row: its first way, short; only no known source in slate
        local it={item=159,name="x"};c.BookItemModel.itemHit(it);assert(it.right~="" and not it.unseen, it.right)
        it={item=424242,name="x"};c.BookItemModel.itemHit(it);assert(it.right=="no known source" and it.unseen)
        -- A past listing stays visible after an empty scan. Only a positive read dates it.
        local market=WC.Market
        WC.Market={LISTING=market.LISTING,Home=function() return "Alliance" end, Latest=function() return {items={}} end,
            Archived=market.Archived, HasItem=function(h,id) return h=="Alliance" and id==424242 end,
            Series=function() return {{taken=100000,low=25},{taken=200000,low=0}} end}
        assert(notes(424242)=="Seen at the auction house.")
        assert(c.BookRecipeModel.itemWayShort(424242)=="seen at the auction house")
        local how=made("known:424242",424242)[1].rows
        assert(how[1].key=="how:house:Alliance" and how[1].note=="Listed at the Alliance auction house on 2 Jan.")
        WC.Market=market
        assert(notes(424242):find("No known way",1,true))
        local loot=c.Sources.Loot
        c.Sources.Loot=function() return nil end
        c.journal.fold({kind="loot",src="object",id=3,window="open",items={[424242]=1}},100000)
        local ways=c.BookItemModel.itemWaySections(424242)
        assert(ways.personal[1].loot)
        local label,unseen=c.BookRecipeModel.itemWayShort(424242)
        assert(label=="found in objects" and not unseen,label)
        local itemWays=c.BookItemModel.itemWays
        c.BookItemModel.itemWays=function() return ways end
        assert(c.BookItemModel.howSections(424242)[1].rows[1].note:find("You looted one from"))
        c.BookItemModel.itemWays,c.Sources.Loot=itemWays,loot
    """)
    # Search joins names to evidence, including a past listing, a journal-only find
    # and a new listing without a buyout while the search is open.
    search, _ = window.setup(71309, chunks=[], claims=True)
    search.execute(r"""
        local c=HarvestChecklist
        local fx,store=c.BookIndex,c.BookStore
        local mk,query=WC.Market,{}
        WowCompanionItems.data="\n25\tWorn Shortsword\t\t\t0\n26\tJournal Trinket\t\t\t0\n27\tAuction Trinket\t\t\t0\n28\tArchived Trinket\t\t\t0\n"
        WowCompanionItems.evidence="\n"
        local scan={house="Alliance",taken=1000,items={}}
        mk.Home=function() return "Alliance" end
        local neutral
        mk.Latest=function(h) if h=="Neutral" then return neutral elseif h=="Alliance" then return scan end end
        mk.Archived=function(h) return h=="Neutral" and {[28]=999} or {} end
        mk.Items=function(h) return h=="Horde" and {25,29} or {} end
        mk.HasItem=function(h,id) return h=="Horde" and (id==25 or id==29) end
        local liveName,asked
        local load=c.Game.LoadItem
        c.Game.LoadItem=function(id) if id==29 then asked=true end return load(id) end
        c.Game.ItemName=function(id) if id==29 then return liveName end end
        local function settle()
            store.wake()
            for i=1,4000 do
                TICK(.05,true)
                if store.known() and fx.indexIdle() and not query.job then return end
            end
            error(c.LoadLog.jobError or "catalogue did not settle")
        end
        local function hit(name,id)
            for _,key in ipairs(fx.match(name).keys) do if key=="item:"..id then return true end end
        end
        c.Read()
        settle()
        assert(not c.Claims.ItemIds()[25] and not c.Claims.ItemIds()[26])
        c.journal.fold({kind="loot",src="object",id=3,window="open",items={[26]=1},map=MAP,x=100,y=200},1000)
        fx.search("Worn Shortsword",query)
        settle()
        assert(hit("Worn Shortsword",25) and query.hits["item:25"] and store.itemSeen(25))
        assert(asked and hit("Item 29",29))
        assert(hit("Archived Trinket",28) and store.itemSeen(28))
        local past=assert(PROVIDED.compendium.thing("item",28).sources[1])
        assert(past.type=="auction" and past.house=="Neutral" and past.at==999)
        liveName="Auction Buckler"
        WC.Send("ITEM_ARRIVED",{[29]=true})
        settle()
        assert(hit("Auction Buckler",29) and not hit("Item 29",29))
        assert(hit("Journal Trinket",26) and store.itemSeen(26))
        assert(c.BookRecipeModel.itemWayShort(26)=="found in objects")
        fx.search("Auction Trinket",query)
        settle()
        assert(not hit("Auction Trinket",27))
        neutral={house="Neutral",taken=1999,items={[27]="1,0,3"}}
        WC.Send("MARKET_SCAN",neutral)
        settle()
        assert(hit("Auction Trinket",27) and store.itemSeen(27))
        local row=assert(PROVIDED.compendium.thing("item",27).sources[1])
        assert(row.house=="Neutral" and row.at==1999)
        neutral=nil
        scan={house="Alliance",taken=2000,items={[27]="1,0,3"}}
        WC.Send("MARKET_SCAN",scan)
        settle()
        assert(hit("Auction Trinket",27) and query.hits["item:27"] and store.itemSeen(27))
        assert(c.BookRecipeModel.itemWayShort(27)=="seen at the auction house")
        scan={house="Alliance",taken=3000,items={}}
        WC.Send("MARKET_SCAN",scan)
        settle()
        assert(not hit("Auction Trinket",27) and not query.hits["item:27"])
        assert(hit("Worn Shortsword",25) and hit("Journal Trinket",26))
        scan={house="Alliance",taken=4000,items={[27]="1,0,3"}}
        WC.Send("MARKET_SCAN",scan)
        settle()
        c.journal.fold({kind="loot",src="object",id=3,window="open",items={[27]=1},map=MAP,x=100,y=200},4001)
        scan={house="Alliance",taken=5000,items={}}
        WC.Send("MARKET_SCAN",scan)
        settle()
        assert(hit("Auction Trinket",27) and c.BookRecipeModel.itemWayShort(27)=="found in objects")
    """)
    # Fresh Compendium instance: item ways & provenance use packed per-item facts immediately while
    # journal/global claims are unfinished, settle right after local item indexing without waiting on
    # global claimsDone, and use the same carried counts and recorded bank date as the panel.
    w_early, _ = window.setup(71309, plant=True, claims=True)
    for rel in (("WowCompanion", "Pages.lua"), ("Harvest_Checklist", "Provide.lua")):
        w_early.execute((pack.parent / rel[0] / rel[1]).read_text(encoding="utf-8-sig"))
    w_early.execute(r"""local c=HarvestChecklist;local I=WowCompanionItems;local fx=c.BookIndex
        I.baked="1.60.1.71309 / 2026-12-07 21:15"
        I.evidence="\n424244\tGame data only\tclient:quest=Listed in quest 424245 reward data (not an observed offer)\n"
        local owner = {}
        local function tick(n)
            for _=1,n do
                TICK(0.6)
            end
        end
        -- Before C.Ready(): item page resolves packed facts quickly, keeps waiting=true for local journal
        assert(not c.Ready())
        local p0 = WC.Pages.Resolve("item:159", { owner = owner })
        assert(p0 and p0.waiting, "frame 0 starts sliced itemWays job")
        c.BookStore.sliceEnd=math.huge
        WC.Step(c.BookStore.jobs["ways:159"],math.huge)
        assert(not c.Ready(), "journal still reading during early packed check")
        local p1 = WC.Pages.Resolve("item:159", { owner = owner })
        assert(p1 and p1.waiting, "local journal still pending must remain explicit")
        local hasVendor, hasLocalLoad = false, false
        for _,it in ipairs(p1.items) do if it.key == "get:sell:npc:900" then hasVendor = true end end
        for _,ln in ipairs(p1.lines) do if ln.loading and ln.loading.words == "Reading your journal" then hasLocalLoad = true end end
        assert(hasVendor and hasLocalLoad, "packed vendor shown immediately beside explicit journal loading")
        local k1 = WC.Pages.Resolve("known:159", { owner = owner })
        assert(k1 and k1.waiting and #k1.lines > 0, "known:159 shows records with explicit pending local evidence")
        -- The fold publishes even empty postings while global claims are paused.
        local origClaim = c.BookStore.claimWork
        c.BookStore.claimWork = function() return false end
        for _=1,400 do if c.Ready() then break end tick(1) end
        assert(c.Ready() and not c.BookStore.claimsReady())
        local p2 = WC.Pages.Resolve("item:159", { owner = owner })
        for _=1,30 do local w=c.BookItemModel.itemWays(159); if w and not w.localPending then break end tick(1) end
        local p3 = WC.Pages.Resolve("item:159", { owner = owner })
        assert(p3 and not p3.waiting, "item:159 settles without waiting for global claimsDone")
        local k3 = WC.Pages.Resolve("known:159", { owner = owner })
        assert(k3 and not k3.waiting, "known:159 settles without waiting for global claimsDone")
        local empty = WC.Pages.Resolve("item:424242", { owner = owner })
        for _=1,30 do local w=c.BookItemModel.itemWays(424242); if w and not w.localPending then break end tick(1) end
        local empty2 = WC.Pages.Resolve("item:424242", { owner = owner })
        assert(empty2 and not empty2.waiting, "item with no sources reaches definitive state without claimsDone")
        -- A place solve or item arrival cannot invalidate unrelated source rows.
        local runs, origBuild = 0, c.BookItemModel.itemWaySections
        c.BookItemModel.itemWaySections = function(...) runs = runs + 1 return origBuild(...) end
        c.BookStore.solves = (c.BookStore.solves or 0) + 50
        WC.Send("ITEM_ARRIVED",{[159]=true})
        c.BookItemModel.itemWays(424242); tick(2)
        assert(runs == 0, "unrelated global churn must not rebuild itemWays: " .. runs)
        c.BookItemModel.itemWaySections = origBuild
        -- Compendium tab settles on item:424242 without waiting for global claimsDone
        BOOKPAGE:Show()
        WowCompanionCompendium.BookUI.push(c.BookPlaces.thing("item:424242"))
        tick(10)
        assert(not c.BookStore.finding() and not WowCompanionCompendium.BookUI.waiting, "Compendium tab item page settles without claimsDone")
        c.BookStore.claimWork = origClaim
        -- The panel and Compendium use the same counts. Harvest supplies the recorded bank date.
        WC.Has = function(cap, method) return PROVIDED[cap] and PROVIDED[cap][method] ~= nil end
        WC.Use = function(cap) return PROVIDED[cap] or {} end
        C_Item.IsItemDataCachedByID = C_Item.IsItemDataCachedByID or function() return false end
        assert(WC.Has("compendium", "bankState"))
        local b = c.BookStore.book
        b.banked = { [HarvestCharacterDB.id] = NOW - 7200 }
        WC.LiveValue.bankAt = WC.Use("compendium").bankState().at
        local held = WC.LiveValue.Read({ kind = "bag_count", id = 101, label = "Bags" })
        local bank = WC.LiveValue.Read({ kind = "bank_count", id = 101, label = "Bank" })
        assert(held.value == "11", "bag_count uses the shared inventory reader split: " .. tostring(held.value))
        assert(bank.value == "3" and bank.rows and bank.rows[2].label == "Bank read" and bank.rows[2].value == "2 h ago", "bank_count uses the shared inventory reader + MK.bankState: " .. tostring(bank.value))
        local wornOnly = WC.LiveValue.Read({ kind = "bag_count", id = 104, label = "Equipped bag" })
        assert(wornOnly.value == "0", "bag_count excludes equipped bag slot 104: " .. tostring(wornOnly.value))
    """)
    # A recipe's page (the design's "Recipe pages", the player's picks of 2026-12-08): Learn it, Make it,
    # Makes, How we know last. Wolfshead Helm (10621): no trainer, no pattern, so "Who teaches it: not
    # known."; its materials each at the house's newest price and their total, "at least" while one is
    # missing; its rows' words the first way to learn it, never the witness phrases.
    w.execute(r"""local c=HarvestChecklist
        local s=10621
        local function sec(spell,label) for _,x in ipairs(c.BookRecipeModel.recipeSections(spell)) do if x.label==label then return x end end end
        local function notes(x) local t={} for _,r in ipairs(x.rows) do if r.note then t[#t+1]=r.note end end return table.concat(t,"|") end
        local labels={} for _,x in ipairs(c.BookRecipeModel.recipeSections(s)) do if not x.head then labels[#labels+1]=x.label end end
        assert(table.concat(labels,",")=="Learn it,Make it,Makes,How we know", table.concat(labels,","))
        -- the head block first, as the preview's: its run, its skill, the recipe by picture and name
        local head=c.BookRecipeModel.recipeSections(s)[1]
        assert(head.head and head.rows[1].name=="Wolfshead Helm" and head.right:find("^skill "), head.right)
        assert(notes(sec(s,"Learn it"))=="Who teaches it: not known.|No trainer has been seen offering it, and the game lists no pattern for it.", notes(sec(s,"Learn it")))
        assert(c.BookRecipeModel.learnShort(s)=="teacher not known" and c.BookRecipeModel.recipeRow(s).right=="teacher not known", c.BookRecipeModel.learnShort(s))
        -- the catalog's three mocks (player/research/profession-catalog-design-2026-12-08.md, 3): each
        -- in its run at its skill; the preview's head, its facts Makes then Learn, its materials
        for spell,want in pairs({[19058]={"Armor Kits",225},[19049]={"Leather Gauntlets",235},[10511]={"Mail Chestguards",185}}) do
            local p=c.BookItemModel.recipePeek(spell)
            assert(p.sub==("%s · skill %d"):format(want[1],want[2]), p.sub)
            local labels={} for _,x in ipairs(p.facts) do if x.label then labels[#labels+1]=x.label end end
            assert(table.concat(labels,",")=="Makes,Learn", spell..": "..table.concat(labels,","))
            assert(#p.materials>0 and p.materials[1].name and p.materials[1].count, spell..": no materials")
            assert(c.BookRecipeModel.recipeRow(spell).icon and c.BookRecipeModel.skillWords(spell)==tostring(want[2]))
        end
        local needs=c.BookItemModel.recipePeek(19049).materials
        assert(needs[1].count==8 and #needs==3, tostring(needs[1].count).." of "..#needs)
        -- Season of Discovery's copy: its own run, no skill recorded, nobody seen with it
        local sod=c.BookItemModel.recipePeek(439116)
        assert(sod.sub=="Season of Discovery · skill ?" and sod.presence=="Nobody has been seen making or teaching it.", sod.sub)
        assert(sod.facts[1].label=="Makes", tostring(sod.facts[1].label))
        local latest=WC.Market.Latest
        local listed={[4304]="10,5930,1",[8368]="2,2000,1",[8146]="8,4000,1",[8343]="4,7200,1",[8172]="2,2284,1",[8345]="43,1488211,4"}
        WC.Market.Latest=function(h) return {taken=(NOW or 0)-60,items=listed} end
        local held=WC.LiveValue.Held
        WC.LiveValue.Held=function() return {bags=0} end
        local mk=sec(s,"Make it")
        -- Only ten of eighteen hides are listed. A partial plan has no margin.
        assert(notes(mk)=="Estimated "..WC.Style.Money(21414).." · 8 short", notes(mk))
        assert(mk.rows[1].key=="item:4304" and mk.rows[1].right=="0/18   "..WC.Style.Money(5930).." · 8 short", mk.rows[1].right)
        local makes=sec(s,"Makes").rows[1]
        assert(makes.key=="item:8345" and makes.dest.place.key=="item:8345" and makes.right=="Last scan · 43 from "..WC.Style.Money(34609), makes.right)
        WC.LiveValue.Held=function(id) return {bags=id==4304 and 8 or 0} end
        mk=sec(s,"Make it")
        assert(mk.rows[#mk.rows].key=="make:margin" and notes(mk):find("projected cash margin",1,true), notes(mk))
        listed[8172]=nil
        mk=sec(s,"Make it")
        local cured;for _,r in ipairs(mk.rows) do if r.key=="item:8172" then cured=r end end
        assert(cured.right=="0/2   Unpriced · 2 short",cured.right)
        assert(notes(mk)=="Estimated "..WC.Style.Money(19130).." · 2 short",notes(mk))
        WC.LiveValue.Held=held
        WC.Market.Latest=latest
        -- How we know: plain sentences, a door from the page's last row
        local how=sec(s,"How we know").rows[1]
        assert(how.dest.place.key=="learnhow:"..s and c.BookPlaces.thingName(how.dest.place.key)=="Wolfshead Helm: how we know")
        local recs=c.BookListModel.sectionsOf(how.dest.place.key)[1]
        assert(recs.label=="Records" and #recs.rows>0)
        for _,r in ipairs(recs.rows) do assert(r.note and not r.note:find("^Cast by a player") and not r.note:find("^Trainer offered"), r.note) end
        -- a witnessed recipe's row: its first way to learn, never the phrases
        for spell in pairs(CompendiumProfessions.Recipes) do
            if CompendiumProfessions.RecipeTrainers[spell] then
                local right=c.BookRecipeModel.recipeRow(spell).right
                assert(not right:find("Cast by a player",1,true) and not right:find("Trainer offered",1,true) and not right:find("Known by a player",1,true), right)
            end
        end
    """)
    # Pattern: Centaur Hoofwarmers (274491), as other players' records hold it (the real data packs): two
    # sellers asking different prices, so the line that says why is not known; the recipe it teaches and
    # Blizzard's fix of learning from it, named and dated; the recipe's Learn it the pattern and its sellers.
    w2, _ = window.setup(71309, plant=True, packs=True)
    root = pack.parent / "WowCompanion_Items"
    for name in ("Items.lua", "Data.lua"):
        w2.execute((root / name).read_text(encoding="utf-8-sig"))
    w2.execute(r"""local c=HarvestChecklist
        BOOKPAGE:Show()
        for _=1,400 do
            if c.Ready() then break end
            TICK(0.6)
        end
        assert(c.Ready(), "the journal is read")
        -- and other players' records applied, the book known (c.BookStore.known): their reader driven
        -- on between frames too (the stand-in's clock gives it one record a frame)
        for _=1,4000 do
            if c.BookStore.claimsReady() then break end
            TICK(0.6)
            for _=1,20 do c.BookStore.claimWork() end
        end
        assert(c.BookStore.claimsReady(), "the book is known")
        local id,s=274491,1294289
        local get=c.BookItemModel.getItSection(id,c.BookItemModel.itemWaySections(id))
        local sellers,differ={},nil
        for _,r in ipairs(get.rows) do
            if r.key:find("^get:sell:npc:") then sellers[#sellers+1]=r.right end
            if r.key=="get:sell:differ" then differ=r.note end
        end
        assert(#sellers==2 and sellers[1]~=sellers[2] and sellers[1]:find("^%d+ ") and sellers[2]:find("^%d+ "), table.concat(sellers,"|"))
        assert(differ=="Why the two prices differ: not known.", tostring(differ))
        for _,r in ipairs(get.rows) do assert(not (r.right or ""):find("on sale",1,true), r.right) end
        -- An official notice is evidence of a fix, not a witnessed cast.
        local t=c.BookRecipeModel.teachesSection(id)
        assert(#t.rows==1 and t.rows[1].key=="teach:notice:"..s)
        c.journal.fold({kind="craft",spell=s},100000)
        t=c.BookRecipeModel.teachesSection(id)
        assert(t and t.label=="Teaches" and t.rows[1].key=="recipe:"..s, t and t.rows[1].key)
        assert(t.rows[#t.rows].note=="Blizzard fixed learning from this pattern on 23 Nov.", t.rows[#t.rows].note)
        local labels={} for _,x in ipairs(c.BookItemModel.itemSections(id)) do labels[#labels+1]=x.label end
        assert(table.concat(labels,","):find("Teaches",1,true), table.concat(labels,","))
        local learn=c.BookRecipeModel.recipeSections(s)[2]
        local keys,notes={},{}
        for _,r in ipairs(learn.rows) do keys[#keys+1]=r.key if r.note then notes[#notes+1]=r.note end end
        local k=table.concat(keys,",")
        assert(learn.label=="Learn it" and k:find("learn:pattern:"..id,1,true) and k:find("learn:sell:"..id..":253139",1,true)
            and k:find("learn:sell:"..id..":253140",1,true), k)
        assert(table.concat(notes,"|")=="Why the two prices differ: not known.|Blizzard fixed learning from this pattern on 23 Nov.", table.concat(notes,"|"))
        assert(c.BookRecipeModel.learnShort(s):find("^pattern, ") and c.BookRecipeModel.learnShort(s)~="pattern, seller not known", c.BookRecipeModel.learnShort(s))
        -- materials priced or said not known, the total said either way
        local mk=c.BookRecipeModel.recipeSections(s)[3]
        assert(mk.label=="Make it" and mk.rows[#mk.rows].note:find("short"), mk.rows[#mk.rows].note)
    """)
    print("recipe pages: Wolfshead Helm's teacher not known and material total; Centaur Hoofwarmers' two sellers")
    if len(sys.argv) > 1:
        d = Path(sys.argv[1])
        casts = {int(s) for s in json.loads((d/"casts.json").read_bytes())["hits"]}
        assert casts and all(recipes[s] and "Cast by a player" in (recipes[s][4] or "") for s in casts)
        uses = {i for p in d.glob("uses-*.json") for q in json.loads(p.read_bytes())["quests"].values()
                for i, v in q.items() if v["uses"] > 0}
        assert uses and all("observed:eglink-use" in rows[i] for i in uses)
        official = json.loads((d/"controls.json").read_bytes())["publisher_control_notes_day_spell_teacher_seenTeacher_default"]
        print(f"{len(casts)} historical casts, {len(uses)} historical uses retained; "
              f"{sum(v[1] in witnessed for v in official.values())}/{len(official)} publisher controls directly witnessed")


if __name__ == "__main__":
    main()
