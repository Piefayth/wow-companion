"""What a preview's code does in the game (python -I tools/guard.py tools/test_preview.py): Link.lua's dev_load, the real
block, on the game's Lua 5.1 with Core's gate (tools/luagame.py). A file run again is the addon's own
code: what holds its published table (`local S = WC.Style`) sees the new code, and its own functions
read and write through to that table; a press of the player's through a function it defined acts, while
agent code calling the same function is still refused; its private table refuses use, said with the
file's name; a file of an addon the game has not loaded is skipped; a fight or the game's restriction
runs nothing, and nothing runs past its due. And tools/preview.py reads dev-load's output as it is.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import preview  # noqa: E402

LINK = os.path.join(luagame.ROOT, "addon", "WowCompanion_Link", "Link.lua")

GAME = r"""
WC = { Held = function() return HELD end }
FIGHT = nil
SENT = {}
WowCompanion_Strip = { Send = function(text) SENT[#SENT + 1] = text end }
LOADED = { WowCompanion = true, WowCompanion_Bags = true }
C_AddOns = { IsAddOnLoaded = function(name) return LOADED[name] == true end }
function time() return 1000 end
ScriptErrorsFrame = { errorData = {} }
"""

# the installed Style.lua's shape, and a page file that took it at its load
STYLE = """local Style = {}
WC.Style = Style
Style.GOLD = { 1, 0.8, 0 }
function Style.Name() return "old " .. Style.GOLD[1] end
"""
PAGE = "local S = WC.Style\nfunction PAGE_DRAWS() return S.Name(), S.NEW end\n"
# the worktree's Style.lua: a value, a function and a new field changed; a function that writes its table
NEW_STYLE = """local Style = {}
WC.Style = Style
Style.GOLD = { 0.5, 0.8, 0 }
Style.NEW = "new field"
function Style.Name() return "new " .. Style.GOLD[1] end
function Style.Remember(v) Style.remembered = v end
"""
# a Counter file: an act at the bottom, which does nothing outside a press, and its press entry
COUNTER = """local press, pressing = WC.Press, WC.Pressing
WC.Counter = WC.Counter or {}
function WC.Counter.Act() if pressing() then DID[#DID + 1] = "act" end end
function WC.Counter.Post() press("Post", WC.Counter.Act) end
"""


def dev_load(lua, files, due=2000):
    g = lua.globals()
    g.SENT = lua.table()
    msg = lua.eval("function(files, due) local t = {} for i, f in ipairs(files) do t[i] = { path = f[1], text = f[2] } end "
                   "return { kind = 'dev_load', files = t, key = 'k', due = due } end")(
        lua.table_from([lua.table_from(f) for f in files]), due)
    g.DEV_LOAD(msg)
    return [line for text in g.SENT.values() for line in str(text).split("\n")]


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    luagame.gate(lua)
    block = re.search(r"(?s)-- dev_load >>>.*?\n(.*?)-- <<< dev_load", open(LINK, encoding="utf-8").read())
    assert block, "Link.lua's dev_load block (between its markers) was not found"
    lua.execute(block.group(1) + "\nDEV_LOAD = devLoad")
    g = lua.globals()
    problems = []

    def want(cond, what):
        if not cond:
            problems.append(what)

    # the installed load, as the game ran it
    lua.execute(STYLE)
    lua.execute(PAGE)
    lua.execute("OLD = WC.Style")
    said = dev_load(lua, [("WowCompanion/Style.lua", NEW_STYLE)])
    want(said == ["WCREQ k", "LOADED WowCompanion/Style.lua"], "a clean run answers LOADED: %s" % said)
    want(lua.eval("WC.Style == OLD"), "the published table is the one every file holds")
    name, new = lua.eval("{ PAGE_DRAWS() }").values()
    want((name, new) == ("new 0.5", "new field"), "what took the table at its load sees the new code: %s %s" % (name, new))
    lua.execute('WC.Style.Remember("kept")')
    want(lua.eval("OLD.remembered") == "kept", "the file's own functions write through to the table every file holds")
    # the installed copy put back: its values and functions again (a field only the worktree's copy set
    # stays until a reload)
    dev_load(lua, [("WowCompanion/Style.lua", STYLE)])
    want(lua.eval("PAGE_DRAWS()") == ("old 1", "new field"), "the installed copy run again puts its code back")

    # the press check: a press of the player's (a macro's chunk) through a function a dev_load defined
    # acts; agent code calling it is refused, as before
    lua.execute("DID = {}")
    said = dev_load(lua, [("WowCompanion_Bags/AuctionCounter.lua", COUNTER)])
    want(said[1:] == ["LOADED WowCompanion_Bags/AuctionCounter.lua"], "the Counter file ran: %s" % said)
    lua.execute("local function macro() WC.Counter.Post() end macro()")
    want(list(lua.eval("DID").values()) == ["act"], "the player's press through a dev-loaded entry acted")
    lua.execute("DID = {}")
    agent = lua.eval("loadstring('pcall(WC.Counter.Post) WC.Counter.Act()', WC.AGENT_CHUNK .. 'test')")
    g.WC.AsAgent(agent)
    want(not list(lua.eval("DID").values()), "agent code through a dev-loaded entry did nothing")
    lua.execute("DID = {}")
    lua.execute("WC.Counter.Act()")
    want(not list(lua.eval("DID").values()), "the act with no press round it did nothing")

    # the private table refuses, the error naming the file; another addon's file not loaded is skipped
    said = dev_load(lua, [("WowCompanion/Private.lua", "local _, ns = ...\nns.x = 1\n"), ("WowCompanion_Travel/Plan.lua", "RAN = true")])
    want(said[1] == "LOADED WowCompanion/Private.lua", "the files run: %s" % said)
    want(any(line.startswith("x1 Interface\\AddOns\\WowCompanion\\Private.lua:2:") and "private table" in line for line in said),
         "the private table's refusal names the file and line: %s" % said)
    want(any(line.startswith("SKIPPED WowCompanion_Travel/Plan.lua") for line in said) and not g.RAN, "a file of an addon not loaded is skipped")

    # a fight runs nothing and says so; past its due nothing runs and nothing is said
    g.HELD = "the player is in a fight"
    said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true")])
    want(said == ["WCREQ k", "BUSY the player is in a fight"] and not g.RAN, "a fight runs nothing: %s" % said)
    g.HELD = None
    said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true")], due=999)
    want(said == [] and not g.RAN, "past its due nothing runs: %s" % said)

    # The preview timer, cleanup and the player's later opening share a frame.
    lua.execute("""
        timers = {}
        C_Timer = { After = function(delay, fn) timers[delay] = fn end }
        win = { opening = 0, shown = false, IsShown = function(w) return w.shown end,
            currentTab = 1, Tabs = { { Text = { GetText = function() return "Chat" end } } } }
        WC.Companion = { built = function() return win end, ShowTab = function() selected = true end }
        WC.Tap = { Fire = function()
            win.shown = not win.shown
            if win.shown then win.opening = win.opening + 1 end
        end }
        WC.HidePanel = function(w) w.shown = false end
        WCPreview = { id = "one" }
    """)
    lua.execute(preview.open_lua("Chat", "setupRan = true", 1, "one"))
    lua.execute("WC.Tap.Fire() WC.Tap.Fire()")
    lua.eval("timers")[preview.OPEN_S]()
    lua.execute("WCPreview.restore()")
    want(g.win.shown and not g.selected and not g.setupRan, "preview used a later opening")
    lua.execute('WCPreview = { id = "two" } SENT = {}')
    lua.eval("timers")[preview.OPEN_S]()
    lua.execute(preview.open_lua("Chat", "", 1, "one"))
    want(not list(g.SENT.values()), "an expired preview replied during the next run")

    # preview.py reads dev-load's output
    want(preview.loaded("not sent: addon/X/X.toc: why\nLOADED WowCompanion/Style.lua\nLUA ERROR x1 e")[0] == "ran", "LOADED is ran")
    want(preview.loaded("nothing to load")[0] == "nothing", "nothing to load")
    want(preview.loaded("error: nothing run: the player is in a fight")[0] == "held", "a fight holds it")
    want(preview.loaded("error: the companion is not running")[0] == "failed", "anything else failed")

    for p in problems:
        print("PROBLEM " + p)
    print("preview: dev_load runs a file as the addon's own, %d problem(s)" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
