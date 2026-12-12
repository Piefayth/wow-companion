"""The actual Compendium page, with changing details over shared, immutable list specs."""
from harness_compendium import setup


if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c, p, S = HarvestChecklist, BOOKPAGE, WC.Style
local u, rows, list, P = c.BookUI, c.BookList, c.BookListModel, c.BookPlaces
MOUSE = true
p:Show()
p.scripts.OnShow(p)
for i = 1, 150 do TICK(.6) end
u.shift:SetSize(968, 612)
u.preview:SetSize(600, 500)
u.scroll:SetHeight(500)
local door = WC.Row.Door{key="door", name="Zones", go=P.list("zones"), whyLines={"First", "Second"}}
local chart = WC.Row.Door{key="prices", name="Prices", item=101, go=P.chart(101), whyLines={"Prices here"}}
local item = list.marketRow(101, {cheapest=42})
local shared = {key="shared", name="Repeated row name", cols={"1", "1 yd"}, source="caller",
                where=2, map=MAP, placed={}, go=P.thing("npc:4")}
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
    assert(u.mini:GetHeight()==mapH and u.chart:GetHeight()==chartH and mapH>0 and chartH>0)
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
