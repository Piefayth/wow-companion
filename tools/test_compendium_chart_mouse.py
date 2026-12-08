"""Exercise the Compendium's named chart menus and hover over rendered observations."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_checklist_window import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True)
    lua.execute(r"""
local C,p = HarvestChecklist,BOOKPAGE
local u,n = C.BookUI,C.BookNav
p:Show(); p:GetScript("OnShow")(p)
MOUSE=true
u.push(C.BookPlaces.chart(101))
local ent = n:Top()
-- SetText in the widget fixture does not propagate to a button's FontString;
-- supply explicit rendered widths including the button's 48-unit padding.
for _,b in ipairs({u.chartHouse,u.chartRange}) do
    local label=b.SetLabel
    b.SetLabel=function(self,text)
        label(self,text); self.testLabel=text
        self:SetWidth(({["House: Alliance"]=150,["House: Horde"]=134,["Range: a month"]=146,
            ["Range: 14 days"]=140,Filters=88})[text] or 140)
    end
end
ent.place.house,ent.range="Alliance",4
u.shift:SetSize(270,160); u.lay()
assert(u.chart:GetWidth()==258 and u.preview:IsShown() and u.chartHouse:IsVisible())
assert(not u.chartRange:IsVisible() and u.chartHouse.testLabel=="Filters")
assert(u.chartHouse:GetWidth()+32<=258)
local choices
MenuUtil = {CreateContextMenu=function(button,build)
    choices={}
    build(button,{CreateTitle=function(_,name) choices[name]=true end,CreateRadio=function(_,name,isSelected,selectValue,value)
        choices[name]={selected=isSelected(value),pick=function() selectValue(value) end}
    end})
end}
local function menu(b) b:GetScript("OnClick")(b); return choices end
local compact=menu(u.chartHouse)
assert(compact.House and compact.Range and compact["a month"].selected)
compact.Horde.pick(); menu(u.chartHouse)["14 days"].pick()
assert(ent.place.house=="Horde" and ent.range==3)
u.shift:SetSize(710,160); u.lay()
assert(u.chartHouse.testLabel=="House: Horde" and u.chartRange:IsVisible())
assert(u.chartHouse:GetWidth()+u.chartRange:GetWidth()+68<=u.chart:GetWidth())
assert(menu(u.chartRange)["14 days"].selected)
choices["a day"].pick(); assert(ent.range==1)
assert(menu(u.chartHouse)["Horde"].selected)
local series=WC.Market.Series
WC.Market.Series=function(h,...) if h=="Neutral" then return {} end; return series(h,...) end
choices.Neutral.pick()
assert(ent.place.house=="Neutral" and u.chart:IsShown() and u.chartHouse:IsVisible(),"empty house trapped the player")
menu(u.chartHouse).Horde.pick()
assert(ent.place.house=="Horde")
local oldAction=menu(u.chartRange)["a month"].pick
u.pop(); oldAction(); assert(ent.range==1,"stale menu changed inactive record")
u.push(C.BookPlaces.chart(101))
local c=u.chart
local plot
for _,f in ipairs(FRAMES) do
    if f:GetParent()==c and f:GetScript("OnSizeChanged") then plot=f; break end
end
assert(plot and plot:GetScript("OnEnter"))
plot:SetSize(160,140)
plot.GetEffectiveScale=function() return 2 end
plot.GetLeft=function() return 11 end; plot.GetBottom=function() return 23 end
local x,y=0,0
GetCursorPosition=function() return (11+x)*2,(23+y)*2 end
local events={}
c:Inspect(function(_,r) events[#events+1]=r and r.t or false end)
local reads={{t=990,low=12,gone=1},{t=1000,low=24,gone=1}}
c:Plot(reads,nil,nil,100,1000,false)
local layout=WC.ChartLayout(reads,900,1000,nil,160,140,28)
local d=layout.dots[1]; x,y=d.x,d.y
plot:GetScript("OnEnter")(plot); assert(events[#events]==990)
x=x+7; plot:GetScript("OnUpdate")(plot); assert(events[#events]==false,"gap reported a read")
x=d.x
c:Plot(reads,nil,nil,10,1000,true)
c:GetScript("OnUpdate")(c,2); plot:GetScript("OnUpdate")(plot)
assert(not events[#events],"old point still hit in new range")
x=WC.ChartLayout(reads,990,1000,nil,160,140,28).dots[1].x
plot:GetScript("OnUpdate")(plot); assert(events[#events]==990)
c:Inspect(nil); assert(not events[#events] and not plot:GetScript("OnUpdate"))
MOUSE=false; u.lay(); C.BookRedraw()
assert(not u.chartHouse:IsShown() and not u.chartRange:IsShown())
p.pad.move(0,1); assert(n:Top().place.house=="Neutral","pad house command changed")
""")
    print("Chart: named filters, no-data recovery, stale menu, scaled dot hits, range transitions, pad passed.")
