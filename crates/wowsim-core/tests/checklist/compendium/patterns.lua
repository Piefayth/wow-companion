local c=HarvestChecklist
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
