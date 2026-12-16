"""Exercise Compendium spell pages, the session observer and the native item action offline."""
from pathlib import Path

import work_budget
from wowsim.compendium import setup


def _run_spells_phase(addon_root: Path):
    lua, _ = setup(17, plant=True, claims=True, addon_root=addon_root)
    addon = addon_root / "Harvest_Checklist"
    lua.execute("""
        C = HarvestChecklist
        UI, P, FX, H = WowCompanionCompendium.BookUI, C.BookPlaces, C.BookIndex, C.SpellRecent
        MOUSE = true
        function GameTooltip:SetSpellByID(id) self.spell=id end
        BOOKPAGE:Show()
        UI.shift:SetSize(968,612)
        WowCompanionCompendium.BookPreview.frame():SetSize(600,500)
        WowCompanionCompendium.BookList.scrollFrame():SetHeight(500)
        for i=1,10000 do
            TICK(.6)
            if FX.built and C.BookStore.known() then break end
        end
        assert(FX.built)
        function find(rows,key)
            for _,r in ipairs(rows) do if r.key == key then return r end end
        end
        local recent = C.BookSpellModel.list({place=P.spells(),filter="recent"})
        assert(recent.count==0 and not recent.waiting and recent.items[2].note)
        function recentEffects()
            local session = assert(find(C.BookListModel.homeItems({}).items,"home:session"))
            return assert(find(C.BookListModel.of({place=session.dest.place}).items,"session:recent"))
        end
        local tile = recentEffects()
        assert(tile.dest.place.set=="spells" and tile.dest.place.filter=="recent" and tile.right=="0")
        function UnitCanAttack(_,u)
            if u=="focus" then return HIDDEN(true) end
            return u=="target" or u=="nameplate1"
        end
        function UnitGUID(u)
            if u=="focus" then return HIDDEN("Creature-0-0-0-0-77-0") end
            return "Creature-0-0-0-0-4-0"
        end
        function UnitName(u) return u=="focus" and HIDDEN("Secret") or "Wolf" end
        listener = WC.KeptFrame("HarvestChecklist/SpellRecent")
        function send(...) listener:GetScript("OnEvent")(listener,...) end
        send("UNIT_SPELLCAST_START","target","guid",133)
        local t = H.Recent()[1].time
        CLOCK = CLOCK + 500
        send("UNIT_SPELLCAST_SUCCEEDED","nameplate1",nil,133)
        assert(H.size==1 and H.Recent()[1].time>t and H.Recent()[1].name=="Wolf")
        send("UNIT_SPELLCAST_SUCCEEDED","player",nil,134)
        send("UNIT_AURA","player",{addedAuras={{spellId=12,isHelpful=true}}})
        assert(H.size==1 and #LEAKS==0)
        C_UnitAuras = {GetAuraDataByIndex=function(u,i,f)
            if i==1 and f=="HELPFUL" then return {spellId=120,sourceUnit=u} end
        end}
        send("UNIT_AURA","target",{isFullUpdate=true})
        send("UNIT_AURA","player",{addedAuras={{spellId=11083,isHarmful=true,sourceUnit="target"}}})
        send("UNIT_SPELLCAST_CHANNEL_START","target",nil,901)
        local a=H.RecentOfCreature(4)
        assert(#a==4 and a[1].kind=="cast" and a[2].kind=="debuff" and a[3].kind=="buff")
        assert(H.RecentCastersOf(11083)[1].npc==4)
        a[2].npc=88
        assert(H.Recent()[2].npc==4 and #LEAKS==0)
        for k,n in pairs({recent=4,all=4,monster=4,aura=2,spell=2,talent=0}) do
            local source = (k=="monster" or k=="talent") and k\n            local ent = {place=P.spells(),filter=source and "all" or k,source=source or nil}
            local result = C.BookListModel.of(ent)
            while result.waiting do TICK(.6) result=C.BookListModel.of(ent) end
            assert(result.count==n)
        end
        local empty = {place=P.spells(), filter="all", find="DNT"}
        local result = C.BookListModel.of(empty)
        while result.waiting do TICK(.6) result=C.BookListModel.of(empty) end
        local first = WC.Row.Slots(result.items)
        assert(#first==2 and first[2].note=="No matching spells. Change the filter or search.")
        assert(result.count==0 and C.BookListModel.of(empty).count==0)
        oldListener=listener:GetScript("OnEvent")
    """)
    lua.execute((addon / "SpellRecent.lua").read_bytes())
    pack = addon_root / "Compendium_Spells"
    for name in (pack / "Compendium_Spells.toc").read_text().splitlines():
        if name.endswith(".lua"):
            lua.execute((pack / name).read_bytes(), name=name)
    work_budget.install_clock(lua)
    lua.execute("""
        assert(listener == WC.KeptFrame("HarvestChecklist/SpellRecent"))
        assert(oldListener ~= listener:GetScript("OnEvent") and H.size==4)
        CompendiumSpells.mine = {schema=1,byNpc={[4]={[133]={1,2,3}}},bySpell={[133]={{4,6}}}}
        local tile=recentEffects()
        assert(tile.right=="4" and #C.BookSpellModel.catalogue().rows==0)
        WC.SLICE=3
        local peak, total, frames = 0, 0, 0
        function measured(label,fn)
            local w0 = WORK_INSTRUCTIONS()
            fn()
            local w = WORK_INSTRUCTIONS() - w0
            peak = math.max(peak, w)
            total = total + w
            frames = frames + 1
        end
        function frame() TICK(1/60,true) end
        function settle(what)
            for i=1,2000 do
                measured(what,frame)
                if not UI.model.waiting and not FX.job then return end
            end
            error("never settled " .. what)
        end
        measured("recent",function() UI.push(tile.dest.place) end)
        assert(UI.model.chip=="recent" and UI.model.count==4)
        measured("open",function() UI.setFilter("all") end)
        settle("All")
        local total = 31176
        local extras = {}
        for _,v in ipairs(H.Recent()) do
            if not C.Spells.Get(v.spell) then
                total = total + 1
                extras[v.spell] = v.kind=="cast" and "spell" or "aura"
            end
        end
        local clientTotal = total
        total = #C.BookSpellModel.catalogue().extra
        for id in pairs(CompendiumSpells.shipped.spells) do
            if FX.spellSeen(id) then total=total+1 end
        end
        assert(UI.model.chip=="all" and UI.model.count==total, UI.model.count)
        assert(not find(UI.model.items,"spell:68") and find(UI.model.items,"spell:133"))
        local all=UI.model.items
        assert(#all==total+1 and all[1].kind=="field" and not all[2].entries)
        for i=3,#all do
            local a,b=all[i-1],all[i]
            local x,y=C.Find.Lower(a.name),C.Find.Lower(b.name)
            assert(x<y or x==y and a.spell<b.spell)
        end
        local chips=UI.model.chips
        assert(#chips==5 and chips[1].name=="Recent 4")
        for _,chip in ipairs(chips) do
            local k=chip.key
            measured(k,function() UI.setFilter(k) end)
            settle(k)
            local n=0
            if k=="recent" then n=4
            elseif k=="client" then
                n=clientTotal
                assert(find(UI.model.items,"spell:68") and find(UI.model.items,"spell:9743"))
            else
                for _,r in ipairs(C.BookSpellModel.catalogue().rows) do
                    local live=H.evidence[r.id]
                    if FX.spellSeen(r.id) and (k=="all" or bit.band(bit.bor(r.kinds,live and live.kinds or 0),C.Spells.Kinds[k])~=0) then n=n+1 end
                end
                for _,kind in pairs(extras) do if k=="all" or k==kind then n=n+1 end end
            end
            assert(UI.model.count==n and UI.model.chip==k,k.." "..tostring(UI.model.count))
        end
        UI.setFilter("all")
        local search=WowCompanionCompendium.BookList.painted()[1]
        search:GetScript("OnClick")(search,"LeftButton")
        local box=UI.editor.box
        for _,q in ipairs({"DNT","Test"}) do
            measured(q,function() box:SetText(q) box:GetScript("OnTextChanged")(box) end)
            settle(q)
            assert(UI.model.count==0 and WowCompanionCompendium.BookList.items()[2].note=="No matching spells. Change the filter or search.")
            assert(not WowCompanionCompendium.BookMap.isShown())
        end
        for _,q in ipairs({"f","fire","Fireball"}) do
            measured(q,function() box:SetText(q) box:GetScript("OnTextChanged")(box) end)
        end
        settle("Fireball")
        assert(UI.model.count>0 and UI.model.count<31176 and find(UI.model.items,"spell:133") and not FX.asked())
        box:GetScript("OnEnterPressed")(box)
        UI.editor.clear()
        assert(UI.model.items==all)
        UI.setFilter("recent")
        send("UNIT_SPELLCAST_SUCCEEDED","target",nil,120)
        TICK(.6,true)
        assert(UI.model.items[2].dest.place.key=="spell:120" and UI.model.items[2].right:find("cast"))
        UI.pop()
        for _,query in ipairs({"Fireball","f"}) do
            measured("Home "..query,function() FX.search(query) WowCompanionCompendium.BookRedraw() end)
            settle("Home "..query)
            assert(FX.query==query and FX.n>0)
            if query=="Fireball" then assert(find(UI.model.items,"spell:133")) end
        end
        FX.search("")
        SPELL_WORK = { peak_frame = peak, total_work = total, frames = frames }
    """)
    metrics = {k: int(v) for k, v in lua.globals().SPELL_WORK.items()}
    return lua, metrics


def main():
    lua, metrics = _run_spells_phase(work_budget.ROOT / "addon")
    work_budget.compare_to_base(
        "compendium_spells",
        ["addon"],
        lambda root: _run_spells_phase(root / "addon")[1],
        head=metrics,
        key_files=[Path(__file__), Path(work_budget.TOOLS) / "wowsim" / "compendium.py"],
    )
    # HIDDEN enables a leak tracer on every frame method for the remainder of the world.
    lua.execute("""
        local n=H.size
        send("UNIT_SPELLCAST_START",HIDDEN("target"),nil,134)
        send("UNIT_SPELLCAST_SUCCEEDED","focus",nil,134)
        send("UNIT_SPELLCAST_CHANNEL_START","target",nil,HIDDEN(134))
        send("UNIT_AURA","player",HIDDEN({addedAuras={{spellId=1,isHarmful=true}}}))
        send("UNIT_AURA","target",{addedAuras={HIDDEN(2),{spellId=HIDDEN(2),isHelpful=true}}})
        send("UNIT_AURA","target",HIDDEN(2))
        C_UnitAuras.GetAuraDataByIndex=function() return HIDDEN(1) end
        send("UNIT_AURA","nameplate1",{isFullUpdate=true})
        assert(n==H.size and #LEAKS==0)
        send("UNIT_SPELLCAST_START","target",HIDDEN("cast"),133)
        assert(H.Recent()[1].spell==133 and n==H.size)
        send("UNIT_AURA","focus",{addedAuras={{spellId=777,isHelpful=true,sourceUnit="focus"}}})
        assert(H.Recent()[1].spell==777 and not H.Recent()[1].npc and not H.Recent()[1].name)
        C_Spell.GetSpellInfo=function(id)
            if id==133 then return {name="Live Fireball", iconID=33,castTime=2500,minRange=5,maxRange=30} end
        end
        C_Spell.GetSpellDescription=function(id) if id==133 then return "Burns a target" end end
        C_Spell.GetSpellPowerCost=function() return {{cost=20,name="Mana"}} end
        C_Spell.GetSchoolString=function() return "Fire" end
        C_TooltipInfo.GetSpellByID=function() return {lines={{leftText="Live Fireball"},{leftText="Spell tooltip"}}} end
        UI.push(P.thing("npc:4"))
        assert(find(UI.model.items,"head:spells"))
        local row=assert(find(UI.model.items,"spell:133"))
        assert(row.right:find("2 casts") and row.right:find("3 auras") and row.right:find("Recent"))
        send("UNIT_SPELLCAST_START","target",nil,999997)
        TICK(.6,true)
        assert(find(UI.model.items,"spell:999997"))
        WowCompanionCompendium.BookList.layAll()
        local items = WowCompanionCompendium.BookList.items()
        for i,j in ipairs(WowCompanionCompendium.BookList.stops()) do
            if items[j].key=="spell:133" then
                WowCompanionCompendium.BookList.hover(i)
                assert(WowCompanionCompendium.BookPreview.recordTip().left[1]:GetText()=="Live Fireball")
                UI.cross.Plain(items[j])
                break
            end
        end
        assert(WowCompanionCompendium.BookNav:Top().place.key=="spell:133")
        local tip=assert(find(UI.model.items,"spell:tip")).tip
        assert(tip.icon==33 and tip[1].left=="Live Fireball")
        local words={}
        for _,r in ipairs(tip) do words[r.left]=r.right or true end
        assert(not words.Cast and not words.Cost and not words.Range)
        assert(words["Spell tooltip"] and #tip==2)
        C_TooltipInfo.GetSpellByID=function() end
        local entry = WowCompanionCompendium.BookNav:Top()
        local data = WC.KeptFrame("WowCompanionCompendium/SpellData")
        data:GetScript("OnEvent")(data,"SPELL_DATA_LOAD_RESULT",133,true)
        TICK(.6,true)
        assert(WowCompanionCompendium.BookNav:Top()==entry)
        local refreshed = find(UI.model.items,"spell:tip").tip
        assert(refreshed[#refreshed].left=="Burns a target")
        assert(C.BookSpellModel.tip(133)[#C.BookSpellModel.tip(133)].left=="Burns a target")
        for _,l in ipairs(C.BookSpellModel.tip(11083)) do assert(l.right~="Instant") end
        local page=assert(WC.Pages.Resolve("spell:133"))
        assert(not WC.Pages.Parse("spell:bad"))
        assert(page.title=="Live Fireball" and page.tip and page.tip.lines.icon==33)
        assert(find(page.items,"npc:4").dest.place.key=="npc:4")
        local browse=assert(WC.Pages.Resolve("compendium:spells"))
        assert(browse.waiting)
        for i=1,2000 do
            frame()
            browse=WC.Pages.Resolve("compendium:spells")
            if not browse.waiting then break end
        end
        assert(not browse.waiting and find(C.BookSpellModel.list({place=P.spells()}).items,"spell:999997"))
        assert(#browse.items==FX.SHOWN+1 and browse.items[FX.SHOWN+1].action.fn and browse.items[FX.SHOWN].dest.place.key:match("^spell:"))
        local function section(id,name)
            for _,s in ipairs(C.BookListModel.sectionsOf("spell:"..id)) do if s.label==name then return s.rows end end
        end
        assert(not section(11083,"Talents")[1].right:find("Tree"))
        assert(section(901,"Taught by")[1].dest)
        -- Only a recorded player cast unlocks this recipe. It says nothing about who learned it.
        CompendiumSpells.mine.playerCasts={[19049]="2026-12-03"}
        assert(section(19049,"Recipes")[1].dest.place.key=="recipe:19049")
        assert(not FX.knownBy(19049) and not C.BookRecipeModel.recipeRow(19049).mark)
        assert(C.BookRecipeModel.recipeHowSections(19049)[1].rows[1].note:find("combat log.*3 Dec"))
        local item,spell
        for i,ids in pairs(CompendiumSpells.shipped.items) do
            if not CompendiumProfessions.Recipes[ids[1]] then item,spell=i,ids[1] break end
        end
        assert(not C.BookStore.itemSeen(item) and not find(section(spell,"Items") or {},"item:"..item))
        send("UNIT_SPELLCAST_SUCCEEDED","target",nil,spell)
        assert(find(C.BookListModel.of({place=P.thing("item:"..item)}).items,"spell:"..spell))
        C_Spell.GetSpellInfo=function() return HIDDEN({name="forbidden",castTime=2,iconID=2}) end
        C_TooltipInfo.GetSpellByID=function() return {lines={HIDDEN(1),{leftText=HIDDEN("bad")}}} end
        assert(C.BookSpellModel.tip(133)[1].left=="Fireball" and #LEAKS==0)
        local tried, fight={},false
        InCombatLockdown=function() return fight end
        C_Item.IsDressableItemByID=function(id) return id==101 end
        DressUpItemLink=function(link) tried[#tried+1]=link end
        local function button()
            for _,b in ipairs(UI.header.buttons) do
                if b:IsShown() and b.action.label=="Try on" then return b end
            end
        end
        UI.push(P.thing("item:101"))
        local b=assert(button())
        function b:SetEnabled(on) self.enabled=on end
        function b:IsEnabled() return self.enabled end
        assert(b.action.noCombat and b:GetParent()==BOOKPAGE.host.head)
        b:GetScript("OnClick")(b,"LeftButton")
        assert(tried[1]=="item:101")
        MOUSE=false
        WowCompanionCompendium.BookRedraw()
        local run
        for _,a in ipairs(BOOKPAGE.pad.menu()) do if a[1]=="Try on" then run=a[2] end end
        assert(run)()
        assert(#tried==2)
        fight=true
        run()
        MOUSE=true
        WowCompanionCompendium.BookRedraw()
        assert(not button():IsEnabled())
        b:GetScript("OnClick")(b,"LeftButton")
        assert(#tried==2)
        fight=false
        for _,id in ipairs({159,102}) do UI.push(P.thing("item:"..id)) assert(not button()) end
        C_Item.IsDressableItemByID=function() return HIDDEN(true) end
        UI.push(P.thing("item:101"))
        assert(not button() and #LEAKS==0)
        for id=1,H.limit+1 do send("UNIT_SPELLCAST_START","target",nil,id) end
        assert(#H.Recent()==H.limit and H.Recent()[H.limit].spell==2)
        assert(FX.spellSeen(1) and FX.spellSeen(68), "eviction erased spell evidence")
        assert(H.RecentCastersOf(1)[1]==nil and #LEAKS==0)
        assert(find(C.BookSpellModel.ofCreature(4),"spell:1").right:find("This session"))
        assert(find(WC.Pages.Resolve("spell:1").items,"npc:4"))
        -- Post-combat, target-change, nameplate and updatedAuraInstanceIDs scans
        local aurasByUnit = {
            player = { HARMFUL = { { spellId = 5416, isHarmful = true, sourceUnit = "target" } } },
            target = { HELPFUL = { { spellId = 8001, isHelpful = true, sourceUnit = "target" } } },
            nameplate1 = { HELPFUL = { { spellId = 8002, isHelpful = true, sourceUnit = "nameplate1" } } },
        }
        C_UnitAuras.GetAuraDataByIndex = function(u, i, f)
            return aurasByUnit[u] and aurasByUnit[u][f] and aurasByUnit[u][f][i] or nil
        end
        C_UnitAuras.GetAuraDataByAuraInstanceID = function(u, inst)
            if u == "player" and inst == 42 then return { spellId = 5417, isHarmful = true, sourceUnit = "target" } end
            return HIDDEN(1)
        end
        send("NAME_PLATE_UNIT_ADDED", "nameplate1")
        assert(H.Recent()[1].spell == 8002 and H.Recent()[1].kind == "buff")
        send("PLAYER_TARGET_CHANGED")
        assert(H.Recent()[1].spell == 8001 and H.Recent()[1].kind == "buff")
        send("UNIT_AURA", "player", { updatedAuraInstanceIDs = { HIDDEN(99), 42 } })
        assert(H.Recent()[1].spell == 5417 and H.Recent()[1].kind == "debuff" and #LEAKS == 0)
        send("PLAYER_REGEN_ENABLED")
        local seen5416 = false
        for _, v in ipairs(H.Recent()) do if v.spell == 5416 and v.kind == "debuff" then seen5416 = true end end
        assert(seen5416)
        send("NAME_PLATE_UNIT_REMOVED", "nameplate1")
        assert(H.plates["nameplate1"] == nil)
        print("Spell history, secrets, links, preview, provider and native mouse/pad actions passed.")
    """)


if __name__ == "__main__":
    main()
