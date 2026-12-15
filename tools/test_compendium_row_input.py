"""Compendium row ownership: real page handlers in the planted frame fixture."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True)
    lua.execute(r"""
local C, p = HarvestChecklist, BOOKPAGE
local u, rows, pv = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookList, WowCompanionCompendium.BookPreview
local P = C.BookPlaces
for _, key in ipairs({"quest:2", "recipe:3", "npc:4", "object:5", "item:6"}) do
    assert(WC.Row.Display({dest=WC.Row.Place(P.thing(key))}).kind == "thing", key .. " must select")
end
assert(WC.Row.Display({dest=WC.Row.Place(P.list("zone",17))}).kind == "door" and WC.Row.Display({dest=WC.Row.Place(P.thing("credits:1"))}).kind == "door")
local pointed
WC.Pointed = function(frames)
    if MOUSE and pointed then
        for _,frame in pairs(frames) do if frame==pointed then return pointed end end
    end
end
p:Show(); WowCompanionCompendium.BookMode(1)
for i=1,100 do
    TICK(0.6)
end
-- the lamp (b.isLit) is the controller's cursor or the thing the mouse selected (its preview's); every
-- row has the faint hover light (Style.RowHover) (the player, 2026-12-08: a thing is selected by a
-- click and stays lit, hover lights faintly; Open or a double-click goes in; a place is a door)
local function expect(stop)
    for i,b in pairs(rows.painted()) do
        assert(b.isLit == (i == stop), ("unexpected lamp at %d, wanted %s"):format(i,tostring(stop)))
        assert(b.hoverLight, "row without its faint hover light")
    end
    assert(rows.selected() == (stop or 0), ("lit stop %s wanted %s, %d rows"):format(tostring(rows.selected()), tostring(stop), #rows.stops()))
end
WowCompanionCompendium.BookList.choose(2); expect(2)
MOUSE=true; WowCompanionCompendium.BookRedraw()
expect(2); assert(#p.pad.prompts()==0 and not p.pad.squareLabel())
local function enter(r) pointed=r; r:GetScript("OnEnter")(r) end
local function leave(r) pointed=nil; r:GetScript("OnLeave")(r) end
local function click(r) pointed=r; r:GetScript("OnClick")(r,"LeftButton") end
local recs={}
for i,r in pairs(rows.painted()) do if r.entry.kind=="thing" and r.entry.dest then recs[#recs+1]=r end end
table.sort(recs,function(x,y) return x.stop<y.stop end)
assert(#recs>=2, "fewer than two record rows")
local rec,other=recs[1],recs[2]
-- hover never selects nor moves the preview
local idle=pv.subject()
enter(rec); expect(2); assert(pv.subject()==idle, "hover moved the preview")
leave(rec)
-- a click selects a thing: it stays lit while the pointer is elsewhere, the preview follows it
click(rec); expect(rec.stop); local first=pv.subject()
enter(other); expect(rec.stop); assert(pv.subject()==first, "hover moved the selection's preview")
leave(other); expect(rec.stop)
click(other); expect(other.stop)
assert(not other.chev:IsShown(), "a thing shows a door's chevron")
WowCompanionCompendium.BookRedraw(); expect(other.stop)
if WowCompanionCompendium.BookList.most()>0 then
    WowCompanionCompendium.BookList.setScroll(WowCompanionCompendium.BookList.most()); local scroll=rows.scroll()
    WowCompanionCompendium.BookRedraw(); assert(rows.scroll()==scroll, "mouse redraw snapped to a cursor")
    WowCompanionCompendium.BookList.setScroll(0); WowCompanionCompendium.BookRedraw()
end
MOUSE=false; WowCompanionCompendium.BookRedraw(); expect(other.stop)
MOUSE=true; WowCompanionCompendium.BookRedraw(); expect(other.stop)
-- a click on a thing never opens it; a double-click on the one selected does
local depth=WowCompanionCompendium.BookNav:Depth()
rec=rows.painted()[rec.stop]
click(rec)
assert(WowCompanionCompendium.BookNav:Depth()==depth, "a click on a thing opened it")
expect(rec.stop)
rec:GetScript("OnDoubleClick")(rec,"LeftButton")
assert(WowCompanionCompendium.BookNav:Depth()==depth+1, "a double-click on the selected thing did not open it")
u.pop(); WowCompanionCompendium.BookRedraw()
MOUSE=true; WowCompanionCompendium.BookMode(#WowCompanionCompendium.BookModes); WowCompanionCompendium.BookRedraw(); expect(1)
local field=assert(rows.painted()[1])
assert(field.form=="box" and field.noHover, "the search field lights under the pointer (its rim is its light)")
enter(field); leave(field)
-- Home's tiles may be below the viewport. Exercise the real scroll and paint path.
WowCompanionCompendium.BookList.setScroll(WowCompanionCompendium.BookList.most())
WowCompanionCompendium.BookRedraw()
local tile
for _,r in pairs(rows.painted()) do if r.entry.tile then tile=r break end end
assert(tile, "no tile in the scrolled viewport")
-- a tile is a door: the pointer on it lights it with its own lamp (Ember) and the preview is its own,
-- never a selection (the player, 2026-12-09)
enter(tile); assert(tile.isLit and rows.selected() ~= tile.stop and WowCompanionCompendium.BookList.shownStop() == tile.stop, "the pointer on a tile does not light it")
leave(tile); assert(not tile.isLit, "a tile stays lit with the pointer gone"); enter(tile)
local owner,tip,orig= nil,nil,tile.entry.link
GameTooltip.SetOwner=function(_,r) owner=r end
GameTooltip.IsOwned=function(_,r) return owner==r end
GameTooltip.Hide=function() owner,tip=nil,nil end
GameTooltip.SetItemByID=function(_,id) tip=id end
tile.entry.link={item=90001}; WowCompanionCompendium.BookList.paint(); assert(owner==tile and tip==90001)
tile.entry.link={item=90002}; WowCompanionCompendium.BookList.paint(); assert(owner==tile and tip==90002)
tile.entry.link=orig; WowCompanionCompendium.BookList.paint()
owner=p; leave(tile); assert(owner==p,"leave hid unrelated tooltip")
enter(tile)
-- a Home tile is a door: one click opens it
local dest=tile.entry.dest.place
tile:GetScript("OnClick")(tile,"LeftButton")
assert(WowCompanionCompendium.BookNav:Top().place.id==dest.id,"click did not open pointed destination")
""")
    print("Compendium rows: hover light alone, a click selects and stays lit, double-click opens, pad, field, tile door, redraw and scroll passed.")
