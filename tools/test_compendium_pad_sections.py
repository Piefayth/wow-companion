"""Planted Compendium: read the lit button and open its destination using pad callbacks.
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
            assert(-b.oy<u.viewH() and -b.oy+b:GetHeight()>0,"unseen row lit")
            lit=b.item
        end
    end
    return lit
end
local function crossWords()
    for _,v in ipairs(p.pad.prompts()) do if v[1]=="PAD1" then return v[2] end end
end
-- Gate the fixture's place input until partial rows have actually been painted.
-- This observes the three UI states regardless of how fast this producer revision is.
local places
for _,reader in ipairs(c.BookReaders) do if reader.places then places=reader end end
local release=assert(places.work)
places.work=function() return false end
WINDOW=CreateFrame("Frame")
p:Show(); p.scripts.OnShow(p)
u.scroll:SetHeight(HEIGHT)
c.BookMode(1)
-- Cold: no visible subject and no command. Repainting cannot manufacture one.
local depth=n:Depth()
local function chrome()
    local pos=u.body.pts.TOPLEFT
    return table.concat({pos[1],pos[2],u.back:GetWidth(),u.scroll:GetHeight(),u.content:GetWidth()},":")
end
local initialChrome=chrome()
for i=1,3 do
    assert(u.model.waiting and u.bar:IsVisible() and not lamp() and not crossWords() and not p.pad.crossButton())
    p.pad.move(0,1); p.pad.cross(); c.BookRedraw()
    assert(n:Depth()==depth and u.vscroll==0 and chrome()==initialChrome)
end
local chosen, pending, ready, partialTop, partialScroll
for i=1,2000 do
    if pending and i==pending+32 then places.work=release end
    tick()
    if c.BookFinding() and #u.stops>1 then
        if not pending then
            p.pad.move(0,1)
            chosen=assert(lamp()).key; pending=i
            partialTop,partialScroll=u.slotOf[u.sel].top,u.vscroll
        end
        assert(not u.bar:IsVisible() and lamp().key==chosen,"pending selection replaced")
        assert(u.slotOf[u.sel].top==partialTop and u.vscroll==partialScroll,"row moved before publication")
    elseif not c.BookFinding() then
        assert(chosen and not u.bar:IsVisible() and lamp().key==chosen,"lost selection at publication")
        ready=i;break
    end
end
assert(pending and ready and chrome()==initialChrome)
local function walk(mode,heading)
    c.BookMode(mode)
    -- Expected order comes from the section's contents, not cursor/scroll state or stop indices.
    local rows,section,enter={},nil,nil
    for _,it in ipairs(u.items) do
        if it.heading then section=it.heading end
        if it.go then
            rows[#rows+1]=it
            if section==heading and not enter then enter=#rows end
        end
    end
    assert(enter and enter>1 and #rows>enter)
    local function check(i)
        local wanted=rows[i]
        local it=assert(lamp(),"no lit row")
        assert(it.key==wanted.key,("height %d: lit %s after moving to %s"):format(HEIGHT,it.key,wanted.key))
        assert(crossWords()==c.BookM.name(wanted.go),"prompt belongs to another row")
        assert(p.pad.first():IsVisible() and p.pad.first().held)
    end
    local function step(d,i) p.pad.move(0,d); check(i) end
    check(1)
    for i=2,#rows do
        step(1,i)
        if i==enter then
            local scroll=u.vscroll
            c.BookRedraw(); check(i)
            p.pad.cross()
            assert(n:Depth()==depth+1 and n:Top().place.id==rows[i].go.id,"Cross opened wrong creature")
            tick();p.pad.circle();tick();check(i)
            assert(n:Depth()==depth and n:Top().filter=="all" and u.vscroll==scroll,"Back lost list position")
            -- No pad lamp with the mouse until a click; returning to pad restores the pad's own identity.
            MOUSE=true;c.BookRedraw()
            assert(not lamp() and not crossWords() and u.vscroll==scroll)
            local pointed
            for _,b in ipairs(u.rowPool) do if b:IsVisible() and b.item and b.item.key==rows[i].key then pointed=b end end
            -- a creature is a thing: a click selects it (lit, the list where it was), a double-click opens it
            assert(pointed); pointed:GetScript("OnClick")(pointed,"LeftButton")
            assert(n:Depth()==depth and lamp() and lamp().key==rows[i].key and u.vscroll==scroll,"a click did not select the creature, or moved")
            pointed:GetScript("OnDoubleClick")(pointed,"LeftButton")
            assert(n:Top().place.id==rows[i].go.id)
            u.back:GetScript("OnClick")(u.back);tick()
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
    if m.set=="todo" and m.filter=="all" then return pending,ready,nearby,walk(i,"Never killed") end
end
error("missing To do")
""")


if __name__ == "__main__":
    for h in (300, 100, 200):
        partial, ready, nearby, todo = run(h)
        print(f"Viewport {h}: {nearby} Nearby + {todo} To do destinations both ways; pending rows at {partial}, ready at {ready}; Cross, Back and redraw passed.")
