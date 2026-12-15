"""Compendium map pointer: exercise the real installed handlers on deterministic frame fixtures."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True)
    lua.execute(r"""
local C, p = HarvestChecklist, BOOKPAGE
local u, n, stores, pv = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav, WowCompanionCompendium.BookMap, WowCompanionCompendium.BookPreview
local e = stores.E
MOUSE = true
p:Show()
WowCompanionCompendium.BookMode(1)
for i=1,100 do p.scripts.OnUpdate(p, 0.6) end
local x, y = 100, 120
local m = stores.frame()
GetCursorPosition = function() return x, 300-y end
m.IsMouseOver = function() return true end
assert(BOOK_VERB(p,"Map"))()
assert(n:Top().place.kind == "map" and m:GetScript("OnUpdate"), "stationary pointer on map activation")
local function fire(ev,arg) local f=m:GetScript(ev); assert(f, ev); f(m,arg) end
local function eq(a,b) return math.abs(a-b)<0.00001 end
local function world()
    local f=stores.shownOn; return (x-stores.ox)*f.m.w/f.CW,(y-stores.oy)*f.m.h/f.CH
end
-- Centre the map in both dimensions, then use deliberately nonmatching map and art aspects.
local ent=n:Top()
local s=e.cur
s.layer.layerHeight=s.layer.layerWidth*0.85
ent.camera={x=s.m.w/2,y=s.m.h/2,px=3*s.VW/s.m.w}
WowCompanionCompendium.BookMap.drawMapPlace(ent)
local wx,wy=world()
fire("OnMouseWheel",1)
local ax,ay=world()
assert(eq(ax,wx) and eq(ay,wy),"zoom moved the world point under the pointer")
fire("OnMouseDown","LeftButton"); fire("OnDragStart")
x,y=x+17,y+13; fire("OnUpdate")
ax,ay=world()
assert(eq(ax,wx) and eq(ay,wy),"pan not tracking before release")
fire("OnDragStop"); fire("OnMouseUp","LeftButton")
assert(n:Top()==ent,"drag release activated a pin")
x,y=x+12000,y+12000
fire("OnDragStart"); x,y=x-13000,y-13000; fire("OnUpdate"); fire("OnDragStop")
local ox,oy=stores.ox,stores.oy
WowCompanionCompendium.BookMap.drawMapPlace(ent)
assert(eq(stores.ox,ox) and eq(stores.oy,oy),"redraw jumped at map edge")
x,y=110,120
local chosen={}
local function id(npc) return {npc=npc,maps={}} end
local a,b=id(7),id(8)
local f=stores.shownOn
local tw,th=world()
local function mark(obj) return {x=tw,y=th,e=obj,size=18} end
e.marks={mark(a),mark(a),mark(b)}; stores.pinShown={true,true,true}
for i=1,3 do
    stores.pins[i]=stores.pins[i] or stores.marks:CreateTexture()
    stores.shadows[i]=stores.shadows[i] or stores.marks:CreateTexture()
    stores.pins[i].SetBlendMode=function(t, mode) t.blend=mode end
end
stores.mapSet={{e=a,key="npc:7"},{e=b,key="npc:8"}}
local realDraw=WowCompanionCompendium.BookMap.drawMapPlace
WowCompanionCompendium.BookMap.drawMapPlace=function(target) assert(target==ent) end
u.push=function(place) chosen[#chosen+1]=place.key end
local menu
MenuUtil={CreateContextMenu=function(owner,build)
    menu={}
    build(owner,{CreateButton=function(_,name,cb) menu[#menu+1]={name=name,cb=cb} end})
end}
fire("OnUpdate")
assert(stores.pins[1].blend=="ADD" and stores.pins[2].blend=="ADD","hover missed top copy")
fire("OnMouseDown","LeftButton")
assert(stores.pins[2].colour[1]<1,"missing pressed visual")
x=x+30; fire("OnUpdate"); x=x-30; fire("OnUpdate")
fire("OnMouseUp","LeftButton")
assert(not menu and #chosen==0,"leaving a pin did not cancel")
fire("OnMouseDown","LeftButton"); fire("OnMouseUp","LeftButton")
assert(#menu==2 and #chosen==0,"overlap did not offer two distinct records")
stores.mapSet={stores.mapSet[2]}
menu[1].cb(); assert(#chosen==0,"stale menu picked removed record")
menu[2].cb(); assert(#chosen==0 and ent.cursor=="npc:8","menu action chose wrong record")
local drawerMenu
WC.ShowMenu=function(list) drawerMenu=list end
WC.InCombat=function() return true end
menu=nil
fire("OnMouseDown","LeftButton"); fire("OnMouseUp","LeftButton")
assert(menu==nil and drawerMenu and #drawerMenu==2,"combat overlapping pins must use WC.ShowMenu, not MenuUtil")
WC.InCombat=function() return false end
e.marks={mark(b)}
fire("OnMouseDown","LeftButton"); e.marks={mark(a)}; fire("OnMouseUp","LeftButton")
assert(#chosen==0 and ent.cursor=="npc:8","refresh retargeted a click")
e.marks={mark(b)}
fire("OnMouseDown","LeftButton"); fire("OnMouseUp","LeftButton")
assert(#chosen==0 and ent.cursor=="npc:8","single click should select")
fire("OnDoubleClick","LeftButton"); assert(#chosen==1 and chosen[1]=="npc:8")
x=x+80;fire("OnMouseDown","LeftButton");fire("OnMouseUp","LeftButton")
assert(#chosen==1,"empty ground activated a record")
WowCompanionCompendium.BookMap.drawMapPlace=realDraw
fire("OnLeave"); assert(not m:GetScript("OnUpdate"),"map pointer ran off map")
-- Exercise the map's local controls as controls, not via pad aliases.
local options
for _,frame in ipairs(FRAMES) do
    if frame.parent==pv.mapTools() and frame~=pv.mapGuide() and frame~=pv.mapHeat() then options=frame end
end
assert(options and options.scripts.OnClick,"map options missing")
options.scripts.OnClick(options)
local cmds={}
for _,row in ipairs(menu) do cmds[row.name]=row.cb end
local fit=cmds["Fit map"]
assert(fit and cmds["Unwalked"],"local commands missing")
fit(); assert(not ent.camera,"fit did not return to framed selection")
local heat=stores.isHeat()
pv.mapHeat().scripts.OnClick(pv.mapHeat()); assert(stores.isHeat()~=heat,"local heat button did not toggle")
-- Unwalked ground is a search target. Only the arrow can guide there.
local oldHas,oldUse=WC.Has,WC.Use
WC.Has=function(cap,method) return cap=="nav" and method=="aim" or oldHas(cap,method) end
WC.Use=function(cap) if cap=="nav" then return {aim=function() return "accepted" end} end return oldUse(cap) end
-- A loaded map with unwalked cells; guide is tested independently of asynchronous journal indexing.
C.Ready=function() return true end
C.Clear=function() return {} end
cmds["Unwalked"]()
assert(stores.ground(),"ground not found"); assert(pv.mapGuide():IsShown(),"ground without local guide")
local key=("ground:%d:%d"):format(ent.place.map,stores.ground().cell)
local guide=pv.mapGuide()
local function clickGuide()
    TRIGGER(guide, "OnMouseDown", "LeftButton"); TRIGGER(guide, "OnMouseUp", "LeftButton"); guide:Click("LeftButton")
end
clickGuide(); assert(WC.Aim.Holds("compendium",key),"local guide did not aim at selected ground")
clickGuide(); assert(not WC.Aim.Holds("compendium",key),"local guide did not stop")
MOUSE=false
WowCompanionCompendium.BookMap.drawMapPlace(ent)
assert(not pv.mapTools():IsShown(),"mouse toolbar shown in pad mode")
""")
    print("Map pointer: activation, anchored zoom, moving drag, edge/redraw, hover, press cancellation, overlaps, stale/single/blank targets and pad mode passed.")
