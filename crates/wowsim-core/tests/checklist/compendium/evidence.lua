local c,api=HarvestChecklist,PROVIDED.compendium
local s=c.BookStore
local _,searching=PROVIDED.nav.find({kind="npc",name="Missing"})
assert(searching)
local row=WC.Pages.Row("npc:900","fixture:")
assert(row.pending and not row.spot)
local _,_,pending=PROVIDED.nav.nearest("vendor")
assert(pending)
local _,ready=PROVIDED.itemSource.sources(159)
assert(ready==false)
c.Read()
for i=1,500 do TICK(.05,true); if s.known() then break end end
assert(s.known())
local absent=api.thing("npc",9999999)
assert(not absent.pending and absent.locationKind=="absent")
local m=c.Map(MAP)
local solved={map=MAP,placed={spots={{x=m.w/2,y=m.h/2,r=124}},areas={},reference=true}}
local work={map=MAP+1,pending=true}
local function order(a,b)
    s.locations=function() return {a,b} end
    return WC.Pages.Row("npc:900","fixture:")
end
row=order(work,solved)
assert(row.pending and not row.spot)
row=order(solved,work)
assert(not row.pending and row.spot.locationKind=="reference" and not row.spot.radius)
assert(row.right:find("Reference",1,true))
local use,has=WC.Use,WC.Has
WC.Use=function(k) return PROVIDED[k] or use(k) end
WC.Has=function(k,m) return PROVIDED[k] and PROVIDED[k][m]~=nil or has(k,m) end
for _,kind in ipairs({"reference","area"}) do
    local spot={map=MAP,x=20,y=25,locationKind=kind,yards=42}
    local label=WC.LiveValue.LocationLabel(kind)
    PROVIDED.itemSource.npc=function() return {spawns={spot}} end
    local distance=WC.LiveValue.Read({kind="distance",target="npc:900"})
    assert(distance.value==label.." · "..WC.Style.Yards(42))
    api.map=function() return {name="Test",marks=kind=="reference" and {spot} or {},place=spot} end
    local page=WC.PanelBuild.Build({sections={{kind="map",map=MAP,route=true,marks={{to="npc:900"}}}}})
    assert(not page.map.stops[1] and not WC.PanelBuild.Pin(spot))
    assert(page.items[1].right==distance.value and page.items[1].name=="Test")
    if kind=="reference" then assert(page.map.marks[1].locationKind==kind) end
end
local pins={set=function() return true end}
WC.Use=function(k) if k=="pins" then return pins end end
local point={map=MAP,x=20,y=25}
assert(WC.Aim.Set("fixture",1,{point})=="pins-only")
pins.set=function() return false end
assert(WC.Aim.Set("fixture",2,{point})=="rejected" and WC.Aim.Holds("fixture",1))
local nav={aim=function() return "deferred" end}
WC.Use=function(k) if k=="nav" then return nav end end
assert(WC.Aim.Set("fixture",3,{point})=="deferred" and WC.Aim.Holds("fixture",3))
nav.aim=function() return "rejected" end
assert(WC.Aim.Set("fixture",4,{point})=="rejected" and WC.Aim.Holds("fixture",3))
