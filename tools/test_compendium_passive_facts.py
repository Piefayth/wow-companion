"""Passive Compendium facts stay visible, unboxed, and unstriped, never behaving like buttons,
while commands live in Actions and under-map summaries use hierarchical Style.Summary."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n,S,R,PV,M=WowCompanionCompendium.BookUI,WowCompanionCompendium.BookNav,WC.Style,WowCompanionCompendium.BookList,WowCompanionCompendium.BookPreview,WowCompanionCompendium.BookMap
p:Show()
for i=1,150 do
    TICK(0.6)
end
local function inRun(slot)
    for _,run in ipairs(R.runs() or {}) do
        if slot.top>=run.top and slot.top+slot.h<=run.top+run.h then return true end
    end
    return false
end
R.scrollFrame():SetHeight(500)
MOUSE=true;u.push(c.BookPlaces.thing("npc:3"))
local facts={["cr:level"]=true,["cr:type"]=true,["cr:uclass"]=true,["cr:pvp"]=true}
local function hit() for _,b in ipairs(R.pool()) do
    b.EnableMouse=function(self,on) self.accepts=on end
end end
hit(); WowCompanionCompendium.BookList.paint()
local count,depth=0,n:Depth()
for _,b in ipairs(R.pool()) do
    if b:IsShown() and b.entry and facts[b.entry.key] then
        count=count+1
        assert(b.entry.kind=="fact",b.entry.key)
        assert(not b.stop and b.accepts==false and not b.isLit and not b.chev:IsShown(),b.entry.key)
        assert(not b.rule:IsShown() and not b.band:IsShown(),"passive fact must have no hairline or band: "..b.entry.key)
        assert(b:GetHeight()==S.FACT.rowH,"passive fact must use compact Style.FACT.rowH: "..b.entry.key)
        assert(b.base==S.LABEL,"key-value fact label must use Style.LABEL: "..b.entry.key)
        local slot
        for _,s in ipairs(R.slots()) do if R.items()[s.item]==b.entry then slot=s break end end
        assert(slot and not inRun(slot),"passive fact must not sit in a Style.Container run: "..b.entry.key)
        b:GetScript("OnEnter")(b);assert(not R.hoverAt())
        b:GetScript("OnClick")(b,"LeftButton");assert(n:Depth()==depth)
    end
end
assert(count==4,count)
-- Replaced parts (Style.FactBlock and Style.FactGrid) are completely gone; under-map uses composed Style.Summary
assert(S.FactBlock == nil and S.FactGrid == nil and S.FACT_GRID == nil, "Style.FactBlock and Style.FactGrid must be completely removed")
assert(u.factBlock == nil and u.factsBlock == nil and u.factGrid == nil and u.factsGrid == nil and u.FACTS_ROOM == nil,
    "old fact renderers and obsolete FACTS_ROOM must be removed from BookTab")
assert(PV.factSummary() and PV.factSummary().box and u.factBox == nil and u.factRows == nil,
    "under-map must render via composed Style.Summary with its quiet Style.Container")
assert(PV.factSummary().layout and not PV.factSummary().layout.hasHeading and (not PV.factSummary().head or not PV.factSummary().head:IsShown()),
    "creature under-map summary must not render an empty SUMMARY meta-heading")
local shownLabels = {}
for _, f in ipairs(PV.factSummary().items) do
    if f.label:IsShown() then shownLabels[f.label:GetText()] = f.value:IsShown() and f.value:GetText() or true end
end
assert(shownLabels.Away and not shownLabels.Where, "under-map distance must use Away, not Where")
assert(not shownLabels.Others, "under-map must omit Others: N places when player already placed the thing")
assert(not shownLabels.Level and not shownLabels.Type and not shownLabels.Class, "under-map must not repeat left-column facts")

-- Verify explicit model hierarchy across all 4 archetypes via c.BookEntityModel.thingFactRows
local function byLabel(rows)
    local out = {}
    for _, r in ipairs(rows) do
        local key = r[1] ~= "" and r[1] or r[2]
        out[key] = r
    end
    return out
end
local pmap, px, py = c.BookFormat.player()
local roamPlaced = { placeAt = { x = px, y = py, kind = "roams", near = 12 } }
local areaPlaced = { placeAt = { x = px, y = py, kind = "area", near = 13, far = 109 } }
local insidePlaced = { placeAt = { x = px, y = py, kind = "area", near = 0, far = 109 } }
local spotPlaced = { spots = { { x = px or 100, y = py or 100, r = 0 } } }
local oldKillWorth = c.BookLootModel.killWorth
c.BookLootModel.killWorth = function(npc)
    if npc == 50001 or npc == 50003 then return 4391, { { label = "Skinning", worth = 1895, missing = 0, times = 328 } }, 215, 474, 0 end
    return oldKillWorth(npc)
end
-- 1. Farmed hostile: Kill worth leads (20 pt) with sample size, Away is secondary (16 pt) with crisp distance + sub, Killed & Reaction are detail (13 pt), Others omitted, no SUMMARY heading
local farmed = { npc = 50001, reaction = 2, kills = 721, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {},
    claims = { windows = {}, offers = {}, takes = {}, points = { [pmap] = { { x = 100, y = 100 }, { x = 200, y = 200 } } } } }
local fList = c.BookEntityModel.thingFactRows({ e = farmed, map = pmap, placed = roamPlaced }, roamPlaced)
assert(fList.heading == nil, "creature c.BookEntityModel.thingFactRows must not set an empty SUMMARY heading")
local fRows = byLabel(fList)
assert(fRows["Est. kill worth"] and fRows["Est. kill worth"].role == "lead", "farmed hostile must lead with Kill worth")
assert(fRows["Est. kill worth"].sub=="474 resolved" and fRows["Incl. Skinning"].role=="detail" and fRows["Mean coin"].role=="detail")
assert(fRows["Incl. Skinning"].sub=="328 gathers")
assert(fRows["Away"] and fRows["Away"].role == "secondary" and fRows["Away"][2] == "12 yd" and fRows["Away"].sub == "Roams",
    "farmed hostile Away must be secondary with Roams sub")
assert(fRows["Killed"] and fRows["Killed"].role == "detail" and fRows["Reaction"] and fRows["Reaction"][2] == "Hostile" and fRows["Reaction"].role == "detail",
    "farmed hostile Killed and Reaction must be quiet details")
assert(not fRows["Others"] and not fRows["Skinning"], "Others must be omitted and Skinning must not be a peer tile")
-- Area distance formats crisply as nearest value with range as quiet sub (never "13-109 yd")
local aRows = byLabel(c.BookEntityModel.thingFactRows({ e = farmed, map = pmap, placed = areaPlaced }, areaPlaced))
assert(aRows["Away"] and aRows["Away"][2] == "13 yd" and aRows["Away"].sub == "to 109 yd",
    "area Away must lead with crisp nearest distance '13 yd' and quiet sub 'to 109 yd'")
local inRows = byLabel(c.BookEntityModel.thingFactRows({ e = farmed, map = pmap, placed = insidePlaced }, insidePlaced))
assert(inRows["Away"] and inRows["Away"][2] == "0 yd" and inRows["Away"].sub == "within 109 yd",
    "inside-area Away must show '0 yd' with quiet sub 'within 109 yd'")

-- 2. Vendor / trainer: Away leads, Reaction Friendly is quiet detail; hostile vendor elevates Reaction to secondary bad tone
local friendlyVendor = { npc = 50002, reaction = 5, kills = 0, maps = { [pmap] = 1 }, windows = { merchant = 1 }, offers = {}, handins = {} }
local vRows = byLabel(c.BookEntityModel.thingFactRows({ e = friendlyVendor, map = pmap, placed = spotPlaced }, spotPlaced))
assert(vRows["Away"] and vRows["Away"].role == "lead", "vendor must lead with Away")
assert(vRows["Reaction"] and vRows["Reaction"][2] == "Friendly" and vRows["Reaction"].role == "detail", "friendly vendor reaction must be quiet detail")
local hostileVendor = { npc = 50004, reaction = 2, kills = 0, maps = { [pmap] = 1 }, windows = { merchant = 1 }, offers = {}, handins = {} }
local hvRows = byLabel(c.BookEntityModel.thingFactRows({ e = hostileVendor, map = pmap, placed = spotPlaced }, spotPlaced))
assert(hvRows["Away"] and hvRows["Away"].role == "lead", "hostile vendor must lead with Away")
assert(hvRows["Reaction"] and hvRows["Reaction"].role == "secondary" and hvRows["Reaction"].tone == "bad",
    "hostile vendor Reaction must elevate to secondary with bad tone")

-- 3. Rare: Away leads even when Kill worth exists; Kill worth is secondary; unseen caveat is detail
local rareSeen = { npc = 50003, class = "rare", reaction = 2, kills = 3, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {} }
local rRows = byLabel(c.BookEntityModel.thingFactRows({ e = rareSeen, map = pmap, placed = roamPlaced }, roamPlaced))
assert(rRows["Away"] and rRows["Away"].role == "lead", "rare must lead with Away even when Kill worth is known")
assert(rRows["Est. kill worth"] and rRows["Est. kill worth"].role == "secondary" and rRows["Est. kill worth"].sub=="474 resolved",
    "rare Kill worth must be secondary with corpse sample")
assert(rRows["Killed"] and rRows["Killed"].role == "detail" and rRows["Reaction"] and rRows["Reaction"][2] == "Hostile" and rRows["Reaction"].role == "detail",
    "rare Killed and Reaction must be details")
local rareUnseen = { npc = 50005, class = "rareelite", unseen = true, reaction = 2, kills = 0, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {} }
local ruRows = byLabel(c.BookEntityModel.thingFactRows({ e = rareUnseen, map = pmap, placed = spotPlaced }, spotPlaced))
assert(ruRows["Away"] and ruRows["Away"].role == "lead", "unseen rare must lead with Away")
assert(ruRows["Others only"] and ruRows["Others only"].role == "detail", "unseen rare must keep Others only caveat as detail")

-- 4. Object: Away leads, Opened is detail
local obj = { object = 60001, opened = 14, maps = { [pmap] = 1 }, windows = {}, offers = {}, handins = {} }
local oRows = byLabel(c.BookEntityModel.thingFactRows({ e = obj, map = pmap, placed = spotPlaced }, spotPlaced))
assert(oRows["Away"] and oRows["Away"].role == "lead", "object must lead with Away")
assert(oRows["Opened"] and oRows["Opened"].role == "detail", "object Opened count must be detail")
c.BookLootModel.killWorth = oldKillWorth

-- Verify Style.Money inline mode removes tabular column spacers while keeping the exact "00" zero-coin rule
local function stripCoins(s)
    return (s:gsub("|TInterface\\MoneyFrame\\UI%-(%a)%a*Icon[^|]*|t", function(k) return k:lower() end))
end
assert(STYLE_MONEY(4306):find("Interface\\Common\\spacer", 1, true), "default tabular Style.Money must keep lone-figure spacer for price columns")
assert(STYLE_MONEY(4195):find("Interface\\Common\\spacer", 1, true), "default tabular Style.Money must keep tabular '1' spacer for price columns")
assert(not STYLE_MONEY(4306, true):find("Interface\\Common\\spacer", 1, true), "inline Style.Money must omit tabular spacers on lone copper (43s 6c)")
assert(not STYLE_MONEY(4195, true):find("Interface\\Common\\spacer", 1, true), "inline Style.Money must omit tabular '1' spacers (41s 95c)")
assert(stripCoins(STYLE_MONEY(4306, true)) == "43s 6c", "inline 4306 must format as 43s 6c")
assert(stripCoins(STYLE_MONEY(4195, true)) == "41s 95c", "inline 4195 must format as 41s 95c")
assert(stripCoins(STYLE_MONEY(900, true)) == "9s 00c", "inline 900 must keep 00c")
assert(stripCoins(STYLE_MONEY(60010, true)) == "6g 00s 10c", "inline 60010 must keep 00s")
assert(stripCoins(STYLE_MONEY(10000, true)) == "1g 00s 00c", "inline 10000 must keep 00s 00c")
assert(stripCoins(STYLE_MONEY(48, true)) == "48c" and stripCoins(STYLE_MONEY(0, true)) == "0c", "inline copper-only must stay plain")

-- Verify composed Style.Summary: content-sized horizontal groups, strict label-to-value proximity,
-- fixed group gaps, exact shared baselines, responsive fallbacks, and maxH trimming
assert(S.SUMMARY.rightShare == nil and S.SUMMARY.splitGap == nil, "obsolete fixed-share split metrics must be removed")
local sm = S.Summary(PV.frame())
-- Use the real Away contract at the exact strip boundary and one pixel below it.
do
    local rows = c.BookEntityModel.thingFactRows({e=hostileVendor, map=pmap, pending=true})
    local away = rows[1]
    assert(away[2] == "…" and away.hasSubSlot and away.sample and fRows.Away.hasSubSlot and oRows.Away.hasSubSlot)
    rows[3] = oRows.Opened
    sm:Set(rows, 0, 0, 605)
    local w = 2 * S.SUMMARY.padX + 2 * sm.layout.groupGap
    for _, width in ipairs(sm.layout.groupWidths) do w = w + width end
    for _, width in ipairs({w, w - 1, w - sm.layout.groupWidths[3] - sm.layout.groupGap - 1}) do
        local h, xs = nil, {}
        for _, tick in ipairs({{"…"}, {"85 yd"}, {"1,020 yd"}, {"1,020 yd", "Roams"}, {"0 yd", "within 1,020 yd"}}) do
            away[2], away.sub = tick[1], tick[2]
            h = h or sm:Plan(rows, width).totalH
            assert(sm:Plan(rows, width).totalH == h and sm:Set(rows, 0, 0, width, h) == -h)
            assert(sm.layout.vRules == (width == w and 2 or width == w - 1 and 1 or 0))
            for i=1,sm.layout.vRules do
                local x = sm.vRules[i].pts.TOPLEFT[1]
                xs[i] = xs[i] or x
                assert(x == xs[i], "Away moved a divider")
            end
            assert(sm.items[1].sub:IsShown() == (tick[2] ~= nil))
        end
    end
end
-- With and without a delayed caption the same Heat row must fit at the same width.
do
    local store, entity = c.BookStore, c.BookEntityModel
    local e = store.book.npcs[4]
    local key = e.npc .. ":" .. pmap
    local p = {}
    local before = entity.heatRow(e, pmap, p, {heat=true})
    store.setHeat(key,p,{most={4,10},empty=3})
    local after = entity.heatRow(e, pmap, p, {heat=true})
    assert(before.sample and before.subSample and after.sub)
    for _, width in ipairs({200, 300, 605}) do
        assert(sm:Plan({fRows.Away, before}, width).totalH == sm:Plan({fRows.Away, after}, width).totalH)
    end
end
local wideCreature = {
    { "Est. kill worth", STYLE_MONEY(4306, true), role = "lead", sub = "Skinning " .. STYLE_MONEY(2029, true) },
    { "Away", "13 yd", role = "secondary", sub = "to 109 yd" },
    { "Killed", "734", role = "detail" },
    { "Reaction", "Hostile", role = "detail" },
}
local wideH = sm:Plan(wideCreature, 605).totalH
local wideEnd = sm:Set(wideCreature, 2, -100, 605)
assert(sm.layout.beside and not sm.layout.hasHeading and sm.layout.hasVRule and sm.layout.vRules == 2 and sm.layout.rules == 0
    and sm.layout.groups == 3 and sm.layout.leads == 1 and sm.layout.secondary == 1 and sm.layout.details == 2,
    "wide farmed hostile must lay 3 content-sized groups on one horizontal strip with 2 inset vertical hairlines and no empty heading")
assert(wideEnd == -100 - wideH, "Measure and Set heights must match")
assert(sm.box and sm.box.stone:IsShown() and sm.vRules[1]:IsShown() and sm.vRules[2]:IsShown() and (not sm.head or not sm.head:IsShown()),
    "composed Summary must show Style.Container and 2 inset vertical hairlines without heading")
assert(S.SUMMARY.ruleAlpha == S.CONTAINER_LINE, "divider must use quiet Style.CONTAINER_LINE bronze alpha")
assert(sm.layout.groupGap == 2 * S.SUMMARY.padX, "each side of a divider gets one inset")
assert(sm.layout.groupWidths[1] < 200 and sm.layout.groupWidths[2] < 120 and sm.layout.groupWidths[3] < 180,
    "every group must size strictly to its own content rather than padding to an arbitrary percentage width")
-- Check font tiers, strict proximity (no label flung away from its value), and shared baselines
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
assert(#detailItems == 2 and detailItems[1].value.font == S.FONT.caption and detailItems[2].value.font == S.FONT.caption,
    "supporting details must render as quiet 13 pt caption KV rows")
local leftRail = 2 + S.SUMMARY.padX
local g2X = leftRail + sm.layout.groupWidths[1] + sm.layout.groupGap
local g3X = g2X + sm.layout.groupWidths[2] + sm.layout.groupGap
assert(leadItem.label.pts.TOPLEFT[1] == leftRail and leadItem.value.pts.TOPLEFT[1] == leftRail and leadItem.sub.pts.TOPLEFT[1] == leftRail,
    "lead label, value, and sub must stack flush on the left rail")
assert(secItem.label.pts.TOPLEFT[1] == g2X and secItem.value.pts.TOPLEFT[1] == g2X and secItem.sub.pts.TOPLEFT[1] == g2X,
    "secondary label, value, and sub must stack tightly together in their own content-sized group (never flung apart)")
assert(leadItem.label.pts.TOPLEFT[2] == secItem.label.pts.TOPLEFT[2] and secItem.label.pts.TOPLEFT[2] == detailItems[1].label.pts.TOPLEFT[2],
    "all 3 groups must share one crisp top label sightline")
assert(math.abs((leadItem.value.pts.TOPLEFT[2] - secItem.value.pts.TOPLEFT[2]) - S.SUMMARY.leadDrop) < 1e-6,
    "16 pt secondary value must sit leadDrop below 20 pt lead value so baselines align exactly")
assert(leadItem.sub.pts.TOPLEFT[2] == secItem.sub.pts.TOPLEFT[2],
    "lead sub (Skinning) and secondary sub (to 109 yd / Roams) must share one horizontal baseline")
assert(detailItems[1].label.pts.TOPLEFT[1] == g3X and detailItems[2].label.pts.TOPLEFT[1] == g3X,
    "detail labels must align on group 3's left rail")
local detValX = detailItems[1].value.pts.TOPLEFT and detailItems[1].value.pts.TOPLEFT[1]
assert(detValX and detailItems[2].value.pts.TOPLEFT and detailItems[2].value.pts.TOPLEFT[1] == detValX,
    "detail values must share one tight left-aligned column immediately beside the widest detail label")
assert(detValX - g3X < 100, "detail value must sit tight beside its label, never flung across empty space")
assert(detailItems[1].label.pts.TOPLEFT[2] > detailItems[2].label.pts.TOPLEFT[2],
    "detail rows must descend top-to-bottom: Killed -> Reaction")
-- Float/sub-pixel noise in maxH must never silently trim Reaction
sm:Set(wideCreature, 2, -100, 605, wideH - 0.0005)
assert(sm.layout and sm.layout.details == 2 and sm.layout.secondary == 1 and sm.layout.leads == 1,
    "sub-pixel float noise in maxH must never silently trim trailing detail rows")
-- Medium width (Tier 2): metrics stay side-by-side in strip while details drop cleanly beneath a horizontal hairline
local tier2W = 2 * S.SUMMARY.padX + sm.layout.groupWidths[1] + S.SUMMARY.minGroupGap + sm.layout.groupWidths[2] + 10
sm:Set(wideCreature, 2, -100, tier2W)
assert(sm.layout.beside and sm.layout.groups == 2 and sm.layout.vRules == 1 and sm.layout.rules == 1
    and sm.layout.leads == 1 and sm.layout.secondary == 1 and sm.layout.details == 2,
    "medium width must keep lead + secondary side-by-side and drop details beneath a horizontal hairline")
-- Narrow pane (Tier 3): stacks lead, tight secondary, and tight details without flinging labels to opposite walls
sm:Set(wideCreature, 2, -100, 200)
assert(not sm.layout.beside and not sm.layout.hasVRule and sm.layout.rules == 2,
    "narrow pane must stack bands with horizontal hairlines and no vertical hairlines")
local narrowSec, narrowDet
for _, f in ipairs(sm.items) do
    if f.label:IsShown() then
        if f.role == "secondary" then narrowSec = f
        elseif f.role == "detail" and not narrowDet then narrowDet = f end
    end
end
assert(narrowSec and narrowSec.label.pts.TOPLEFT[1] == leftRail
    and narrowSec.value.pts.TOPLEFT and narrowSec.value.pts.TOPLEFT[1] - leftRail < 90,
    "narrow stacked secondary must keep value tight beside its label")
assert(narrowDet and narrowDet.label.pts.TOPLEFT[1] == leftRail
    and narrowDet.value.pts.TOPLEFT and narrowDet.value.pts.TOPLEFT[1] - leftRail < 100,
    "narrow stacked detail must keep value tight beside its label")
-- Tight maxH trims trailing details first while preserving lead and secondary
local manyDetails = {
    { "Est. kill worth", STYLE_MONEY(4306, true), role = "lead", sub = "Skinning " .. STYLE_MONEY(2029, true) },
    { "Away", "13 yd", role = "secondary", sub = "to 109 yd" },
    { "Killed", "734", role = "detail" },
    { "Reaction", "Hostile", role = "detail" },
    { "Heat", "2 of 2 looks", role = "detail" },
    { "Roam", "working out", role = "detail" },
    { "Place", "others'", role = "detail" },
}
local tallH = sm:Plan(manyDetails, 605).totalH
assert(tallH > 95, "5 details should exceed 95 so wide trimming is exercised")
sm:Set(manyDetails, 2, -100, 605, 92)
assert(sm.layout and sm.layout.height <= 92 and sm.layout.leads == 1 and sm.layout.secondary == 1 and sm.layout.details == 4,
    "tight maxH on wide strip must shed only trailing details needed to fit while keeping lead and secondary")
-- Tight maxH on narrow stacked layout sheds details before secondary/lead
sm:Set(wideCreature, 2, -100, 200, 130)
assert(sm.layout and sm.layout.height <= 130 and sm.layout.leads == 1 and sm.layout.secondary == 1 and sm.layout.details == 0,
    "tight maxH on stacked layout must shed details before secondary and lead")
-- Home zone facts: no duplicate heading (Silithus + previewRule sit above), quiet container, Walked bar over compact pairs
sm:Set({ { "Walked", "8%", 0.08 }, { "Things", "69", role = "secondary" }, { "Nearest", "0 yd", role = "secondary" }, { "To do", "23", role = "secondary" } }, 2, -100, 352)
assert(sm.layout.bars == 1 and sm.layout.secondary == 3 and not sm.layout.beside and not sm.layout.hasHeading and not sm.layout.hasVRule,
    "Home zone facts must lay Walked bar over 3 stacked key-value rows inside container with no heading")
assert(sm.box.stone:IsShown() and (not sm.head or not sm.head:IsShown()), "Home zone facts must show container and hide heading")
local homeSec, widest = nil, 0
for _, f in ipairs(sm.items) do
    if f.label:IsShown() and f.role == "secondary" then
        homeSec = f
        widest = math.max(widest, f.label:GetWidth())
    end
end
assert(homeSec and homeSec.value.pts.TOPLEFT and homeSec.value.pts.TOPLEFT[1] ==
    homeSec.label.pts.TOPLEFT[1] + widest + S.SUMMARY.pairGap,
    "Home values should start beside the widest label")
-- The unpriced preview keeps the floor and historical facts.
local mkt = c.BookMarket.priceRows({ cheapest = 1900, up = 10, usualLo = 1985, usualHi = 5100, perDay = 4, read = time() - 2500, house = "Horde" })
assert(mkt.heading == "Appraisal" and mkt[1][1] == "Last scan")
sm:Set(mkt, 2, -100, 605)
assert(sm.layout.leads == 1 and sm.layout.secondary == 2 and sm.layout.details == 1 and sm.layout.beside and sm.layout.hasHeading
    and sm.layout.groups == 4 and sm.layout.vRules == 3,
    "Market price facts must place headed Last scan | Usual | Leaves | Read as 4 content-sized groups on wide pane")
sm:Set(mkt, 2, -100, 224)
assert(not sm.layout.beside and not sm.layout.hasVRule, "Market price facts must stack cleanly on narrow pane")
local use = WC.Use
WC.Use = function(cap)
    assert(cap == "price")
    return { valuation = function(id, house)
        assert(id == 8170 and house == "Horde")
        return 1424, house, time(), "Filled (24h)"
    end }
end
local priced = c.BookMarket.priceRows({ id = 8170, cheapest = 713, up = 120, usualLo = 1405, usualHi = 1500,
    perDay = 4, read = time(), house = "Horde" })
WC.Use = use
assert(priced[1][1] == "Last scan" and priced[1][2] == c.BookFormat.money(713, true))
assert(priced[2][1] == "Filled (24h)" and priced[2][2] == c.BookFormat.money(1424, true))
for _, width in ipairs({605, 224}) do
    sm:Set(priced, 2, -100, width)
    assert(sm.layout.leads == 1 and sm.layout.secondary == 3 and sm.layout.details == 1)
end
sm:Hide()
assert(not sm.box.stone:IsShown() and (not sm.head or not sm.head:IsShown()) and not sm.vRules[1]:IsShown(),
    "Summary:Hide must hide container, heading, and vertical hairlines")

-- The pane owns picture height even at fractional pixel scale.
u.shift:SetSize(968, 612)
PV.frame():SetSize(609, 595.714)
local mini = M.frame()
local realSetHeight = mini.SetHeight
mini.SetHeight = function(self, h)
    -- One physical pixel at the test's 4K 120% scale.
    return realSetHeight(self, h + 0.48)
end
u.lay()
u.push(c.BookPlaces.thing("npc:3"))
local mapH, mapW = mini:GetHeight(), mini:GetWidth()
assert(mapH == math.floor(PV.baseMapH()) + 0.48)
local shown = M.shownOn
assert(shown and shown.CW + 0.01 >= mapW and shown.CH + 0.01 >= mapH,
    "framed map canvas must cover viewport completely with zero bare-stone letterboxing")
local layers = c.Game.ArtLayers(shown.map)
local artRatio = layers and layers[1] and (layers[1].layerWidth / layers[1].layerHeight) or 1.5
assert(math.abs((shown.CW / shown.CH) - artRatio) < 1e-4, "map canvas must preserve exact art aspect ratio (no distortion)")
-- Verify Reaction was NOT silently trimmed off under fractional previewH + pixel-snapped mini height
local pageShown = {}
for _, f in ipairs(PV.factSummary().items) do
    if f.label:IsShown() then pageShown[f.label:GetText()] = f.value:IsShown() and f.value:GetText() or true end
end
local npc3Rows = c.BookEntityModel.thingFactRows({ e = c.BookStore.book.npcs[3], map = shown.map, placed = PV.subject().placed }, PV.subject().placed)
for _, r in ipairs(npc3Rows) do
    if r[1] ~= "" then
        assert(pageShown[r[1]] ~= nil, "creature summary fact must not be silently trimmed by room/maxH rounding: " .. r[1])
    end
end
mini.SetHeight = realSetHeight
-- Whole-zone Home shares the 3:2 ceiling.
u.pop(); u.pop()
PV.frame():SetSize(352, 596)
u.lay()
WowCompanionCompendium.BookRedraw()
assert(n:Top().place.kind == "home", "expected Home after popping thing pages")
assert(mini:GetHeight() <= math.floor(mini:GetWidth() * 2 / 3), "Home whole-zone overview map must stay within natural 3:2 proportion")

-- Actions section holds Target and mark (in a container), separate from unboxed Creature facts (controller + mouse parity)
MOUSE=false; u.push(c.BookPlaces.thing("npc:4")); WowCompanionCompendium.BookList.layAll(); WowCompanionCompendium.BookList.paint()
local secOf, head = {}, nil
for _,it in ipairs(R.items()) do
    if it.heading then head=it.heading
    elseif it.key then secOf[it.key]=head end
end
assert(secOf.target=="Actions" and secOf["cr:level"]=="Creature","Target and mark must be in Actions, Level in Creature")
for i,id in ipairs(R.stops()) do
    local it=R.items()[id]; assert(not facts[it.key] and (it.action or it.kind=="field" or it.dest),it.key)
end
local tgtSlot
for _,s in ipairs(R.slots()) do if R.items()[s.item].key=="target" then tgtSlot=s break end end
assert(tgtSlot and inRun(tgtSlot),"Target and mark command must sit in an actionable Style.Container run")
-- In combat, Target and mark remains a command inside its container (dimmed), never turning into a passive fact
local oldCombat=WC.InCombat
WC.InCombat=function() return true end
WowCompanionCompendium.BookRedraw(); WowCompanionCompendium.BookList.layAll(); WowCompanionCompendium.BookList.paint()
local combatTgtSlot
for _,s in ipairs(R.slots()) do if R.items()[s.item].key=="target" then combatTgtSlot=s break end end
assert(combatTgtSlot and not combatTgtSlot.stop and inRun(combatTgtSlot),"combat-disabled command stays in its container")
WC.InCombat=oldCombat
WowCompanionCompendium.BookRedraw()

assert(not WC.Row.IsStop(WC.Row.Display({dest=WC.Row.Place(n:Top().place)}, {}, 1, n:Top().place.id)))
-- Controller and mouse parity: the same stops and fact/action separation apply in both modes.
local padStops={}
for i,id in ipairs(R.stops()) do padStops[i]=R.items()[id].key end
MOUSE=true; WowCompanionCompendium.BookRedraw(); WowCompanionCompendium.BookList.layAll(); WowCompanionCompendium.BookList.paint()
assert(#R.stops()==#padStops,"stop count must match across controller and mouse")
for i,id in ipairs(R.stops()) do assert(R.items()[id].key==padStops[i],"stop order must match across modes") end
-- Quest and item thing pages keep passive facts unboxed and use the note icon on How we know.
u.push(c.BookPlaces.thing("quest:777")); WowCompanionCompendium.BookList.layAll(); WowCompanionCompendium.BookList.paint()
for _,s in ipairs(R.slots()) do
    local it=R.items()[s.item]
    if it.key=="cq:side" then assert(it.kind=="fact" and not inRun(s),"quest passive fact must be unboxed")
    elseif it.key=="cq:next" then assert(inRun(s),"quest chain door must be in a container")
    elseif it.key=="how" then assert(it.icon and it.icon:find("INV_Misc_Note_01",1,true),"quest How we know must use note icon") end
end
GameTooltip.SetSpellByID=function(self,id) self.spell=id end
MOUSE=true;u.push(c.BookPlaces.thing("npc:900"))
WowCompanionCompendium.BookList.layAll()
for _,s in ipairs(R.slots()) do
    local it=R.items()[s.item]
    if it.link and it.link.spell then
        assert(it.dest and it.dest.place.key=="spell:"..it.link.spell)
        WowCompanionCompendium.BookList.setScroll(s.top)
        local b=assert(R.painted()[s.stop])
        b:GetScript("OnEnter")(b)
        assert(not R.tipRow() and not GameTooltip.spell, "trainer spell covered the preview")
        b:GetScript("OnLeave")(b)
        return
    end
end
error("expected a trainer spell")
""")
    print("Passive facts unboxed/unstriped, Actions separate from Creature, hierarchical Style.Summary under map (Style.FactGrid/FactBlock removed), all 4 archetypes verified.")
