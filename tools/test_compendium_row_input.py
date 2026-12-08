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
-- the lamp (b.isLit) is the controller's cursor or the mouse's selection; every row has the faint
-- hover light (Style.RowHover), never the lamp under the pointer (the player, 2026-12-08)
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
local a,b=u.painted[1],u.painted[2]
local function enter(r) pointed=r; r:GetScript("OnEnter")(r) end
local function leave(r) pointed=nil; r:GetScript("OnLeave")(r) end
local function click(r) pointed=r; r:GetScript("OnClick")(r,"LeftButton") end
-- hover: the faint light alone (no lamp, no selection, the preview unchanged)
local before=u.previewSubject
enter(a); expect(nil); assert(u.sel==0 and u.previewSubject==before, "hover changed the preview")
enter(b); a:GetScript("OnLeave")(a); expect(nil)
leave(b); expect(nil)
pointed=a; u.paint(); expect(nil) -- stationary pointer after rows are dealt
pointed=nil
-- a click on a record selects it: the lamp and the preview stay its while the pointer is elsewhere
local rec
for i,r in pairs(u.painted) do
    if u.selects(r.item) and r.item.go and (not rec or i<rec.stop) then rec=r end
end
assert(rec, "no record row to select")
local depth=C.BookNav:Depth()
click(rec); expect(rec.stop)
assert(C.BookNav:Depth()==depth, "a click on a record opened it instead of selecting it")
local picked=u.previewSubject
local other=(rec==a) and b or a
enter(other); expect(rec.stop); assert(u.previewSubject==picked, "hover replaced the selection's preview")
leave(other); expect(rec.stop)
click(rec); expect(rec.stop) -- a second click keeps it (no click-again-to-deselect)
C.BookRedraw(); expect(rec.stop); assert(u.sel==0, "the mouse's selection moved the pad cursor")
if u.most()>0 then
    u.setScroll(u.most()); local scroll=u.vscroll
    C.BookRedraw(); assert(u.vscroll==scroll, "mouse redraw snapped to a cursor")
    u.setScroll(0); C.BookRedraw()
end
MOUSE=false; C.BookRedraw(); expect(2); assert(u.sel==2)
MOUSE=true; C.BookRedraw(); expect(rec.stop)
-- a double-click opens the record its first click selected; its chevron opens it with one
rec=u.painted[rec.stop]
rec:GetScript("OnDoubleClick")(rec,"LeftButton")
assert(C.BookNav:Depth()==depth+1, "double-click did not open the selected record")
u.pop(); C.BookRedraw()
rec=u.painted[rec.stop]
local getRight=rec.GetRight
rec.GetRight=function() return 400 end
GetCursorPosition=function() return 390, 0 end
rec.chev:Show()
click(rec)
assert(C.BookNav:Depth()==depth+1, "a click on the chevron did not open the record")
rec.GetRight=getRight
GetCursorPosition=function() return 0, 0 end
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
    print("Compendium rows: hover light, click selects, selection kept, double-click and chevron open, pad, field, tile door, redraw and scroll passed.")
