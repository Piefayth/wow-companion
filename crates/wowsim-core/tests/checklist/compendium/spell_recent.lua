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
function UnitName(u)
    if u=="focus" then return HIDDEN("Secret") end
    return "Wolf"
end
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
    local source = (k=="monster" or k=="talent") and k
    local ent = {place=P.spells(),filter=source and "all" or k,source=source or nil}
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
