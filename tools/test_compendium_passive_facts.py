"""Passive Compendium facts stay visible, unboxed, and unstriped, never behaving like buttons,
while commands live in Actions and under-map summaries use hierarchical Style.Summary."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n,S,M=c.BookUI,c.BookNav,WC.Style,c.BookM
p:Show();p:GetScript("OnShow")(p)
for i=1,150 do
    for _,f in ipairs(FRAMES) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f,.6) end end
    local due=TIMERS; TIMERS={}; for _,fn in ipairs(due) do fn() end
end
local function inRun(slot)
    for _,run in ipairs(u.runs or {}) do
        if slot.top>=run.top and slot.top+slot.h<=run.top+run.h then return true end
    end
    return false
end
MOUSE=true;u.push(c.BookPlaces.thing("npc:3"))
local facts={["cr:level"]=true,["cr:type"]=true,["cr:uclass"]=true,["cr:pvp"]=true}
local function hit() for _,b in ipairs(u.rowPool) do
    b.EnableMouse=function(self,on) self.accepts=on end
end end
hit(); u.paint()
local count,depth=0,n:Depth()
for _,b in ipairs(u.rowPool) do
    if b:IsShown() and b.item and facts[b.item.key] then
        count=count+1
        assert(b.item.kind=="fact",b.item.key)
        assert(not b.stop and b.accepts==false and not b.isLit and not b.chev:IsShown(),b.item.key)
        assert(not b.rule:IsShown() and not b.band:IsShown(),"passive fact must have no hairline or band: "..b.item.key)
        assert(b:GetHeight()==S.FACT.rowH,"passive fact must use compact Style.FACT.rowH: "..b.item.key)
        assert(b.base==S.LABEL,"key-value fact label must use Style.LABEL: "..b.item.key)
        local slot
        for _,s in ipairs(u.slots) do if u.items[s.item]==b.item then slot=s break end end
        assert(slot and not inRun(slot),"passive fact must not sit in a Style.Container run: "..b.item.key)
        b:GetScript("OnEnter")(b);assert(not u.hoverAt)
        b:GetScript("OnClick")(b,"LeftButton");assert(n:Depth()==depth)
    end
end
assert(count==4,count)
-- Replaced parts (Style.FactBlock and Style.FactGrid) are completely gone; under-map uses composed Style.Summary
assert(S.FactBlock == nil and S.FactGrid == nil and S.FACT_GRID == nil, "Style.FactBlock and Style.FactGrid must be completely removed")
assert(u.factBlock == nil and u.factsBlock == nil and u.factGrid == nil and u.factsGrid == nil and u.FACTS_ROOM == nil,
    "old fact renderers and obsolete FACTS_ROOM must be removed from BookTab/BookFind")
assert(u.factSummary and u.factSummary.box and u.factBox == nil and u.factRows == nil,
    "under-map must render via composed Style.Summary with its quiet Style.Container")
assert(u.factSummary.layout and u.factSummary.layout.hasHeading and u.factSummary.head and u.factSummary.head:IsShown(),
    "creature under-map summary must render its headed section (SUMMARY + thin vine)")
assert(u.factSummary.head.text:GetText() == "SUMMARY", "creature summary heading must be SUMMARY")
local shownLabels = {}
for _, f in ipairs(u.factSummary.items) do
    if f.label:IsShown() then shownLabels[f.label:GetText()] = f.value:IsShown() and f.value:GetText() or true end
end
assert(shownLabels.Away and not shownLabels.Where, "under-map distance must use Away, not Where")
assert(not shownLabels.Others, "under-map must omit Others: N places when player already placed the thing")
assert(not shownLabels.Level and not shownLabels.Type and not shownLabels.Class, "under-map must not repeat left-column facts")

-- Verify explicit model hierarchy across all 4 archetypes via M.thingFactRows
local function byLabel(rows)
    local out = {}
    for _, r in ipairs(rows) do
        local key = r[1] ~= "" and r[1] or r[2]
        out[key] = r
    end
    return out
end
local pmap, px, py = c.BookState.player()
local roamPlaced = { placeAt = { x = px, y = py, kind = "roams", near = 12 } }
local spotPlaced = { spots = { { x = px or 100, y = py or 100, r = 0 } } }
local oldKillWorth = M.killWorth
M.killWorth = function(npc)
    if npc == 50001 or npc == 50003 then return 4391, 1895, 215, 474 end
    return oldKillWorth(npc)
end
-- 1. Farmed hostile: Kill worth leads (20 pt) with Skinning/Coin sub, Away is secondary (16 pt) with Roams sub, Killed & Hostile are detail (13 pt), Others omitted
local farmed = { npc = 50001, reaction = 2, kills = 721, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {},
    claims = { windows = {}, offers = {}, takes = {}, points = { [pmap] = { { x = 100, y = 100 }, { x = 200, y = 200 } } } } }
local fRows = byLabel(M.thingFactRows({ e = farmed, map = pmap, placed = roamPlaced }, roamPlaced))
assert(fRows["Kill worth"] and fRows["Kill worth"].role == "lead", "farmed hostile must lead with Kill worth")
assert(fRows["Kill worth"].sub and fRows["Kill worth"].sub:find("Skinning", 1, true) and fRows["Kill worth"].sub:find("Coin", 1, true),
    "farmed hostile Kill worth must carry Skinning/Coin as subordinate sub")
assert(fRows["Away"] and fRows["Away"].role == "secondary" and fRows["Away"].sub == "Roams",
    "farmed hostile Away must be secondary with Roams sub")
assert(fRows["Killed"] and fRows["Killed"].role == "detail" and fRows["Hostile"] and fRows["Hostile"].role == "detail",
    "farmed hostile Killed and Hostile must be quiet details")
assert(not fRows["Others"] and not fRows["Skinning"], "Others must be omitted and Skinning must not be a peer tile")

-- 2. Vendor / trainer: Away leads, Friendly is quiet detail; hostile vendor elevates Reaction to secondary bad tone
local friendlyVendor = { npc = 50002, reaction = 5, kills = 0, maps = { [pmap] = 1 }, windows = { merchant = 1 }, offers = {}, handins = {} }
local vRows = byLabel(M.thingFactRows({ e = friendlyVendor, map = pmap, placed = spotPlaced }, spotPlaced))
assert(vRows["Away"] and vRows["Away"].role == "lead", "vendor must lead with Away")
assert(vRows["Friendly"] and vRows["Friendly"].role == "detail", "friendly vendor reaction must be quiet detail")
local hostileVendor = { npc = 50004, reaction = 2, kills = 0, maps = { [pmap] = 1 }, windows = { merchant = 1 }, offers = {}, handins = {} }
local hvRows = byLabel(M.thingFactRows({ e = hostileVendor, map = pmap, placed = spotPlaced }, spotPlaced))
assert(hvRows["Away"] and hvRows["Away"].role == "lead", "hostile vendor must lead with Away")
assert(hvRows["Reaction"] and hvRows["Reaction"].role == "secondary" and hvRows["Reaction"].tone == "bad",
    "hostile vendor Reaction must elevate to secondary with bad tone")

-- 3. Rare: Away leads even when Kill worth exists; Kill worth is secondary; unseen caveat is detail
local rareSeen = { npc = 50003, class = "rare", reaction = 2, kills = 3, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {} }
local rRows = byLabel(M.thingFactRows({ e = rareSeen, map = pmap, placed = roamPlaced }, roamPlaced))
assert(rRows["Away"] and rRows["Away"].role == "lead", "rare must lead with Away even when Kill worth is known")
assert(rRows["Kill worth"] and rRows["Kill worth"].role == "secondary" and rRows["Kill worth"].sub:find("Skinning", 1, true),
    "rare Kill worth must be secondary with subordinate Skinning")
assert(rRows["Killed"] and rRows["Killed"].role == "detail" and rRows["Hostile"] and rRows["Hostile"].role == "detail",
    "rare Killed and Hostile must be details")
local rareUnseen = { npc = 50005, class = "rareelite", unseen = true, reaction = 2, kills = 0, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {} }
local ruRows = byLabel(M.thingFactRows({ e = rareUnseen, map = pmap, placed = spotPlaced }, spotPlaced))
assert(ruRows["Away"] and ruRows["Away"].role == "lead", "unseen rare must lead with Away")
assert(ruRows["Others only"] and ruRows["Others only"].role == "detail", "unseen rare must keep Others only caveat as detail")

-- 4. Object: Away leads, Opened is detail
local obj = { object = 60001, opened = 14, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {} }
local oRows = byLabel(M.thingFactRows({ e = obj, map = pmap, placed = spotPlaced }, spotPlaced))
assert(oRows["Away"] and oRows["Away"].role == "lead", "object must lead with Away")
assert(oRows["Opened"] and oRows["Opened"].role == "detail", "object Opened count must be detail")
M.killWorth = oldKillWorth

-- Verify composed Style.Summary: headed container, edge-to-edge rails, shared baselines across 20/16/13, responsiveness, and maxH trimming
local sm = S.Summary(u.preview)
local wideCreature = {
    heading = "Summary",
    { "Kill worth", STYLE_MONEY(4391), role = "lead", sub = "Skinning " .. STYLE_MONEY(1895) },
    { "Away", "12 yd", role = "secondary", sub = "Roams" },
    { "Killed", "721", role = "detail" },
    { "", "Hostile", role = "detail" },
}
local wideH = sm:Measure(wideCreature, 605)
local wideEnd = sm:Set(wideCreature, 2, -100, 605)
assert(sm.layout.beside and sm.layout.hasHeading and sm.layout.leads == 1 and sm.layout.secondary == 1 and sm.layout.details == 2,
    "wide farmed hostile must lay headed container with lead beside secondary over detail strip")
assert(wideEnd == -100 - wideH, "Measure and Set heights must match")
assert(sm.box and sm.box.stone:IsShown() and sm.head and sm.head:IsShown() and sm.head.text:GetText() == "SUMMARY",
    "composed Summary must show its Style.Container and SUMMARY heading")
assert(S.SUMMARY.ruleAlpha == S.CONTAINER_LINE, "tier divider must use visible Style.CONTAINER_LINE bronze alpha")
-- Check font tiers, full-width edge alignment (left rail & right rail), and shared baselines
local leadItem, secItem, detailItems = nil, nil, {}
for _, f in ipairs(sm.items) do
    if f.label:IsShown() then
        if f.role == "lead" then leadItem = f
        elseif f.role == "secondary" then secItem = f
        elseif f.role == "detail" then detailItems[#detailItems + 1] = f end
    end
end
assert(leadItem and leadItem.value.font == S.FONT.title and leadItem.sub:IsShown() and leadItem.sub.font == S.FONT.caption,
    "lead must render value in title font (20) and sub in caption font (13)")
assert(secItem and secItem.value.font == S.FONT.row and secItem.sub:IsShown() and secItem.sub.font == S.FONT.caption,
    "secondary must render value in row font (16) and sub in caption font (13)")
assert(#detailItems == 2, "detail strip must render Killed and Hostile")
local leftRail, rightRail = 2 + S.SUMMARY.padX, 2 + 605 - S.SUMMARY.padX
assert(leadItem.label.pts.TOPLEFT[1] == leftRail and leadItem.value.pts.TOPLEFT[1] == leftRail,
    "lead must align flush to the container left rail")
assert(secItem.label.pts.TOPRIGHT and secItem.label.pts.TOPRIGHT[1] == rightRail
    and secItem.value.pts.TOPRIGHT and secItem.value.pts.TOPRIGHT[1] == rightRail,
    "secondary beside lead must anchor flush to the container right rail")
assert(leadItem.label.pts.TOPLEFT[2] == secItem.label.pts.TOPRIGHT[2],
    "lead and secondary labels must share the same y")
assert(math.abs((leadItem.value.pts.TOPLEFT[2] - secItem.value.pts.TOPRIGHT[2]) - S.SUMMARY.leadDrop) < 1e-6,
    "16 pt secondary value must sit leadDrop below 20 pt lead value so baselines align")
assert(leadItem.sub.pts.TOPLEFT[2] == secItem.sub.pts.TOPRIGHT[2],
    "lead and secondary subordinate lines must share the same baseline")
assert(detailItems[1].label.pts.TOPLEFT and detailItems[1].label.pts.TOPLEFT[1] == leftRail,
    "first detail item must anchor flush to left rail")
assert(detailItems[2].label.pts.TOPRIGHT and detailItems[2].label.pts.TOPRIGHT[1] == rightRail,
    "last detail item on single line must anchor flush to right rail")
-- Narrow pane where lead would exceed Style.SPLIT (55%) stacks lead above full-width key-value secondary
sm:Set(wideCreature, 2, -100, 200)
assert(not sm.layout.beside, "narrow pane must stack lead above secondary when lead exceeds Style.SPLIT")
local narrowSec
for _, f in ipairs(sm.items) do
    if f.label:IsShown() and f.role == "secondary" then narrowSec = f end
end
assert(narrowSec and narrowSec.label.pts.TOPLEFT[1] == 2 + S.SUMMARY.padX
    and narrowSec.value.pts.TOPRIGHT and narrowSec.value.pts.TOPRIGHT[1] == 2 + 200 - S.SUMMARY.padX,
    "stacked secondary row must span left rail to right rail")
-- Tight maxH sheds details first while preserving lead (and keeps beside if lead+sec fit!)
local tightRows = {
    heading = "Summary",
    { "Kill worth", STYLE_MONEY(4391), role = "lead", sub = "Skinning " .. STYLE_MONEY(1895) },
    { "Away", "12 yd", role = "secondary", sub = "Roams" },
    { "Killed", "721", role = "detail" },
    { "", "Hostile", role = "detail" },
}
sm:Set(tightRows, 2, -100, 605, 85)
assert(sm.layout and sm.layout.height <= 85, "Summary must obey maxH")
local keptLead, keptDetail = false, false
for _, f in ipairs(sm.items) do
    if f.label:IsShown() then
        if f.role == "lead" then keptLead = true end
        if f.role == "detail" then keptDetail = true end
    end
end
assert(keptLead and not keptDetail, "tight maxH must trim details before lead")
-- Home zone facts: no duplicate heading (Silithus + previewRule sit above), quiet container, Walked bar over full-width key-value rows
sm:Set({ { "Walked", "8%", 0.08 }, { "Things", "69", role = "secondary" }, { "Nearest", "0 yd", role = "secondary" }, { "To do", "23", role = "secondary" } }, 2, -100, 352)
assert(sm.layout.bars == 1 and sm.layout.secondary == 3 and not sm.layout.beside and not sm.layout.hasHeading,
    "Home zone facts must lay Walked bar over 3 stacked key-value rows inside container with no duplicate heading")
assert(sm.box.stone:IsShown() and (not sm.head or not sm.head:IsShown()), "Home zone facts must show container and hide heading")
-- Market price facts: headed PRICES, Cheapest lead left beside Usual/Leaves right when wide, stacked when narrow
local mkt = M.market.priceRows({ cheapest = 1900, up = 10, usualLo = 1985, usualHi = 5100, perDay = 4, read = time() - 2500, house = "Horde" })
assert(mkt.heading == "Prices", "Market priceRows must declare Prices heading")
sm:Set(mkt, 2, -100, 605)
assert(sm.layout.leads == 1 and sm.layout.secondary == 2 and sm.layout.details == 1 and sm.layout.beside and sm.layout.hasHeading,
    "Market price facts must place headed Cheapest lead beside Usual and Leaves on wide pane")
local mktRead
for _, f in ipairs(sm.items) do
    if f.label:IsShown() and f.role == "detail" then mktRead = f end
end
assert(mktRead and mktRead.label.pts.TOPLEFT[1] == leftRail and mktRead.value.pts.TOPRIGHT and mktRead.value.pts.TOPRIGHT[1] == rightRail,
    "single-item Market Read detail must align label left and value right across container rails")
sm:Set(mkt, 2, -100, 224)
assert(not sm.layout.beside, "Market price facts must stack cleanly on narrow pane")
sm:Hide()
assert(not sm.box.stone:IsShown() and (not sm.head or not sm.head:IsShown()), "Summary:Hide must hide container and heading")

-- Map grows into reclaimed space within its natural 3:2 proportion (no obsolete FACTS_ROOM cap)
u.shift:SetSize(968, 480)
u.lay()
assert(u.mapMax == math.floor(u.mini:GetWidth() * 2 / 3), "mapMax must reflect the map art's natural 3:2 ceiling")

-- Actions section holds Target and mark (in a container), separate from unboxed Creature facts (controller + mouse parity)
MOUSE=false; u.push(c.BookPlaces.thing("npc:4")); u.layAll(); u.paint()
local secOf, head = {}, nil
for _,it in ipairs(u.items) do
    if it.heading then head=it.heading
    elseif it.key then secOf[it.key]=head end
end
assert(secOf.target=="Actions" and secOf["cr:level"]=="Creature","Target and mark must be in Actions, Level in Creature")
for i,id in ipairs(u.stops) do
    local it=u.items[id]; assert(not facts[it.key] and (it.secure or it.act or it.go),it.key)
end
local tgtSlot
for _,s in ipairs(u.slots) do if u.items[s.item].key=="target" then tgtSlot=s break end end
assert(tgtSlot and inRun(tgtSlot),"Target and mark command must sit in an actionable Style.Container run")
-- In combat, Target and mark remains a command inside its container (dimmed), never turning into a passive fact
local oldCombat=WC.InCombat
WC.InCombat=function() return true end
c.BookRedraw(); u.layAll(); u.paint()
local combatTgtSlot
for _,s in ipairs(u.slots) do if u.items[s.item].key=="target" then combatTgtSlot=s break end end
assert(combatTgtSlot and not combatTgtSlot.stop and inRun(combatTgtSlot),"combat-disabled command stays in its container")
WC.InCombat=oldCombat
c.BookRedraw()

assert(not u.rowAction({go=n:Top().place}))
-- Controller and mouse parity: the same stops and fact/action separation apply in both modes.
local padStops={}
for i,id in ipairs(u.stops) do padStops[i]=u.items[id].key end
MOUSE=true; c.BookRedraw(); u.layAll(); u.paint()
assert(#u.stops==#padStops,"stop count must match across controller and mouse")
for i,id in ipairs(u.stops) do assert(u.items[id].key==padStops[i],"stop order must match across modes") end
-- Quest and item thing pages keep passive facts unboxed and use the note icon on How we know.
u.push(c.BookPlaces.thing("quest:777")); u.layAll(); u.paint()
for _,s in ipairs(u.slots) do
    local it=u.items[s.item]
    if it.key=="cq:side" then assert(it.kind=="fact" and not inRun(s),"quest passive fact must be unboxed")
    elseif it.key=="cq:next" then assert(inRun(s),"quest chain door must be in a container")
    elseif it.key=="how" then assert(it.icon and it.icon:find("INV_Misc_Note_01",1,true),"quest How we know must use note icon") end
end
GameTooltip.SetSpellByID=function(self,id) self.spell=id end
MOUSE=true;u.push(c.BookPlaces.thing("npc:900"))
for j,s in ipairs(u.slots) do
    local it=u.items[s.item]
    if it.link and not (it.go or it.act or it.secure) then
        u.setScroll(s.top);hit();u.paint()
        local b; for _,r in ipairs(u.rowPool) do if r:IsShown() and r.item==it then b=r end end
        assert(b and not b.stop and b.accepts and not b.isLit and not inRun(s))
        b:GetScript("OnEnter")(b); assert(u.tipRow==b and not u.hoverAt and GameTooltip.spell==it.link.spell)
        local depth=n:Depth()
        b:GetScript("OnClick")(b,"LeftButton"); assert(n:Depth()==depth)
        b:GetScript("OnLeave")(b);assert(not u.tipRow)
        return
    end
end
error("expected a trainer lesson with a tooltip but no destination")
""")
    print("Passive facts unboxed/unstriped, Actions separate from Creature, hierarchical Style.Summary under map (Style.FactGrid/FactBlock removed), all 4 archetypes verified.")
