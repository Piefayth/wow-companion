"""Exercise the conversation footer's actual hover/repaint handlers under Lua 5.1."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard  # noqa: E402, F401
from lupa.lua51 import LuaRuntime  # noqa: E402


def main():
    src = (Path(__file__).resolve().parents[1] / "addon/WowCompanion_Agent/Window.lua").read_text(encoding="utf-8")
    start = src.index("frame.usageMeters = meters")
    chunk = src[src.index("local bars = {}", start):src.index("-- The transcript sits", start)]
    lua = LuaRuntime()
    lua.execute("""
local function noop() end
local function widget()
    return {fill={SetStatusBarColor=noop}, SetWidth=noop, SetPoint=noop, ClearAllPoints=noop, Hide=noop, Value=noop,
        SetHitRectInsets=noop,SetMouseClickEnabled=noop,SetMouseMotionEnabled=noop,
        SetScript=function(s,k,v)s[k]=v end, SetText=function(s,v)s.text=v end,
        SetShown=function(s,v) if not v and s.OnHide then s:OnHide() end;s.shown=v end}
end
barsMade={};meters=widget()
WC={MarkIgnored=noop,Style={Bar=function()local b=widget();table.insert(barsMade,b);return b end,Font=widget,FONT={}}}
GameTooltip={SetOwner=function(s,o)s.owner=o end, SetText=function(s,t)s.lines={t} end,
    AddLine=function(s,t)table.insert(s.lines,t)end, IsOwned=function(s,o)return s.owner==o end,
    Hide=function(s)s.owner=nil end,Show=noop}
time=function()return 200000 end;date=os.date;BreakUpLargeNumbers=tostring
""")
    lua.execute(chunk)
    lua.execute("""
meters:Paint(70,nil,34,30,100,nil,201000,false)
assert(not barsMade[2].shown and barsMade[3].shown)
barsMade[1]:OnEnter();assert(GameTooltip.lines[2]=='30 of 100 tokens used' and barsMade[1].percent.text=='30%')
meters:Paint(70,nil,34,300,1000,nil,201000,true);assert(GameTooltip.lines[2]=='About 300 of 1000 tokens used')
barsMade[3]:OnEnter();assert(GameTooltip.lines[2]:match('Resets:'))
meters:Paint(70,0,34,300,1000,202000,190000,false);assert(GameTooltip.lines[2]:match('Last reported reset:'))
meters:Paint(70,0,34,300,1000,202000,nil,false);assert(GameTooltip.lines[2]=='Reset time not reported.')
barsMade[2]:OnEnter();assert(GameTooltip.lines[2]:match('Resets:'));meters:Paint(nil,nil,nil);assert(not GameTooltip.owner)
""")
    print("footer hover and repaint: pass")


if __name__ == "__main__":
    main()
