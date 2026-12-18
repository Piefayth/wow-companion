local c=HarvestChecklist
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
