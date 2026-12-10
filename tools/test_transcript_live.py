"""The transcript's work entry while a request runs (python -I tools/guard.py tools/test_transcript_live.py; needs lupa).

Loads the real Style.lua, ScrollBar.lua and Transcript.lua on the Companion window test's stand-in of the
game's frames (tools/test_window_frames.py), its words wrapping in their width as the game's do, and
holds the line saying what the agent is doing to the height it was placed at whatever it comes to say
(the player, 2026-12-09: the layout holds still while loading): placed one line high, a longer doing
wrapped onto a second and ran over the waiting lines under it.

Then JobsModel.lua and Jobs.lua draw a running job as the companion's heartbeat comes and goes (the
player, 2026-12-09: after the PC crashed, a dead conversation went on showing its progress in game):
not heard, its line says so with no seconds or progress and its Cancel is greyed; heard, its progress
shows and Cancel works; a job that ends while it is not heard shows its end. And Link's Strip.lua
draws a command for the companion only while it is heard, telling the caller at once otherwise.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
from test_window_frames import AGENT, CORE, GAME, ROOT  # noqa: E402

LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")

WRAPPING = GAME.replace(
    "GetStringHeight = function() return 12 end,",
    "GetStringHeight = function(s)\n"
    "\t\tif s.wraps == false or not (s.w and s.w > 0) then return 12 end\n"
    "\t\treturn 12 * math.max(1, math.ceil(#tostring(s.text or '') * 6 / s.w))\n"
    "\tend,\n"
    "\tSetWordWrap = function(s, on) s.wraps = on end,").replace(
    "IsEnabled = function() return true end,",
    "IsEnabled = function(s) return s.enabled ~= false end,\n"
    "\tSetEnabled = function(s, on) s.enabled = on and true or false end,")

LIVE = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
debugprofilestop = debugprofilestop or CPU_MS
t:Add("you", "what is in my bags", false, nil, 1)
local live = t:AddLive("Claude", "0s  reading")
local placed = live.line.fs:GetStringHeight()
local below = t.height
t:SetLive(live, "41s  running python -I tools/guard.py tools/auctions.py tick --house Horde and reading every listing it kept since the last read...")
return ("%d then %d high, %s"):format(placed, live.line.fs:GetStringHeight(), t.height == below and "nothing under it moved" or "the lines under it moved")
"""

# what Jobs.lua reads of the rest of the addon and the game, stood in
JOBS_GAME = r"""
HEARD = false
WowCompanion_ViewSlot = function() return "" end
WowCompanionAgentDB = {}
GetTime = function() return 100 end
UIParent = CreateFrame("Frame")
CANCEL = "Cancel"
WC.Safely = function(_, fn, ...) return fn(...) end
-- every strip drawn, by its words
DRAWN = {}
WC.Perf = { Call = function(name, fn, text, ...)
	if name == "Link strip draw" then DRAWN[#DRAWN + 1] = text return true end
	return fn(text, ...)
end, Wrap = function(_, fn) return fn end }
C_Timer.NewTimer = function() return { Cancel = function() end } end
WC.Send = function() end
WC.Link = { Audit = function() end, Handle = function() end, UNHEARD = "companion not heard from",
	Unheard = function() return not HEARD and "companion not heard from" or nil end }
WC.Conversations = { Wire = function(k) return k end }
-- every button Jobs.lua makes, to find the X on the running job's line
BUTTONS = {}
local childFrame = WC.ChildFrame
WC.ChildFrame = function(kind, ...)
	local f = childFrame(kind, ...)
	if kind == "Button" then BUTTONS[#BUTTONS + 1] = f end
	return f
end
"""

HEARTBEAT = r"""
local window = CreateFrame("Frame", "WowCompanionLog")
local t = WC.Transcript.newTranscript(window)
window.messages = t
WC.Companion.window = function() return window end
WC.Companion.built = function() return window end
WC.Companion.compacting = function() return false end
WC.Companion.engineLabel = function() return "Claude" end
debugprofilestop = debugprofilestop or CPU_MS
local JOB = 1790000000000
t:Add("you", "what is in my bags", false, nil, JOB)
local function cancelX()
	for _, b in ipairs(BUTTONS) do
		if b.job and b.job.id == JOB then return b end
	end
end
local said = {}
local function look(when)
	local live = t.live
	local x = cancelX()
	said[#said + 1] = ("%s: %s, cancel %s"):format(when, live and live.line.fs:GetText() or "no line",
		not x and "none" or x:IsEnabled() and "on" or "greyed")
end
WC.Jobs.Apply({ kind = "progress", slot = "", job = JOB, state = "running", text = "reading the bags", since = 30 })
look("unheard")
HEARD = true
WC.Jobs.Refresh()
look("heard")
HEARD = false
WC.Jobs.Refresh()
look("unheard")
local live = t.live
WC.Jobs.Apply({ kind = "stopped", slot = "", job = JOB, state = "failed" })
said[#said + 1] = "ended unheard: " .. live.line.fs:GetText()
-- a command only the companion reads is drawn only while it is heard (Strip.lua)
local function command()
	local told
	WowCompanion_Strip.Command("compact main", function(read) told = read end)
	local drawn = DRAWN[#DRAWN] and DRAWN[#DRAWN]:match("^WCCMD %d+ (.*)$")
	DRAWN = {}
	return ("drawn %s, told %s"):format(tostring(drawn), tostring(told))
end
said[#said + 1] = "command unheard: " .. command()
HEARD = true
said[#said + 1] = "command heard: " .. command()
return table.concat(said, "\n")
"""

HEARTBEAT_WANT = "\n".join([
    "unheard: |cff9d9d9dcompanion not heard from|r, cancel greyed",
    "heard: 30s  reading the bags, cancel on",
    "unheard: |cff9d9d9dcompanion not heard from|r, cancel greyed",
    "ended unheard: |cffff7777failed|r",
    "command unheard: drawn nil, told false",
    "command heard: drawn compact main, told nil",
])


def window(extra=()):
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
    for chunk in extra:
        lua.execute(chunk)
    return lua


def main():
    if "GetStringHeight = function(s)" not in WRAPPING or "SetEnabled" not in WRAPPING:
        sys.exit("the stand-in's GetStringHeight or IsEnabled was not found in test_window_frames.GAME")
    failed = 0
    got = window().execute(LIVE)
    want = "12 then 12 high, nothing under it moved"
    if got != want:
        print("FAIL the work entry's line, as its doing grows: %r, wanted %r" % (got, want))
        failed += 1
    jobs = [JOBS_GAME] + [open(os.path.join(AGENT, name), encoding="utf-8").read() for name in ("JobsModel.lua", "Jobs.lua")]
    jobs.insert(1, open(os.path.join(LINK, "Strip.lua"), encoding="utf-8").read())
    got = window(jobs).execute(HEARTBEAT)
    if got != HEARTBEAT_WANT:
        print("FAIL a running job as the heartbeat comes and goes:\n%s\nwanted:\n%s" % (got, HEARTBEAT_WANT))
        failed += 1
    if failed:
        return 1
    print("transcript live: the work entry's line keeps its height whatever it says, and shows progress only while the companion is heard")
    return 0


if __name__ == "__main__":
    sys.exit(main())
