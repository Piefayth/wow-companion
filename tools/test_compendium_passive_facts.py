"""Passive Compendium facts stay visible but never behave like buttons."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_checklist_window import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n=c.BookUI,c.BookNav
p:Show();p:GetScript("OnShow")(p)
for i=1,150 do
    for _,f in ipairs(FRAMES) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f,.6) end end
    local due=TIMERS; TIMERS={}; for _,fn in ipairs(due) do fn() end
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
        assert(not b.stop and b.accepts==false and not b.isLit and not b.chev:IsShown(),b.item.key)
        b:GetScript("OnEnter")(b);assert(not u.hoverAt)
        b:GetScript("OnClick")(b,"LeftButton");assert(n:Depth()==depth)
    end
end
assert(count==4,count)
MOUSE=false;c.BookRedraw()
for i,id in ipairs(u.stops) do
    local it=u.items[id]; assert(not facts[it.key] and (it.secure or it.act or it.go),it.key)
end
assert(not u.rowAction({go=n:Top().place}))
GameTooltip.SetSpellByID=function(self,id) self.spell=id end
MOUSE=true;u.push(c.BookPlaces.thing("npc:900"))
for j,s in ipairs(u.slots) do
    local it=u.items[s.item]
    if it.link and not (it.go or it.act or it.secure) then
        u.setScroll(s.top);hit();u.paint()
        local b; for _,r in ipairs(u.rowPool) do if r:IsShown() and r.item==it then b=r end end
        assert(b and not b.stop and b.accepts and not b.isLit)
        b:GetScript("OnEnter")(b); assert(u.tipRow==b and not u.hoverAt and GameTooltip.spell==it.link.spell)
        local depth=n:Depth()
        b:GetScript("OnClick")(b,"LeftButton"); assert(n:Depth()==depth)
        b:GetScript("OnLeave")(b);assert(not u.tipRow)
        return
    end
end
error("expected a trainer lesson with a tooltip but no destination")
""")
    print("Creature Level/Type/Class/PvP: visible, pointer-transparent, no pad stops; link-only tooltip kept.")
