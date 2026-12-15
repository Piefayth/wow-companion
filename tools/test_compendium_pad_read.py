"""Walk mixed action/fact pages with the real Compendium layout, redraw and pad handlers."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.compendium import setup

if __name__ == "__main__":
    lua, _ = setup(17, plant=True)
    lua.execute(r"""
local C,p=HarvestChecklist,BOOKPAGE
local u,n,rows=WowCompanionCompendium.BookUI,WowCompanionCompendium.BookNav,WowCompanionCompendium.BookList
MOUSE=false; p:Show()
WowCompanionCompendium.BookMode(1); rows.scrollFrame():SetHeight(100)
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
ent.row,ent.cursor=1,nil; rows.setRestoreScroll(0)
WowCompanionCompendium.BookRedraw()
assert(rows.selected()==0 and rows.scroll()==0,"opening page skipped leading material")
local seen={}
local function state()
    if rows.selected()~=0 then
        local slot=rows.slotOf()[rows.selected()]
        assert(slot.top+slot.h>rows.scroll() and slot.top<rows.scroll()+WowCompanionCompendium.BookList.viewH(),"focused action is offscreen")
        seen[rows.items()[rows.stops()[rows.selected()]].key]=true
    else
        local before=pressed
        p.pad.crossDown(); assert(pressed==before and p.pad.crossUp()==nil,"an invisible action could fire")
    end
end
-- the list's foot: its end once laid to it (a list is laid as far as it is shown, WowCompanionCompendium.BookList.layTo)
local function foot() return rows.laid().done and WowCompanionCompendium.BookList.most() or -1 end
local function top() return 0 end
local function walk(dir,goal)
    for i=1,200 do
        if rows.scroll()==goal() then return end
        local at,sel=rows.scroll(),rows.selected()
        p.pad.move(0,dir); state()
        assert(rows.scroll()~=at or rows.selected()~=sel,"d-pad stuck")
        assert(math.abs(rows.scroll()-at)<=WowCompanionCompendium.BookList.viewH(),"skipped a screen of text")
        local scroll, cursor=rows.scroll(),rows.selected()
        WowCompanionCompendium.BookRedraw(); state()
        assert(rows.scroll()==scroll and rows.selected()==cursor,("refresh lost reading position: %d/%d -> %d/%d"):format(scroll,cursor,rows.scroll(),rows.selected()))
    end
    error("never reached the edge")
end
walk(1,foot); assert(rows.selected()==0 and seen.first and seen.second and #rows.stops()==2)
seen={}; walk(-1,top); assert(rows.selected()==0 and seen.first and seen.second)
WowCompanionCompendium.BookList.choose(1); local before=pressed
WowCompanionCompendium.BookList.setScroll(WowCompanionCompendium.BookList.most()); assert(not WowCompanionCompendium.BookList.padStop())
p.pad.crossDown(); assert(pressed==before and p.pad.crossUp()==nil,"refresh/scroll could activate a clipped action")
ent.row,ent.cursor=0,nil; rows.setRestoreScroll(0)
items={}; facts(20); WowCompanionCompendium.BookRedraw()
assert(#rows.stops()==0)
walk(1,foot); walk(-1,top)
""")
    print("Pad: leading, intervening, trailing and all-passive text readable both ways; no offscreen activation; redraw retains position.")
