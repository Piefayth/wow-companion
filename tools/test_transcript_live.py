"""The transcript's work entry while a request runs (python -I tools/test_transcript_live.py; needs lupa).

Loads the real Style.lua, ScrollBar.lua and Transcript.lua on the Companion window test's stand-in of the
game's frames (tools/test_window_frames.py), its words wrapping in their width as the game's do, and
holds the line saying what the agent is doing to the height it was placed at whatever it comes to say
(the player, 2026-12-09: the layout holds still while loading): placed one line high, a longer doing
wrapped onto a second and ran over the waiting lines under it.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
from test_window_frames import AGENT, CORE, GAME  # noqa: E402

WRAPPING = GAME.replace(
    "GetStringHeight = function() return 12 end,",
    "GetStringHeight = function(s)\n"
    "\t\tif s.wraps == false or not (s.w and s.w > 0) then return 12 end\n"
    "\t\treturn 12 * math.max(1, math.ceil(#tostring(s.text or '') * 6 / s.w))\n"
    "\tend,\n"
    "\tSetWordWrap = function(s, on) s.wraps = on end,")

LIVE = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
debugprofilestop = debugprofilestop or CPU_MS
t:Add("you", "what is in my bags", false, nil, 1)
local live = t:AddLive("Claude", "0s  reading")
local placed = live.line.fs:GetStringHeight()
local below = t.height
t:SetLive(live, "41s  running python -I tools/auctions.py tick --house Horde and reading every listing it kept since the last read...")
return ("%d then %d high, %s"):format(placed, live.line.fs:GetStringHeight(), t.height == below and "nothing under it moved" or "the lines under it moved")
"""


def main():
    if WRAPPING == GAME:
        sys.exit("the stand-in's GetStringHeight was not found in test_window_frames.GAME")
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(WRAPPING)
    luagame.gate(lua)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(AGENT, "Transcript.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    got = lua.execute(LIVE)
    want = "12 then 12 high, nothing under it moved"
    if got != want:
        print("FAIL the work entry's line, as its doing grows: %r, wanted %r" % (got, want))
        return 1
    print("transcript live: the work entry's line keeps its height whatever it says")
    return 0


if __name__ == "__main__":
    sys.exit(main())
