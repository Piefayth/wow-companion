"""Item card geometry and reflow. Run with python -I tools/guard.py tools/test_item_card.py."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim.market import load_counter as load  # noqa: E402

load().execute(r"""
local S = WC.Style
WRAPS = true
local green, grey, red = {r=0,g=1,b=0}, {r=.5,g=.5,b=.5}, {r=1,g=.125,b=.125}
local lines = {
    { leftText="Robe", type=22, leftColor={r=.64,g=.21,b=.93} },
    { leftText="Bound", type=20 },
    { leftText="138 Armor" },
    { leftText="Equip: Improves your chance to get a critical strike by 1.0%.", leftColor=green },
    { leftText="Equip: Increases damage and healing done by magical spells and effects by up to 47.", leftColor=green },
    { leftText="Equip: Your spells pierce 13 Magical Resistance.", leftColor=green },
    { leftText="Regalia (2/4)" },
    { leftText="  Belt", leftColor=green }, { leftText="  Boots", leftColor=green },
    { leftText="  Robe", leftColor=grey }, { leftText="  Gloves", leftColor=grey },
    { leftText="(2) Set: Active", leftColor=green },
    { leftText="(3) Set: Reduces cooldown on your Evocation by 1 minute.", leftColor=grey },
    { leftText="(4) Set: Inactive", leftColor=grey },
    { leftText="Requires Level 60", leftColor=red },
    { leftText="Appearance" },
    { type=11, leftText="Sell Price:" },
}
Enum.TooltipDataLineType.ItemBinding=20
C_Item.GetItemInfo = function(link)
    assert(link=="item:42:variant")
    return "Robe",nil,4,92,nil,nil,nil,nil,nil,42,132173
end
C_TooltipInfo.GetHyperlink = function(link)
    assert(link=="item:42:variant")
    return {dataInstanceID=123, lines=lines}
end
local tip = S.ItemTip("item:42:variant")
local block = S.TipBlock(CreateFrame("Frame"))
local function read(w)
    block:Set(tip, 0, 0, w)
    local out = {}
    assert(block.box:GetHeight()==S.TipHeight(tip,w))
    block:EachText(function(f)
        if f.shown then
            local p = f.points[1]
            local x,y = p[2], -p[3]
            assert(x>=14 and x+f.w<=w-14 and y+f:GetStringHeight()<=block.box:GetHeight()-12, f.text)
            out[f.text]={x=x,y=y,w=f.w,r=f.textColor[1],g=f.textColor[2]}
        end
    end)
    return out
end
local a=read(350)
assert(a.Robe and a.Belt.x==a.Boots.x and a.Belt.x<a.Gloves.x)
assert(a["138 Armor"].y-a.Bound.y==18)
assert(a["(2) Set:"].g==1 and a.Active.r==0)
assert(a["(4) Set:"].r>a.Inactive.r and a.Inactive.r>a.Gloves.r)
assert(a["Requires Level 60"].g==red.g and a["Requires Level 60"].y>a.Appearance.y)
assert(a["Sell Price  132173c"].y==a["Requires Level 60"].y)
local body=a["Improves your chance to get a critical strike by 1.0%."]
assert(body.x>a["Equip:"].x and body.w<350-body.x-14)
local b=read(200)
assert(b["Sell Price  132173c"].y>b["Requires Level 60"].y)
local c=read(105)
assert(c.Belt.x==c.Gloves.x and c.Gloves.y>c.Boots.y)
-- One unit of glyph rounding at window scale changes which words fit.
-- Reuse the same card: the old root probe saw two lines but the card drew three.
block:EachText(function(fs)
    local height=fs.GetStringHeight
    function fs:GetStringHeight()
        if self.w > 0 and self.wraps then
            return math.ceil(#self.text * 6 / math.max(1,self.w-1)) * 12
        end
        return height(self)
    end
end)
local scrollFits=true
for w=185,480 do
    local high=block:Set(tip,0,0,w)
    local rects={}
    block:EachText(function(f)
        if not f.shown then return end
        local p=f.points[1]
        local x,y=p[2],-p[3]
        local r,b=x+f.w,y+f:GetStringHeight()
        for _,q in ipairs(rects) do
            assert(x>=q.r or r<=q.x or y>=q.b or b<=q.y,
                ("%d: %s overlaps %s"):format(w,f.text,q.text))
        end
        rects[#rects+1]={x=x,y=y,r=r,b=b,text=f.text}
    end)
    scrollFits=scrollFits and high==block.box:GetHeight()
end
assert(scrollFits, "scroll extent must use displayed height")
local arrivals=WC.Kept("ItemNames").arrivals
local function update(id)
    arrivals.scripts.OnEvent(arrivals, "TOOLTIP_DATA_UPDATE", id)
    return WC.Kept("ItemNames").told[42]
end
assert(not update(111) and update(123))
WC.Kept("ItemNames").told[42]=nil
block:Set({{left="Spell"}},0,0,350)
assert(not update(123) and not block.box.stone.shown and not block.box.rule.shown)
block:EachText(function(f) assert(not f.shown or f.text=="Spell") end)
""")
print("Item cards: colours, wrapping, set columns, footer, late updates and reuse passed")
