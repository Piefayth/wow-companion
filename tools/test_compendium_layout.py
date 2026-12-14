"""The actual Compendium page, with changing details over shared, immutable list specs."""
from harness_compendium import setup


if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c, p, S = HarvestChecklist, BOOKPAGE, WC.Style
local u, rows, list, P = c.BookUI, c.BookList, c.BookListModel, c.BookPlaces
MOUSE = true
p:Show()
for i = 1, 150 do TICK(.6) end
u.shift:SetSize(968, 612)
u.preview:SetSize(600, 500)
u.scroll:SetHeight(500)
-- Push, pop, push again before the previous flight finishes. No measuring
-- viewport may be driven by a translated layer or a stale navigation entry.
local before=u.draws
local w,h=u.shift:GetWidth(),u.shift:GetHeight()
assert(not u.shift:GetScript("OnSizeChanged"))
for _,dir in ipairs({1,-1,1}) do
    u.slide(dir)
    assert(u.shift:GetAlpha()>=.65 and u.shift.ox*dir>0)
    WC.Motion.Step(.025)
end
for i=4,18 do
    WC.Motion.Step(1/120)
    local px=S.Pixel(u.shift)
    local expected=math.floor(24*(1-i/18)^3/px+.5)*px
    assert(math.abs(u.shift.ox-expected)<1e-6 and u.shift:GetAlpha()>=.65)
end
assert(u.draws==before and u.shift:GetWidth()==w and u.shift:GetHeight()==h)
assert(not u.motion:IsActive() and u.shift.ox==0 and u.shift:GetAlpha()==1)
u.slide(-1);u.body:Hide()
assert(not u.motion:IsActive() and u.shift.ox==0 and u.shift:GetAlpha()==1)
u.body:Show()
-- Home links by identity only. Changing the target must replace the preview
-- even though the selected shortcut keeps its position and key.
local function target(id)
    UNITGUIDS = {target="Creature-0-1-1-1-"..id.."-0000000001"}
    u:Draw()
    rows.layAll()
    for i, j in ipairs(u.stops) do
        if u.items[j].key == "home:target" then
            if MOUSE then rows.hover(i) else rows.choose(i) end
            return u.previewSubject
        end
    end
    error("missing target shortcut")
end
for _, mouse in ipairs({false, true}) do
    MOUSE = mouse
    local s = assert(target(4), "no Home target map")
    assert(s.e.npc == 4 and s.map == MAP and s.placed and u.mini:IsShown())
    assert(u.previewWhere and u.wordsMoved(MAP, 0, 0))
    local known = c.BookStore.known
    c.BookStore.known = function() return false end
    assert(not target(999999) and not u.mini:IsShown() and u.facts[1]:GetText()=="Finding location")
    c.BookStore.known = known
    assert(not target(999999) and not u.mini:IsShown() and u.facts[1]:GetText()=="Location unknown")
end
UNITGUIDS = nil
rows.hover(nil)
u:Draw()
-- A remote spell caster and its map must retain the creature and its evidence.
local store, originalMap = c.BookStore, c.Map
local flayer = {}
for k,v in pairs(store.book.npcs[4]) do flayer[k] = v end
flayer.npc, flayer.name, flayer.maps = 11737, "Stonelash Flayer", { [1451] = NOW }
store.book.npcs[11737] = flayer
flayer = assert(store.entry("npc",11737))
local habitat = { spots = { { x = 100, y = 100, r = 0 } }, areas = {} }
c.Facts().rev["11737:1451"] = {n=1}
store.places["11737:1451"] = habitat
local function showsHabitat(subject)
    return subject.e==flayer and subject.map==1451 and subject.placed.source=="range"
        and subject.placed.spots[1]==habitat.spots[1]
end
c.Map = function(id) return originalMap(id == 1451 and MAP or id) end
local casters = c.Spells.CastersOf
c.Spells.CastersOf = function(id)
    assert(id == 5416)
    return { { npc=11737, start=1, cast=1, aura=0 }, { npc=999999, start=1, cast=0, aura=0 } }
end
u.push(P.spell(5416))
rows.layAll()
local function hover(key)
    for i, j in ipairs(u.stops) do if u.items[j].key == key then rows.hover(i) return end end
    error(key)
end
hover("npc:11737")
assert(showsHabitat(u.previewSubject))
hover("npc:999999")
assert(not u.previewSubject and not u.mini:IsShown() and u.facts[1]:GetText()=="Location unknown")
c.Spells.CastersOf = casters
MOUSE = false
local worth = c.BookLootModel.killWorth
c.BookLootModel.killWorth = function() return 1788, {worth=1978}, 0, 762, 0 end
flayer.kills = 992
u.push(P.thing("npc:11737"))
assert(u.items[u.stops[1]].key=="zone:1451")
assert(showsHabitat(u.previewSubject))
assert(u.factSummary.layout and u.factSummary.layout.leads==1, "initial habitat must show the creature card")
assert(u.factSummary.items[1].label:GetText()=="Est. kill worth")
c.BookLootModel.killWorth = worth
MOUSE = true
for _, a in ipairs(u.more()) do if a[1]=="Map" then a[2]() break end end
assert(c.BookNav:Top().place.map == 1451 and showsHabitat(u.mapChosen))
u.pop()
u.openSubjectMap(MAP, { travel=true, map=MAP, placed=habitat, key="route", name="Flight" })
assert(u.mapChosen.travel and not c.BookGuide.label())
u.pop()
u.pop()
u.pop()
c.Map = originalMap
u.push(P.thing("npc:10162"))
assert(not u.mini:IsShown() and not u.previewSubject)
u.pop()
u.push(P.thing("quest:7461"))
assert(not u.mini:IsShown() and not u.previewSubject)
u.pop()
local loot = c.Sources.Loot
c.Sources.Loot = function() return {Haul=function() return {runs={}} end} end
u.push(P.list("haul"))
assert(not u.mini:IsShown() and not u.previewSubject and u.items[1].note=="Nothing yet this session.")
u.pop()
c.Sources.Loot = loot
local hasAtlas = WC.HasAtlas
WC.HasAtlas = function(name) return name==S.QUEST.ready end
assert(rows.rowLead({atlas=S.QUEST.log})==rows.rowLead({atlas=S.QUEST.ready}))
assert(rows.rowLead({atlas=S.QUEST.log})>S.PANEL_PAD)
WC.HasAtlas = hasAtlas
for _, mouse in ipairs({true,false}) do
    MOUSE = mouse
    u.preview:SetSize(244, 300)
    u.push(P.chart(101))
    local height = u.chart:GetHeight()
    for _, index in ipairs({1,2,3}) do
        c.BookNav:Top().read = index
        u.drawShown()
        assert(u.chart:GetHeight()==height and height>0)
        local bottom, count = height, 0
        for _, f in ipairs(u.facts) do
            if f:IsShown() then
                local y = -f.pts.TOPLEFT[2]
                assert(y>=bottom, f:GetText())
                bottom, count = y + f:GetStringHeight(), count + 1
            end
        end
        assert(bottom<=u.preview:GetHeight() and count==(mouse and 2 or 3), count)
    end
    u.pop()
end
MOUSE = true
u.preview:SetSize(600,500)
local door = WC.Row.Door{key="door", name="Zones", dest=WC.Row.Place(P.list("zones")), whyLines={"First", "Second"}}
local chart = WC.Row.Door{key="prices", name="Prices", item=101, dest=WC.Row.Place(P.chart(101)), whyLines={"Prices here"}}
local item = list.marketRow(101, {cheapest=42})
local shared = {key="shared", name="Repeated row name", cols={"1", "1 yd"}, source="caller",
                where=2, map=MAP, placed={}, dest=WC.Row.Place(P.thing("npc:4"))}
local specs = {door, chart, item, {heading="Sources", cols={"Count", P.WHERE}}, shared, shared}
local originals = {}
local function remember(t)
    local before = {}
    for k,v in pairs(t) do before[k]=v end
    originals[t]=before
end
remember(specs)
for _,spec in ipairs(specs) do remember(spec); if spec.cols then remember(spec.cols) end end
list.of = function() return {items=specs, count=#specs} end
local details = {{"Level","12"}}
c.BookEntityModel.thingFactRows = function() return details end
c.BookMarket.priceRows = function() return details end
u.push(P.thing("npc:3"))
local mapH, chartH = u.mini:GetHeight(), u.chart:GetHeight()
local function buttons(pool)
    local labels = {}
    for _, b in ipairs(pool) do
        if b:IsShown() then labels[#labels+1] = b.action.label end
    end
    return table.concat(labels, "|")
end
local head = buttons(u.header.buttons)
assert(head:find("Map") and not head:find("Guide"))
local function stable()
    assert(u.mini:GetHeight()>=u.baseMapH and u.chart:GetHeight()==chartH and mapH>0 and chartH>0)
    if u.mini:IsShown() and u.factSummary.layout then
        local free = u.preview:GetHeight()-4-S.PANEL_PAD-u.factSummary.layout.height
        assert(u.mini:GetHeight()==math.floor(math.min(u.mini:GetWidth()*2/3,free)))
    end
    assert(u.preview.pts.BOTTOMRIGHT[2]==S.PANEL_PAD+u.dock.height)
    assert(u.dock.frame:IsShown() and u.dock.frame:GetHeight()==u.dock.height)
    assert(buttons(u.header.buttons)==head)
end
local function resizeDetails()
    local before = u.factSummary:Measure(details, 500)
    details = #details==1 and {{"Level","12"},{"Type","Beast"},{"Reaction","Friendly"}} or {{"Level","12"}}
    assert(before~=u.factSummary:Measure(details, 500))
    u.drawShown()
    stable()
end
local function event(i, name)
    local b = assert(u.painted[i])
    b:GetScript(name)(b,"LeftButton")
    stable()
end
assert(u.mini:IsShown() and u.factSummary.box.stone:IsShown())
resizeDetails()
event(1,"OnEnter")
assert(not u.factSummary.box.stone:IsShown() and u.facts[2]:GetText()=="Second")
event(1,"OnLeave")
event(3,"OnClick")
assert(u.chart:IsShown() and buttons(u.dock.buttons):find("Open"))
resizeDetails()
event(2,"OnEnter")
assert(u.chart:IsShown() and buttons(u.dock.buttons)=="")
event(2,"OnLeave")
assert(u.chart:IsShown() and buttons(u.dock.buttons):find("Open"))
event(1,"OnEnter")
assert(u.mini:IsShown() and not u.chart:IsShown())
event(1,"OnLeave")
assert(u.items[3].name~="" and not u.items[3].resolve)
assert(u.items[5]~=u.items[6] and u.slots[5].group==u.slots[4].group and u.slots[6].columns)
local group, h = u.slots[5].group, u.slots[5].h
local far = S.COUNT_SAMPLE .. "-" .. S.YARD_SAMPLE
c.BookFormat.whereWords = function() return far end
assert(u.wordsMoved(MAP, 0, 0))
u.retext(MAP, 0, 0)
assert(u.painted[4].words==far and not u.wordsMoved(MAP, 0, 0))
rows.layRows()
assert(u.slots[5].group~=group and u.slots[5].group.w[2]==group.w[2] and u.slots[5].h==h)
for t,before in pairs(originals) do
    for k,v in pairs(t) do assert(before[k]==v, "wrote "..k) end
    for k,v in pairs(before) do assert(t[k]==v, "removed "..k) end
end
u.push(P.thing("recipe:16729"))
rows.choose(3)
assert(u.chart:IsShown() and u.factSummary.head.text:GetText()==P.thingName("item:101"):upper())
u.pop()
u.push(P.list("nearby"))
local room = u.header.trail.room
assert(room and room>0 and u.header.state:GetText()==tostring(#specs))
u.waiting=true
u.drawShown()
assert(u.header.state:GetText()=="" and room==u.header.trail.room)
MOUSE=false
c.BookRedraw()
assert(not u.dock.frame:IsShown() and u.preview.pts.BOTTOMRIGHT[2]==S.PANEL_PAD)
""")
    print("Stable map, chart, dock and trail through detail and input changes. Shared specs unchanged.")
