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
