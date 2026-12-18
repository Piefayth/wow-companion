"""What a preview's code does in the game (python -I tools/guard.py tools/test_preview.py): Link.lua's dev_load, the real
block, on the game's Lua 5.1 with Core's gate (tools/luagame.py). A file run again is the addon's own
code: what holds its published table (`local S = WC.Style`) sees the new code, and its own functions
read and write through to that table; a press of the player's through a function it defined acts, while
agent code calling the same function is still refused. Check ownership, validation and rollback across a batch.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402


from wowsim.link import (
    DEV_LOAD_GAME as GAME,
    DEV_LOAD_NEW_STYLE as NEW_STYLE,
    DEV_LOAD_PAGE as PAGE,
    DEV_LOAD_STYLE as STYLE,
    LINK_LUA as LINK,
)
# a Counter file: an act at the bottom, which does nothing outside a press, and its press entry
COUNTER = """local press, pressing = WC.Press, WC.Pressing
WC.Counter = WC.Counter or {}
function WC.Counter.Act() if pressing() then DID[#DID + 1] = "act" end end
function WC.Counter.Post() press("Post", WC.Counter.Act) end
"""


def dev_load(lua, files, due=2000, holder="A", previous=None, build="stamp", restore=False):
    g = lua.globals()
    g.SENT = lua.table()
    g.SEQ = (g.SEQ or 0) + 1
    changes = [dict(path=p, text=t, installed=STYLE if p == "WowCompanion/Style.lua" else "") for p, t in files]
    msg = dict(changes=changes, holder=holder, build=build, restore=restore,
               previous=previous or (g.WCPreview.id if g.WCPreview else "none"), preview=str(g.SEQ))
    if not holder:
        msg["lease"] = 30
    g.ASK(lua.table_from(dict(kind="ask", key="k", due=due, dev_load=msg), recursive=True))
    if not len(g.SENT):
        return []
    msg = g.SENT[1]
    assert len(g.SENT) == 1 and msg.kind == "answer" and msg.key == "k"
    return [msg.ok, *msg.text.split("\n")]


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    luagame.gate(lua)
    block = re.search(r"(?s)-- dev_load >>>.*?\n(.*?)-- <<< dev_load", open(LINK, encoding="utf-8").read())
    assert block, "Link.lua's dev_load block (between its markers) was not found"
    lua.execute("local handlers={}\n" + block.group(1) + "\nASK = handlers.ask")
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
    want(said == [True, "WowCompanion/Style.lua"], "a clean run answers successfully: %s" % said)
    want(lua.eval("WC.Style == OLD"), "the published table is the one every file holds")
    name, new = lua.eval("{ PAGE_DRAWS() }").values()
    want((name, new) == ("new 0.5", "new field"), "what took the table at its load sees the new code: %s %s" % (name, new))
    lua.execute('WC.Style.Remember("kept")')
    want(lua.eval("OLD.remembered") == "kept", "the file's own functions write through to the table every file holds")
    for args in [dict(holder="B"), dict(holder=None), dict(build="stale"), dict(previous="none"), dict(holder="B", restore=True)]:
        said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true")], **args)
        want(not said[0] and not g.RAN and lua.eval("WC.Style.NEW") == "new field",
             "refuse competing or stale edit %s: %s" % (args, said))
    said = dev_load(lua, [], restore=True)
    want(said[0] and said[1].startswith("RESTORED:") and lua.eval("PAGE_DRAWS()") == ("old 1", None), "installed exports restored")
    for path, text in [("WowCompanion/Invalid.lua", "invalid ="), ("WowCompanion_Travel/Plan.lua", "")]:
        said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true"), (path, text)])
        want(not said[0] and not g.RAN, "validate every file before starting: %s" % said)

    # the press check: a press of the player's (a macro's chunk) through a function a dev_load defined
    # acts; agent code calling it is refused, as before
    lua.execute("DID = {}")
    said = dev_load(lua, [("WowCompanion_Counter/AuctionCounter.lua", COUNTER)])
    want(said == [True, "WowCompanion_Counter/AuctionCounter.lua"], "the Counter file ran: %s" % said)
    lua.execute("local function macro() WC.Counter.Post() end macro()")
    want(list(lua.eval("DID").values()) == ["act"], "the player's press through a dev-loaded entry acted")
    lua.execute("DID = {}")
    agent = lua.eval("loadstring('pcall(WC.Counter.Post) WC.Counter.Act()', WC.AGENT_CHUNK .. 'test')")
    g.WC.AsAgent(agent)
    want(not list(lua.eval("DID").values()), "agent code through a dev-loaded entry did nothing")
    lua.execute("DID = {}")
    lua.execute("WC.Counter.Act()")
    want(not list(lua.eval("DID").values()), "the act with no press round it did nothing")

    said = dev_load(lua, [("WowCompanion/Style.lua", NEW_STYLE), ("WowCompanion/Private.lua", "local _, ns = ...\nns.x = 1\n")])
    want(not said[0] and lua.eval("PAGE_DRAWS()") == ("old 1", None), "failed batch rolled back: %s" % said)
    want(any(line.startswith("x1 Interface\\AddOns\\WowCompanion\\Private.lua:2:") and "private table" in line for line in said[1:]),
         "the private table's refusal names the file and line: %s" % said)

    # a fight runs nothing and says so; past its due nothing runs and nothing is said
    g.HELD = "the player is in a fight"
    said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true")])
    want(said == [False, "the player is in a fight"] and not g.RAN, "a fight runs nothing: %s" % said)
    g.HELD = None
    said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true")], due=999)
    want(said == [] and not g.RAN, "past its due nothing runs: %s" % said)

    bad = dict(previous=g.WCPreview.id, holder="A", preview="broken", build="stamp",
               changes=[dict(path="WowCompanion/Style.lua", text="error('apply')", installed="error('undo')")])
    reply = g.ASK(lua.table_from(dict(kind="ask", key="k", due=2000, dev_load=bad), recursive=True))
    want("RELOAD REQUIRED" in reply and "undo" in reply, "report an incomplete rollback")
    said = dev_load(lua, [("WowCompanion/Style.lua", "RAN = true")])
    want("RELOAD REQUIRED" in said[1] and not g.RAN, "incomplete rollback blocks further edits")

    for p in problems:
        print("PROBLEM " + p)
    print("preview: dev_load runs a file as the addon's own, %d problem(s)" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
