"""Exercise the Compendium's mouse commands on the actual page; never run a gameplay action."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup

if __name__ == "__main__":
    lua,_=setup(17,plant=True,claims=True)
    lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n=c.BookUI,c.BookNav
MOUSE=true
p:Show(); p:GetScript("OnShow")(p)
local function frames()
    for i=1,120 do
        for _,f in ipairs(FRAMES) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f,0.6) end end
        local due=TIMERS; TIMERS={}; for _,fn in ipairs(due) do fn() end
    end
end
local function nofoot() assert(#p.pad.prompts()==0 and not p.pad.squareLabel() and not p.pad.crossButton(),"mouse pad action leaked") end
local function fire(b,ev,...) b:GetScript(ev)(b,...) end
local menu
MenuUtil={CreateContextMenu=function(_,build)
    menu={}
    build(nil,{CreateButton=function(_,name,fn) menu[name]=fn end,CreateRadio=function() end,CreateTitle=function(_,t) menu.title=t end})
end}
c.BookMode(#c.BookModes); frames(); nofoot()
local field
for _,r in pairs(u.painted) do if r.item.box then field=r end end
assert(field)
fire(field,"OnClick","LeftButton")
local fx=c.BookStores().find
fx.box:SetText("wolf"); fire(fx.box,"OnTextChanged")
assert(u.clearFind:IsVisible() and u.clearFind:GetParent()==field)
fire(u.clearFind,"OnClick"); fire(fx.box,"OnTextChanged"); fire(fx.box,"OnEnterPressed")
assert(fx.query=="" and not u.clearFind:IsShown())
c.BookMode(1); frames(); nofoot()
u.shift:SetSize(270,100); u.lay(); u.drawShown()
assert(not u.homeRoom and not u.preview:IsShown() and not u.previewTools:IsVisible())
assert(u.expand:IsVisible(), "narrow list lost header expand")
local narrow
for _,r in pairs(u.painted) do if u.selects(r.item) and r.item.go then narrow=r; break end end
assert(narrow)
fire(narrow,"OnClick","LeftButton")
assert(u.verbDock:IsVisible() and u.verbButtons[1].verb.label=="Open","narrow list lost its named actions")
fire(u.expand,"OnClick"); assert(n:Top().place.kind=="map" and u.mini:IsVisible(),"narrow map failed")
u.pop(); u.shift:SetSize(690,360); u.lay(); u.drawShown()
local row
for _,r in pairs(u.painted) do if r.item.e and r.item.map and r.item.placed then row=r; break end end
assert(row); local original,map=row.item.e,row.item.map
fire(row,"OnMouseDown","RightButton"); fire(row,"OnClick","RightButton"); local show=assert(menu["Show on map"])
local old=row.item; row.item={key="unrelated"}; show(); assert(n:Top().place.kind~="map"); row.item=old
fire(row,"OnMouseDown","RightButton"); fire(row,"OnClick","RightButton"); menu["Show on map"](); nofoot()
assert(n:Top().place.map==map and u.mapChosen.e==original,"wrong expanded subject")
c.BookRedraw(); assert(u.mapChosen.e==original)
u.pop()
-- a thing selected: its verbs are named buttons at the preview's foot, Open first; the same as its right click
fire(row,"OnClick","LeftButton")
assert(u.sel==row.stop and n:Top().place.kind~="map","a click on a thing did not select it")
local labels={}
for _,v in ipairs(u.verbButtons) do if v:IsShown() then labels[#labels+1]=v.verb.label end end
assert(labels[1]=="Open" and labels[#labels]=="Show on map" and (#labels==2 or labels[2]=="Guide me"), "the preview's verbs: "..table.concat(labels,"|"))
assert(u.verbDock:IsShown(), "no verbs under the preview")
local open=u.verbButtons[1]
fire(open,"OnClick","LeftButton"); assert(n:Top().place.kind~="thing" or n:Depth()==1, "a release with no press opened")
local depth=n:Depth()
open:GetScript("OnMouseDown")(open,"LeftButton")
for _,h in ipairs(open.hooks and open.hooks.OnMouseDown or {}) do h(open,"LeftButton") end
fire(open,"OnClick","LeftButton")
assert(n:Depth()==depth+1, "Open did not go into the thing")
u.pop(); frames()
u.push(c.BookPlaces.thing("npc:900")); frames(); nofoot()
-- the thing's own commands stand at its page's foot: scrolled there
u.setScroll(math.huge)
local b=u.rowPress
assert(b:IsVisible() and b.targetRow and b.targetRow.item.secure and b:GetParent()~=b.targetRow)
local want=b.targetRow.item.secure
fire(b,"OnMouseDown","LeftButton"); fire(b,"PreClick","LeftButton",false)
assert(b:GetAttribute("macrotext1")==want)
fire(b,"PostClick"); assert(not b:GetAttribute("macrotext1"))
fire(b,"OnMouseDown","LeftButton"); fire(b,"OnLeave"); fire(b,"PreClick"); assert(not b:GetAttribute("macrotext1"))
fire(b,"OnMouseDown","LeftButton"); local oldPage=n:Top()
u.pop(); u.push(c.BookPlaces.thing("npc:8")); frames()
fire(b,"PreClick"); assert(not b:GetAttribute("macrotext1"),"retargeted secure press")
u.push(c.BookPlaces.chart(101)); nofoot()
MOUSE=false; c.BookRedraw(); assert(#p.pad.prompts()>0,"pad legend gone"); MOUSE=true
""")
    print("Home/list/record/map/chart footer-free; search, stable map subject, cancelled/recycled/direct secure intent and controller legend passed.")
