"""Walk mixed action/fact pages with the real Compendium layout, redraw and pad handlers."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True)
    lua.execute(r"""
local C,p=HarvestChecklist,BOOKPAGE
local u,n=C.BookUI,C.BookNav
MOUSE=false; p:Show(); p:GetScript("OnShow")(p)
C.BookMode(1); u.scroll:SetHeight(100)
local items,pressed={},0
local function facts(count)
    for i=1,count do local id=#items+1
        items[id]={key="fact:"..id,name="Plain fact "..id,right="A value"}
    end
end
local function action(key)
    items[#items+1]=WC.Row.Command({key=key,name=key,action={words=key,fn=function() pressed=pressed+1 end}})
end
facts(8); action("first"); facts(15); action("second"); facts(10)
C.BookListModel.of=function() return {items=items} end
local ent=n:Top()
ent.row,ent.cursor,u.restoreScroll=1,nil,0
C.BookRedraw()
assert(u.sel==0 and u.vscroll==0,"opening page skipped leading material")
local seen={}
local function state()
    if u.sel~=0 then
        local slot=u.slotOf[u.sel]
        assert(slot.top+slot.h>u.vscroll and slot.top<u.vscroll+HarvestChecklist.BookList.viewH(),"focused action is offscreen")
        seen[u.items[u.stops[u.sel]].key]=true
    else
        local before=pressed
        p.pad.crossDown(); assert(pressed==before and p.pad.crossUp()==nil,"an invisible action could fire")
    end
end
-- the list's foot: its end once laid to it (a list is laid as far as it is shown, HarvestChecklist.BookList.layTo)
local function foot() return u.rowsLaid.done and HarvestChecklist.BookList.most() or -1 end
local function top() return 0 end
local function walk(dir,goal)
    for i=1,200 do
        if u.vscroll==goal() then return end
        local at,sel=u.vscroll,u.sel
        p.pad.move(0,dir); state()
        assert(u.vscroll~=at or u.sel~=sel,"d-pad stuck")
        assert(math.abs(u.vscroll-at)<=HarvestChecklist.BookList.viewH(),"skipped a screen of text")
        local scroll, cursor=u.vscroll,u.sel
        C.BookRedraw(); state()
        assert(u.vscroll==scroll and u.sel==cursor,("refresh lost reading position: %d/%d -> %d/%d"):format(scroll,cursor,u.vscroll,u.sel))
    end
    error("never reached the edge")
end
walk(1,foot); assert(u.sel==0 and seen.first and seen.second and #u.stops==2)
seen={}; walk(-1,top); assert(u.sel==0 and seen.first and seen.second)
HarvestChecklist.BookList.choose(1); local before=pressed
HarvestChecklist.BookList.setScroll(HarvestChecklist.BookList.most()); assert(not HarvestChecklist.BookList.padStop())
p.pad.crossDown(); assert(pressed==before and p.pad.crossUp()==nil,"refresh/scroll could activate a clipped action")
ent.row,ent.cursor,u.restoreScroll=0,nil,0
items={}; facts(20); C.BookRedraw()
assert(#u.stops==0)
walk(1,foot); walk(-1,top)
""")
    print("Pad: leading, intervening, trailing and all-passive text readable both ways; no offscreen activation; redraw retains position.")
