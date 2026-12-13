"""Item card geometry and reflow. Run with python -I tools/guard.py tools/test_item_card.py."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from harness_counter import load  # noqa: E402

load().execute(r"""
local S = WC.Style
WRAPS = true
local green, grey, red = {r=0,g=1,b=0}, {r=.5,g=.5,b=.5}, {r=1,g=.125,b=.125}
local lines = {
    { leftText="Robe", type=22, leftColor={r=.64,g=.21,b=.93} },
    { leftText="Bound", type=20 },
    { leftText="138 Armor" },
    { leftText="Equip: Improves your chance to get a critical strike by 1.0%.", leftColor=green },
    { leftText="Regalia (2/4)" },
    { leftText="  Belt", leftColor=green }, { leftText="  Boots", leftColor=green },
    { leftText="  Robe", leftColor=grey }, { leftText="  Gloves", leftColor=grey },
    { leftText="(2) Set: Active", leftColor=green },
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
