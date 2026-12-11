"""Passive Compendium facts stay visible, unboxed, and unstriped, never behaving like buttons,
while commands live in Actions and under-map facts use Style.FactGrid."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n,S=c.BookUI,c.BookNav,WC.Style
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
-- Style.FactBlock is completely gone; under-map creature facts render via Style.FactGrid
-- (responsive multi-column cells, side-by-side aligned figures when wide, using "Away" not "Where")
assert(S.FactBlock == nil and u.factBlock == nil and u.factsBlock == nil, "Style.FactBlock must be completely removed")
assert(u.factGrid and u.factBox == nil and u.factRows == nil, "under-map facts must render via Style.FactGrid")
local shownFacts = {}
for _, f in ipairs(u.factGrid.items) do
    if f.label:IsShown() then shownFacts[f.label:GetText()] = f.value:GetText() end
end
assert(shownFacts.Away and not shownFacts.Where, "under-map distance must use Away, not Where")
assert(not shownFacts.Level and not shownFacts.Type and not shownFacts.Class, "under-map must not repeat left-column facts")

-- Verify Style.FactGrid wide, narrow, Home bar+stats, and Market 2x2/1-col responsive layouts
local fg = S.FactGrid(u.preview)
local wideCreature = {
    { "Reaction", "Hostile" },
    { "Killed", "687" },
    { "Away", "roams, 20 yd" },
    { "Others", "14 places" },
    { "Kill worth", S.Money(4297), kind = "figure" },
    { "Skinning", S.Money(1863), kind = "figure" },
}
local wideH = fg:Measure(wideCreature, 605)
local wideEnd = fg:Set(wideCreature, 2, -100, 605)
assert(fg.layout.sideBySide and fg.layout.cols == 2 and fg.layout.figures == 2, "wide creature pane must lay 2-col stats beside aligned figures")
assert(wideEnd == -100 - wideH, "Measure and Set heights must match")
-- Aligned figures must share the exact same right edge (coin under coin)
local figRight = {}
for _, f in ipairs(fg.items) do
    if f.label:IsShown() and (f.label:GetText() == "Kill worth" or f.label:GetText() == "Skinning") then
        assert(f.value.pts and f.value.pts.TOPRIGHT, "aligned figures must be right-aligned")
        figRight[#figRight + 1] = f.value.pts.TOPRIGHT[1]
    end
end
assert(#figRight == 2 and figRight[1] == figRight[2] and figRight[1] == 2 + 605 - S.FACT_GRID.padX, "aligned currency figures must share one right edge")
-- Narrow pane stacks stats above aligned figures
fg:Set(wideCreature, 2, -100, 224)
assert(not fg.layout.sideBySide and fg.layout.figures == 2, "narrow creature pane must stack stats above aligned figures")
-- Friendly NPC (no figures) uses full-width 3-column single row
fg:Set({ { "Reaction", "Friendly" }, { "Away", "0 yd" }, { "Others", "2 places" } }, 2, -100, 605)
assert(not fg.layout.sideBySide and fg.layout.cols == 3 and fg.layout.figures == 0, "3-fact NPC without figures must lay in 3 columns")
-- Single figure flows into grid instead of leaving a lonely column
fg:Set({ { "Reaction", "Hostile" }, { "Killed", "12" }, { "Away", "30 yd" }, { "Kill worth", S.Money(1200), kind = "figure" } }, 2, -100, 605)
assert(not fg.layout.sideBySide and fg.layout.cols == 2 and fg.layout.figures == 0, "lone figure must join balanced 2x2 grid")
-- Home zone facts: full-width Walked bar over 3-column metrics
fg:Set({ { "Walked", "8%", 0.08 }, { "Things", "69" }, { "Nearest", "0 yd" }, { "To do", "23" } }, 2, -100, 352)
assert(fg.layout.bars == 1 and fg.layout.cols == 3, "Home zone facts must lay Walked bar over 3-column stats")
-- Market price facts: balanced 2x2 when wide, 1-column when narrow
local mkt = { { "Cheapest", S.Money(1900) .. "   10 up" }, { "Usual", S.Money(1985) .. " to " .. S.Money(5100) }, { "Leaves", "4 a day" }, { "Read", "Horde   42 min ago" } }
fg:Set(mkt, 2, -100, 605)
assert(fg.layout.cols == 2 and not fg.layout.sideBySide, "Market price facts must use balanced 2x2 grid when wide")
fg:Set(mkt, 2, -100, 200)
assert(fg.layout.cols == 1, "Market price facts must collapse to 1 column when narrow")
fg:Hide()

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
    print("Passive facts unboxed/unstriped, Actions separate from Creature, Style.FactGrid under map (Style.FactBlock removed), combat command preserved, link-only tooltip kept.")
