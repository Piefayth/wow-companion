"""Compendium row ownership: real page handlers in the planted frame fixture."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup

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
-- the lamp (b.isLit) is the controller's cursor or the record the mouse last hovered (its preview's);
-- every row has the faint hover light (Style.RowHover) (the player, 2026-12-08: hover previews, a
-- click goes in)
local function expect(stop)
    for i,b in pairs(u.painted) do
        assert(b.isLit == (i == stop), ("unexpected lamp at %d, wanted %s"):format(i,tostring(stop)))
        assert(b.hoverLight, "row without its faint hover light")
    end
    assert(u.litStop() == stop, ("lit stop %s wanted %s, %d rows"):format(tostring(u.litStop()), tostring(stop), #u.stops))
end
u.choose(2); expect(2)
MOUSE=true; C.BookRedraw()
expect(nil); assert(u.sel==0 and not p.pad.crossButton() and not p.pad.squareLabel())
local function enter(r) pointed=r; r:GetScript("OnEnter")(r) end
local function leave(r) pointed=nil; r:GetScript("OnLeave")(r) end
local function click(r) pointed=r; r:GetScript("OnClick")(r,"LeftButton") end
local recs={}
for i,r in pairs(u.painted) do if u.selects(r.item) and r.item.go then recs[#recs+1]=r end end
table.sort(recs,function(x,y) return x.stop<y.stop end)
assert(#recs>=2, "fewer than two record rows")
local rec,other=recs[1],recs[2]
-- hover on a record previews it; leaving the list keeps it, so the preview's tools can be reached
enter(rec); expect(rec.stop); local first=u.previewSubject
enter(other); rec:GetScript("OnLeave")(rec); expect(other.stop)
assert(u.previewSubject~=first or first==nil, "hover did not move the preview")
leave(other); expect(other.stop)
C.BookRedraw(); expect(other.stop); assert(u.sel==0, "the mouse's preview moved the pad cursor")
if u.most()>0 then
    u.setScroll(u.most()); local scroll=u.vscroll
    C.BookRedraw(); assert(u.vscroll==scroll, "mouse redraw snapped to a cursor")
    u.setScroll(0); C.BookRedraw()
end
MOUSE=false; C.BookRedraw(); expect(2); assert(u.sel==2)
MOUSE=true; C.BookRedraw(); expect(other.stop)
-- one click on a record opens it
local depth=C.BookNav:Depth()
rec=u.painted[rec.stop]
click(rec)
assert(C.BookNav:Depth()==depth+1, "a click on a record did not open it")
u.pop(); C.BookRedraw()
MOUSE=true; C.BookMode(#C.BookModes); C.BookRedraw(); expect(nil)
local field,tile
for _,r in pairs(u.painted) do
    if r.form=="box" then field=r elseif r.item.tile then tile=r end
end
assert(field and tile)
assert(field.noHover, "the search field lights under the pointer (its rim is its light)")
enter(field); enter(tile); assert(not (tile.ember and tile.ember[1]:IsShown()), "hover lit a tile as a selection")
leave(tile); enter(tile)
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
-- a Home tile is a door: one click opens it
local dest=tile.item.go
tile:GetScript("OnClick")(tile,"LeftButton")
assert(C.BookNav:Top().place.id==dest.id,"click did not open pointed destination")
""")
    print("Compendium rows: hover light, hover previews and is kept, click opens, pad, field, tile door, redraw and scroll passed.")
