"""Compendium row ownership: real page handlers in the planted frame fixture."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_checklist_window import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True)
    lua.execute(r"""
local C, p = HarvestChecklist, BOOKPAGE
local u = C.BookUI
local pointed
WC.Pointed = function(frames)
    if MOUSE and pointed and frames[pointed.stop] == pointed then return pointed end
end
p:Show(); p:GetScript("OnShow")(p); C.BookMode(1)
for i=1,100 do
    for _,f in ipairs(FRAMES) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f,0.6) end end
    local due=TIMERS; TIMERS={}; for _,fn in ipairs(due) do fn() end
end
local function expect(stop)
    for i,b in pairs(u.painted) do
        assert(b.isLit == (i == stop), ("unexpected lamp at %d, wanted %s"):format(i,tostring(stop)))
        assert(not b.hoverLight, "yellow mouse highlight still attached")
    end
    assert(u.litStop() == stop, ("lit stop %s wanted %s, %d rows"):format(tostring(u.litStop()), tostring(stop), #u.stops))
end
u.choose(2); expect(2)
MOUSE=true; C.BookRedraw()
expect(nil); assert(u.sel==0 and not p.pad.crossButton() and not p.pad.squareLabel())
local a,b=u.painted[1],u.painted[2]
local function enter(r) pointed=r; r:GetScript("OnEnter")(r); expect(r.stop) end
local function leave(r) pointed=nil; r:GetScript("OnLeave")(r); expect(nil) end
enter(a); assert(a.lit:IsShown() and u.sel==0)
enter(b); a:GetScript("OnLeave")(a); expect(b.stop)
leave(b)
pointed=a; u.paint(); expect(a.stop) -- stationary pointer after rows are dealt
enter(b); assert(u.sel==0)
leave(b); C.BookRedraw(); expect(nil); assert(u.sel==0)
if u.most()>0 then
    u.setScroll(u.most()); local scroll=u.vscroll
    C.BookRedraw(); assert(u.vscroll==scroll, "mouse redraw snapped to a cursor")
end
MOUSE=false; C.BookRedraw(); expect(2); assert(u.sel==2)
MOUSE=true; C.BookMode(#C.BookModes); C.BookRedraw(); expect(nil)
local field,tile
for _,r in pairs(u.painted) do
    if r.form=="box" then field=r elseif r.item.tile then tile=r end
end
assert(field and tile)
enter(field); enter(tile); assert(tile.ember[1]:IsShown()); leave(tile)
assert(not tile.ember[1]:IsShown()); enter(tile)
local owner,tip,orig= nil,nil,tile.item.link
GameTooltip.SetOwner=function(_,r) owner=r end
GameTooltip.IsOwned=function(_,r) return owner==r end
GameTooltip.Hide=function() owner,tip=nil,nil end
GameTooltip.SetItemByID=function(_,id) tip=id end
tile.item.link={item=90001}; u.paint(); assert(owner==tile and tip==90001)
tile.item.link={item=90002}; u.paint(); assert(owner==tile and tip==90002)
tile.item.link=orig; u.paint()
owner=p; leave(tile); assert(owner==p,"leave hid unrelated tooltip")
enter(tile)
local dest=tile.item.go
tile:GetScript("OnClick")(tile,"LeftButton")
assert(C.BookNav:Top().place.id==dest.id,"click did not open pointed destination")
""")
    print("Compendium rows: pointer, pad, lamp, field, tile, click, redraw and scroll passed.")
