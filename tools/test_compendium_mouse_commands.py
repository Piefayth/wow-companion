"""Exercise the Compendium's mouse commands on the actual page; never run a gameplay action."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.compendium import setup

if __name__ == "__main__":
    lua,_=setup(17,plant=True,claims=True)
    lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n,R,PV,M=WowCompanionCompendium.BookUI,WowCompanionCompendium.BookNav,WowCompanionCompendium.BookList,WowCompanionCompendium.BookPreview,WowCompanionCompendium.BookMap
MOUSE=true
p:Show()
local function frames()
    for i=1,120 do
        TICK(0.6)
    end
end
local function nofoot() assert(#p.pad.prompts()==0 and not p.pad.squareLabel(),"mouse pad action leaked") end
local function fire(b,ev,...)
    local script=b:GetScript(ev)
    local hooks=b.hooks and b.hooks[ev]
    assert(script or hooks,ev)
    if script then script(b,...) end
    for _,hook in ipairs(hooks or {}) do hook(b,...) end
end
local menu
MenuUtil={CreateContextMenu=function(_,build)
    menu={}
    build(nil,{CreateButton=function(_,name,fn) menu[name]=fn end,CreateRadio=function() end,CreateTitle=function(_,t) menu.title=t end})
end}
WowCompanionCompendium.BookMode(#WowCompanionCompendium.BookModes); frames(); nofoot()
local field
for _,r in pairs(R.painted()) do if r.entry.kind=="field" then field=r end end
assert(field)
fire(field,"OnClick","LeftButton")
local fx=c.BookIndex
u.editor.box:SetText("wolf"); fire(u.editor.box,"OnTextChanged")
assert(u.clearFind:IsVisible() and u.clearFind:GetParent()==field)
fire(u.clearFind,"OnClick"); fire(u.editor.box,"OnTextChanged"); fire(u.editor.box,"OnEnterPressed")
assert(fx.query=="" and not u.clearFind:IsShown())
local function pressButton(b)
    fire(b,"OnMouseDown","LeftButton")
    fire(b,"OnClick","LeftButton")
end
local function headButton(label)
    for _,b in ipairs(u.header.buttons or {}) do
        if b:IsShown() and b.action and b.action.label==label then return b end
    end
end
WowCompanionCompendium.BookMode(1); frames(); nofoot()
u.shift:SetSize(270,100); u.lay(); u.drawShown()
assert(u.previewTools==nil and u.expand==nil,"old previewTools strip must be deleted")
assert(not u.homeRoom and not PV.frame():IsShown())
local mapBtn=assert(headButton("Map"), "narrow list lost header Map button")
assert(mapBtn:GetParent()==u.page.host.head,"page verb must live in the header band")
local narrow
for _,r in pairs(R.painted()) do if r.entry.kind=="thing" and r.entry.dest then narrow=r; break end end
assert(narrow)
fire(narrow,"OnClick","LeftButton")
assert(u.dock.frame:IsVisible() and u.dock.buttons[1].action.label=="Open","narrow list lost its named actions")
pressButton(mapBtn); assert(n:Top().place.kind=="map" and M.frame():IsVisible(),"narrow map failed")
u.pop(); u.shift:SetSize(690,360); u.lay(); u.drawShown()
local row
for _,r in pairs(R.painted()) do if r.entry.e and r.entry.map and r.entry.placed then row=r; break end end
assert(row); local original,map=row.entry.e,row.entry.map
fire(row,"OnMouseDown","RightButton"); fire(row,"OnClick","RightButton"); local show=assert(menu["Show on map"])
local old=row.entry; row.entry={key="unrelated"}; show(); assert(n:Top().place.kind~="map"); row.entry=old
fire(row,"OnMouseDown","RightButton"); fire(row,"OnClick","RightButton"); menu["Show on map"](); nofoot()
assert(n:Top().place.map==map and M.chosen().e==original,"wrong expanded subject")
WowCompanionCompendium.BookRedraw(); assert(M.chosen().e==original)
u.pop()
-- a thing selected: its verbs are named buttons at the preview's foot, Open first; the same as its right click
fire(row,"OnClick","LeftButton")
assert(R.selected()==row.stop and n:Top().place.kind~="map","a click on a thing did not select it")
local labels={}
for _,v in ipairs(u.dock.buttons) do if v:IsShown() then labels[#labels+1]=v.action.label end end
assert(labels[1]=="Open" and labels[#labels]=="Show on map" and (#labels==2 or labels[2]=="Guide me"), "the preview's verbs: "..table.concat(labels,"|"))
assert(u.dock.frame:IsShown(), "no verbs under the preview")
local open=u.dock.buttons[1]
fire(open,"OnMouseDown","LeftButton"); fire(open,"OnLeave"); fire(open,"OnClick","LeftButton"); assert(n:Top().place.kind~="thing" or n:Depth()==1, "a cancelled press opened")
local depth=n:Depth()
pressButton(open)
assert(n:Depth()==depth+1, "Open did not go into the thing")
u.pop(); frames()
u.push(c.BookPlaces.thing("npc:900")); frames(); nofoot()
-- Actions (Target and mark) stands near the top of the creature page, immediately visible without scrolling.
local target
for _,r in pairs(R.painted()) do if r.entry.key=="target" then target=r end end
local b=assert(target.surface)
assert(b:IsVisible() and b.drivers.fight and target.entry.kind=="command" and b:GetParent()~=target)
assert(headButton("Map") and headButton("Map"):GetParent()==p.host.head)
local want=target.entry.action.macro
fire(b,"OnMouseDown","LeftButton"); fire(b,"PreClick","LeftButton",false)
assert(b:GetAttribute("macrotext1")==want)
fire(b,"PostClick"); assert(not b:GetAttribute("macrotext1"))
fire(b,"OnMouseDown","LeftButton"); fire(b,"OnLeave"); fire(b,"PreClick","LeftButton",false); assert(not b:GetAttribute("macrotext1"))
fire(b,"OnMouseDown","LeftButton")
local fight=WC.InCombat
WC.InCombat=function() return true end
fire(b,"PreClick","LeftButton",false)
assert(not b:IsShown() and not b:GetAttribute("macrotext1"),"Activating left a protected command armed")
WC.InCombat=fight
WowCompanionCompendium.BookRedraw()
assert(b:IsVisible())
fire(b,"OnMouseDown","LeftButton")
u.pop(); u.push(c.BookPlaces.thing("npc:8")); frames()
fire(b,"PreClick","LeftButton",false); assert(not b:GetAttribute("macrotext1"),"retargeted secure press")
u.push(c.BookPlaces.chart(101)); nofoot()
assert(not headButton("Map"),"chart page must not show map header verb")
MOUSE=false; WowCompanionCompendium.BookRedraw(); assert(#p.pad.prompts()>0,"pad legend gone")
assert(not headButton("Map"),"controller mode must hide header verb buttons"); MOUSE=true
""")
    print("Home/list/record/map/chart footer-free; search, stable map subject, cancelled/recycled/direct secure intent and controller legend passed.")
