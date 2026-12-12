"""Planted Compendium: a list held while its places are found (no rows, no command, its status shown),
then read the lit button and open its destination using pad callbacks.
The frame stand-in does not resolve anchor sizes. Set the actual list viewport explicitly.
"""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup


def run(height):
    lua, _ = setup(480815610, plant=True)
    lua.globals().HEIGHT = height
    return lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n=c.BookUI,c.BookNav
local function tick()
    for _,f in ipairs(FRAMES) do
        local fn=f.scripts.OnUpdate
        if f.shown and fn then fn(f,1/60) end
    end
    local due=TIMERS; TIMERS={}; for _,fn in ipairs(due) do fn() end
end
local function lamp()
    local lit
    for _,b in ipairs(u.rowPool) do
        if b:IsVisible() and b.lit:IsShown() then
            assert(not lit,"two rows lit")
            assert(-b.oy<HarvestChecklist.BookList.viewH() and -b.oy+b:GetHeight()>0,"unseen row lit")
            lit=b.entry
        end
    end
    return lit
end
local function crossWords()
    for _,v in ipairs(p.pad.prompts()) do if v[1]=="PAD1" then return v[2] end end
end
-- Hold the places back: the list waits on them, showing no rows, its status saying so; let go, its
-- rows show once, in their order, with nothing left waited on.
local release=c.BookStore.solve
c.BookStore.solve=function() return false end
WINDOW=CreateFrame("Frame")
p:Show(); p.scripts.OnShow(p)
u.scroll:SetHeight(HEIGHT)
c.BookMode(1)
-- Cold: no visible subject and no command. Repainting cannot manufacture one.
local depth=n:Depth()
local function chrome()
    local pos=u.body.pts.TOPLEFT
    return table.concat({pos[1],pos[2],u.header.back:GetWidth(),u.scroll:GetHeight(),u.content:GetWidth()},":")
end
local initialChrome=chrome()
for i=1,3 do
    tick()
    assert(u.model.waiting and u.header.progress:IsVisible() and #u.stops==0 and not lamp() and not crossWords())
    p.pad.move(0,1); p.pad.crossDown(); c.BookRedraw()
    assert(n:Depth()==depth and u.vscroll==0 and chrome()==initialChrome)
end
c.BookStore.solve=release
local ready
for i=1,2000 do
    tick()
    if #u.stops>0 then
        assert(not u.model.waiting and not c.BookStore.finding() and not u.header.progress:IsVisible(),"rows shown while the list waits")
        ready=i;break
    end
end
assert(ready and chrome()==initialChrome)
local function walk(mode,heading)
    c.BookMode(mode)
    -- Expected order comes from the section's contents, not cursor/scroll state or stop indices.
    local rows,section,enter={},nil,nil
    for _,it in ipairs(u.items) do
        if it.heading then section=it.heading end
        if it.dest then
            rows[#rows+1]=it
            if section==heading and not enter then enter=#rows end
        end
    end
    assert(enter and enter>1 and #rows>enter)
    local function check(i)
        local wanted=rows[i]
        local it=assert(lamp(),"no lit row")
        assert(it.key==wanted.key,("height %d: lit %s after moving to %s"):format(HEIGHT,it.key,wanted.key))
        assert(crossWords()==c.BookPlaces.name(wanted.dest.place),"prompt belongs to another row")
        assert(p.pad.first():IsVisible() and p.pad.first().held)
    end
    -- a press lands on the next row, or across a passage taller than the view reads toward it a row
    -- at a time first (UI.move), never past it
    local function step(d,i)
        for _=1,4 do p.pad.move(0,d); local it=lamp(); if it and it.key==rows[i].key then break end end
        check(i)
    end
    check(1)
    for i=2,#rows do
        step(1,i)
        if i==enter then
            local scroll=u.vscroll
            c.BookRedraw(); check(i)
            p.pad.crossDown()
            assert(n:Depth()==depth+1 and n:Top().place.id==rows[i].dest.place.id,"Cross opened wrong creature")
            tick();p.pad.circle();tick();check(i)
            assert(n:Depth()==depth and n:Top().filter=="all" and u.vscroll==scroll,"Back lost list position")
            -- Switching input preserves the record and scroll position.
            MOUSE=true;c.BookRedraw()
            assert(lamp() and lamp().key==rows[i].key and not crossWords() and u.vscroll==scroll)
            local pointed
            for _,b in ipairs(u.rowPool) do if b:IsVisible() and b.entry and b.entry.key==rows[i].key then pointed=b end end
            -- a creature is a thing: a click selects it (lit, the list where it was), a double-click opens it
            assert(pointed); pointed:GetScript("OnClick")(pointed,"LeftButton")
            assert(n:Depth()==depth and lamp() and lamp().key==rows[i].key and u.vscroll==scroll,"a click did not select the creature, or moved")
            pointed:GetScript("OnDoubleClick")(pointed,"LeftButton")
            assert(n:Top().place.id==rows[i].dest.place.id)
            u.header.back:GetScript("OnClick")(u.header.back);tick()
            -- back: the list where it was, the creature still the one selected
            assert(n:Depth()==depth and lamp() and lamp().key==rows[i].key and u.vscroll==scroll,"mouse Back lost the selection or moved a row")
            MOUSE=false;c.BookRedraw();check(i)
        end
    end
    for i=#rows-1,1,-1 do step(-1,i) end
    return #rows
end
local nearby=walk(1,"Farther")
for i,m in ipairs(c.BookModes) do
    if m.set=="recording" and m.filter=="all" then return ready,nearby,walk(i,"Never killed") end
end
error("missing Recording")
""")


if __name__ == "__main__":
    for h in (300, 100, 200):
        ready, nearby, todo = run(h)
        print(f"Viewport {h}: {nearby} Nearby + {todo} Recording destinations both ways; rows shown once known, at {ready}; Cross, Back and redraw passed.")
