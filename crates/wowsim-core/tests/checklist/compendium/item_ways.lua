local c=HarvestChecklist;local I=WowCompanionItems
        local function rows(id) local s=c.BookItemModel.getItSection(id,c.BookItemModel.itemWaySections(id));assert(s.label=="Get it");return s.rows end
        local function notes(id) local t={} for _,r in ipairs(rows(id)) do if r.note then t[#t+1]=r.note end end return table.concat(t,"|") end
        local function keys(id) local t={} for _,r in ipairs(rows(id)) do t[#t+1]=r.key end return table.concat(t,",") end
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
