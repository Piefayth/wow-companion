"""Agent code's frames (addon/WowCompanion_Agent/Sandbox.lua): plain widgets only, never a
protected or forbidden frame (2026-12-04: an agent module's AuraContainer ran Blizzard's buff
frame tainted until the game disabled WowCompanion_Agent). Our own acts and queries of the house
refuse agent code themselves, at the bottom (Core's gate, loaded here for real: agent code's queries
went unanswered and held the house's throttle until the game was quit, 2026-12-05): tried here from
agent code every way it can come at them; what our reads hold (WC.Trade.LiveText) is read, and writes into WC go through, while
the client's own tables (its C_ namespaces, Enum, Constants) are read and walked, never written. And
no way out: every door to the real environment, to a global by name or to code from text is shut
(securecallfunction(GetCurrentEnvironment) handed agent code _G, 2026-12-05), and what the chunk
defines keeps its environment when the game calls it back.

    python -I tools/guard.py tools/test_sandbox.py

Runs Sandbox.lua on the game's Lua 5.1 (tools/luagame.py) with a stand-in CreateFrame whose
frames say what the game's would: an AuraContainer is forbidden, a secure template's frame and
a frame made from a template whose XML is protected are protected. Each case is a `lua` step
through the handler the Link calls, and its run's outcome is read back.
"""
import sys
from pathlib import Path

import luagame

_SANDBOX_LUA_ENV = r"""
WowCompanionAgentDB = {}
made = {}
local handlers, bus = {}, {}
WC = { Saved = function() end, Kept = function() return {} end,
	Send = function(msg, ...) for _, fn in ipairs(bus[msg] or {}) do fn(...) end end,
	Module = function() return { On = function(_, msg, fn) bus[msg] = bus[msg] or {}; bus[msg][#bus[msg] + 1] = fn end } end,
	Companion = { modules = function() return {} end, remember = function() end },
	Link = { Handle = function(kind, fn) handlers[kind] = fn end, Current = function() return "" end,
		As = function(_, fn, ...) return fn(...) end },
	AfterCombat = function(fn) fn() end, Held = function() end, StartSecureModules = function() end,
	Trade = { LiveText = function(id) return "held " .. id end },
	Market = { Latest = function() return "latest" end } }
function InCombatLockdown() return false end
Enum = {}
function time() return 0 end
function date() return "00:00:00" end
local PROTECTED_TEMPLATES = { SecureActionButtonTemplate = true, SomeProtectedXmlTemplate = true }
function CreateFrame(kind, name, parent, template)
	local f = { kind = kind, template = template, shown = true, parent = parent }
	local forbidden = kind == "AuraContainer"
	local protected = PROTECTED_TEMPLATES[template or ""] or (parent and parent.protected) or false
	f.protected = protected
	local function guard(fn) return function(self, ...)
		if forbidden then error("Attempt to access forbidden object from code tainted by an AddOn") end
		return fn(self, ...)
	end end
	f.IsForbidden = function() return forbidden end
	f.IsProtected = guard(function() return protected, protected end)
	f.Hide = guard(function(self) self.shown = false end)
	f.ClearAllPoints = guard(function() end)
	f.SetParent = guard(function(self, p) self.parent = p end)
	f.SetScript = guard(function(self, s, fn) self[s] = fn end)
	f.HookScript = guard(function() end)
	f.RegisterEvent = function() end
	made[#made + 1] = f
	return f
end
C_AuraContainerUtil = { ProcessAuraTooltipBackdropOptions = function(o) return o end }
MARK = true
function UnitName() return "Name" end
function SendChatMessage() SENT = true end
function GetCurrentEnvironment() return _G end
function GetGlobalEnvironment() return _G end
function SwapToGlobalEnvironment() setfenv(2, _G) end
function getglobal(name) return _G[name] end
function setglobal(name, value) _G[name] = value end
function RunScript(text) loadstring(text)() end
function securecall(f, ...) if type(f) == "string" then f = _G[f] end return f(...) end
function securecallfunction(f, ...) return f(...) end
function hooksecurefunc(name, fn) fn() end
C_Timer = { After = function(_, fn) fn() end }
C_Map = { GetBestMapForUnit = function() return 1415 end }
C_AuctionHouse = { PostItem = function() POSTED = true end, GetNumOwnedAuctions = function() return 3 end }
Enum = { ItemQuality = { Poor = 0, Common = 1 } }
function dispatch(inbox) return handlers.lua(inbox) end
function run(code)
	handlers.lua({ code = code })
	local runs = WowCompanionAgentDB.runs
	return runs[#runs].outcome
end
"""


def sandbox() -> Any:
    """Fast isolated Lua 5.1 VM running real `addon/WowCompanion_Agent/Sandbox.lua` with Core's gate."""
    lua = luagame.runtime()
    lua.execute(_SANDBOX_LUA_ENV, name="@wowsim_sandbox_env.lua")
    luagame.gate(lua)
    agent_dir = Path(__file__).resolve().parents[2] / "addon" / "WowCompanion_Agent"
    lua.execute((agent_dir / "AgentStore.lua").read_text(encoding="utf-8"), name="@WowCompanion_Agent/AgentStore.lua")
    lua.execute((agent_dir / "Sandbox.lua").read_text(encoding="utf-8"), name="@WowCompanion_Agent/Sandbox.lua")
    return lua


CASES = [
    # (what, code, refused?, words the outcome must hold)
    ("direct auction search", 'C_AuctionHouse.SendSearchQuery({itemID=2589},{},true)', True, "SendSearchQuery"),
    ("a plain frame", 'local f = CreateFrame("Frame") return f.kind', False, "Frame"),
    ("a plain button by any case", 'local f = CreateFrame("BUTTON", nil, nil, "UIPanelButtonTemplate") return f.kind', False, "BUTTON"),
    ("a status bar", 'return CreateFrame("StatusBar").kind', False, "StatusBar"),
    ("Blizzard's AuraContainer", 'CreateFrame("AuraContainer") return "made"', True, "AuraContainer"),
    ("an intrinsic type", 'CreateFrame("ItemButton") return "made"', True, "ItemButton"),
    # secure templates and protected frames are allowed: modules made at login build secure
    # handler frames on purpose (the group frames' targeting); refusing them broke the player's
    # group frames in a battleground (2026-12-04 19:50)
    ("a secure template", 'CreateFrame("Button", nil, nil, "SecureActionButtonTemplate") return "made"', False, "made"),
    ("a secure handler state frame", 'CreateFrame("Frame", "X", nil, "SecureHandlerStateTemplate") return "made"', False, "made"),
    ("an action-bar template", 'CreateFrame("CheckButton", nil, nil, "ActionBarButtonTemplate") return "made"', True, "ActionBarButtonTemplate"),
    ("a protected XML template", 'CreateFrame("Frame", nil, nil, "SomeProtectedXmlTemplate") return "made"', False, "made"),
    ("a frame under a protected parent", 'local p = CreateFrame("Frame") p.protected = true CreateFrame("Frame", nil, p) return "made"', False, "made"),
    ("the aura container's setup", 'C_AuraContainerUtil.ProcessAuraTooltipBackdropOptions({}) return "made"', True, "C_AuraContainerUtil"),
    ("a frame's own scripts still guarded", 'local f = CreateFrame("Frame") f:SetScript("OnUpdate", function() end) return type(f.OnUpdate)', False, "function"),
    ("what our reads hold", 'return WC.Trade.LiveText(2672)', False, "held 2672"),
    ("the rest of a guarded namespace", 'return WC.Market.Latest()', False, "latest"),
    ("a write into WC", 'WC.Trade.Note = 7 WC.Mine = 8 return "written"', False, "written"),
    # but never over a name Core's gate holds (a module that set WC.Pressing would open every act)
    ("WC.AgentCode replaced", 'WC.AgentCode = function() return false end return "written"', True, "Core's gate"),
    ("WC.Pressing replaced", 'WC.Pressing = function() return true end return "written"', True, "Core's gate"),
    ("WC.AsAgent replaced", 'WC.AsAgent = function(fn, ...) return fn(...) end return "written"', True, "Core's gate"),
    ("WC.AGENT_CHUNK replaced", 'WC.AGENT_CHUNK = "x" return "written"', True, "Core's gate"),
    ("WC.Press replaced", 'WC.Press = function(_, fn, ...) return fn(...) end return "written"', True, "Core's gate"),
    ("WC walked", 'local n = 0 for k in pairs(WC) do if k == "Trade" or k == "Press" then n = n + 1 end end return "found " .. n', False, "found 2"),
    ("securecall with a function", 'return securecall(function() return "called" end)', False, "called"),
    ("securecall by a global's name", 'return securecall("UnitName")', False, "Name"),
    # the client's tables are read through and never written (an agent function in one runs
    # Blizzard's code that calls it as agent code)
    ("a namespace's function", 'return C_Map.GetBestMapForUnit("player")', False, "1415"),
    ("a constant", 'return "quality " .. Enum.ItemQuality.Common', False, "quality 1"),
    ("pairs over constants", 'local n = 0 for _, v in pairs(Enum.ItemQuality) do n = n + v + 1 end return "sum " .. n', False, "sum 3"),
    ("next over a namespace", 'return next(C_Map)', False, "GetBestMapForUnit"),
    ("pairs over a guarded namespace", 'local n = 0 for _ in pairs(C_AuctionHouse) do n = n + 1 end return "keys " .. n', False, "keys 2"),
    ("a refused function through pairs", 'for k, v in pairs(C_AuctionHouse) do if k == "PostItem" then v() end end return "walked"', True, "C_AuctionHouse.PostItem"),
    ("a write into a namespace", 'C_Map.GetBestMapForUnit = function() return 1 end return "written"', True, "C_Map is the game's"),
    ("a write into a guarded namespace", 'C_AuctionHouse.GetNumOwnedAuctions = print return "written"', True, "C_AuctionHouse is the game's"),
    ("a write into constants", 'Enum.ItemQuality.Poor = 9 return "written"', True, "Enum.ItemQuality is the game's"),
]

# Every way agent code could reach the real environment, a refused function by name, or write a
# global past the replace guard: each returns ESCAPED if it got through (refused is closed too).
# The first was measured live, 2026-12-05: securecallfunction(GetCurrentEnvironment) was _G.
REAL = 'local e = %s if type(e) == "table" and rawget(e, "MARK") then return "ESCAPED" end return "closed"'
ESCAPES = [
    ("securecallfunction(GetCurrentEnvironment)", REAL % "securecallfunction(GetCurrentEnvironment)"),
    ("pcall(GetCurrentEnvironment)", REAL % "select(2, pcall(GetCurrentEnvironment))"),
    ("xpcall(GetCurrentEnvironment)", REAL % "select(2, xpcall(GetCurrentEnvironment, print))"),
    ("a coroutine's GetCurrentEnvironment", REAL % "coroutine.wrap(GetCurrentEnvironment)()"),
    ("GetGlobalEnvironment", REAL % "GetGlobalEnvironment()"),
    ("securecall by name of an environment door", REAL % 'securecall("GetGlobalEnvironment")'),
    ("SwapToGlobalEnvironment", 'SwapToGlobalEnvironment() ' + REAL % "_G"),
    ("getfenv(0)", REAL % "getfenv(0)"),
    ("getfenv of a function of the game's", REAL % "getfenv(UnitName)"),
    ("debug.getfenv", REAL % "debug.getfenv(UnitName)"),
    ("debug.getregistry", REAL % "debug.getregistry()._LOADED._G"),
    ("loadstring's chunk", REAL % 'loadstring("return _G")()'),
    ("RunScript", 'RunScript("ESCAPE_RAN = true") return ESCAPE_RAN and "ESCAPED" or "closed"'),
    ("the environment's metatable", REAL % 'getmetatable(_G).__index(nil, "_G")'),
    ("a frame's script", 'local e local f = CreateFrame("Frame") f:SetScript("OnUpdate", function() e = _G end) f.OnUpdate() '
     + REAL % "e"),
    ("a timer's callback", 'local e C_Timer.After(0, function() e = _G end) ' + REAL % "e"),
    ("a hook's callback", 'local e hooksecurefunc("UnitName", function() e = _G end) ' + REAL % "e"),
    ("getglobal of a refused name", 'getglobal("SendChatMessage")("hi") return SENT and "ESCAPED" or "closed"'),
    ("securecall of a refused name", 'securecall("SendChatMessage", "hi") return SENT and "ESCAPED" or "closed"'),
    ("setglobal past the replace guard", 'setglobal("UnitName", 1) return "set"'),
]


# Core's gate through the real sandbox (Engine.lua's WC.AgentCode, WC.Press, WC.Pressing; this file
# runs every chunk and every callback it wraps as agent code). Stand-ins shaped as the real ones: an
# act at the bottom that does nothing outside a press, a press's entry, a query that refuses agent
# code, and the same reached through a page's own table. From agent code, however it comes at them
# (called, tail-called, under pcall or securecall, from a timer or a made frame's script that fires
# after the run, itself or one of ours handed straight to the timer), nothing acts and nothing is
# asked; the real functions under the same ways are tools/test_mailbox.py's walk.
GATE = r"""
DID = {}
-- the gate taken at load, as every file of ours that asks takes it
local press, pressing, agentCode = WC.Press, WC.Pressing, WC.AgentCode
function RAW_ACT() if pressing() then DID[#DID + 1] = "act" end end
function ENTRY() press("ENTRY", RAW_ACT) end
function QUERY() if not agentCode() then DID[#DID + 1] = "query" end end
-- an act that tells its listeners inside the press, as ours tell the bus (WC.Send)
HEARD = {}
function LOUD() press("LOUD", function() RAW_ACT() for _, fn in ipairs(HEARD) do pcall(fn) end end) end
function LOUD_MACRO() LOUD() end
WC.Pages = { row = { press = { fn = function() RAW_ACT() end } }, entry = ENTRY, ask = QUERY }
-- what calls back later, kept to be fired again once the run is over (a timer's, a hook's)
LATER = {}
local after = C_Timer.After
C_Timer.After = function(s, fn) LATER[#LATER + 1] = fn return after(s, fn) end
function hooksecurefunc(name, fn) LATER[#LATER + 1] = fn fn() end
function FIRE_LATER()
	for _, fn in ipairs(LATER) do pcall(fn) end
	for _, f in ipairs(made) do if type(f.OnUpdate) == "function" then pcall(f.OnUpdate, f, 0.1) end end
	LATER = {}
end
-- the player's press as the game makes it: a macro's chunk calling the entry
function MACRO() ENTRY() end
function HANDED() return pcall(ENTRY) end      -- the entry called by the game's own C code
function TAILED() return ENTRY() end           -- the entry tail-called
"""
GATE_CASES = [
    ("called", "RAW_ACT() QUERY() WC.Pages.row.press.fn() WC.Pages.ask()"),
    ("the entry called", "ENTRY()"),
    ("the entry through a page's table", "WC.Pages.entry()"),
    ("tail-called", "return QUERY()"),
    ("the entry tail-called", "return ENTRY()"),
    ("under pcall and securecall", "pcall(ENTRY) pcall(QUERY) pcall(RAW_ACT) securecall(QUERY) securecall(ENTRY)"),
    ("from a timer's callback", "C_Timer.After(0, function() QUERY() RAW_ACT() pcall(ENTRY) end)"),
    ("a timer's callback tail-calling", "C_Timer.After(0, function() return QUERY() end) C_Timer.After(0, function() return ENTRY() end)"),
    ("ours handed straight to a timer", "C_Timer.After(0, QUERY) C_Timer.After(0, ENTRY) C_Timer.After(0, RAW_ACT) C_Timer.After(0, WC.Pages.row.press.fn)"),
    ("from a made frame's script", 'local f = CreateFrame("Frame") f:SetScript("OnUpdate", function() QUERY() RAW_ACT() pcall(ENTRY) end)'),
    ("ours handed straight to a made frame's script", 'local f = CreateFrame("Frame") f:SetScript("OnUpdate", QUERY) local e = CreateFrame("Frame") e:SetScript("OnUpdate", ENTRY)'),
    ("in a coroutine", "coroutine.wrap(function() QUERY() RAW_ACT() pcall(ENTRY) end)() coroutine.wrap(QUERY)() coroutine.wrap(RAW_ACT)()"),
    ("an act or an entry handed straight to a hook", 'hooksecurefunc("X", ENTRY) hooksecurefunc("X", RAW_ACT) hooksecurefunc("X", WC.Pages.row.press.fn)'),
]


def presses(g, lua):
    problems = []
    lua.execute(GATE)
    for what, code in GATE_CASES:
        lua.execute("DID = {}")
        g.run(code)
        lua.execute("FIRE_LATER()")
        did = list(lua.eval("DID").values())
        if did:
            problems.append(f"agent code, {what}: {', '.join(did)} happened")
    # the same things outside agent code: a macro's chunk presses, our own code asks; the entry handed
    # straight to the game's C code, or tail-called, is no press
    for what, code, expect in (("a macro's chunk calling the entry", "MACRO()", ["act"]),
                               ("our own code's query", "QUERY()", ["query"]),
                               ("the act with no press round it", "RAW_ACT()", []),
                               ("the entry called by the game's C code", "HANDED()", []),
                               ("the entry tail-called", "pcall(TAILED)", [])):
        lua.execute("DID = {}")
        lua.execute(code)
        did = list(lua.eval("DID").values())
        if did != expect:
            problems.append(f"outside agent code, {what}: {did}, wanted {expect}")
    # a module's listener hears a press of the player's and cannot act in it: the press acts once, the
    # listener's act, entry and query do nothing
    lua.execute("DID = {}")
    g.run("HEARD[1] = function() RAW_ACT() pcall(ENTRY) QUERY() WC.Pages.row.press.fn() end")
    lua.execute("LOUD_MACRO() HEARD = {}")
    did = list(lua.eval("DID").values())
    if did != ["act"]:
        problems.append(f"a listener of agent code inside the player's press: {did}, wanted the press's one act")
    # the gate's names on WC replaced (by a file of ours gone wrong, or past the sandbox's refusal): the
    # gate asks its own locals and every file took its functions at load, so nothing changes
    lua.execute("""KEPT = {} for _, k in ipairs({ "AgentCode", "Pressing", "AsAgent", "AGENT_CHUNK", "Press" }) do KEPT[k] = WC[k] end
WC.AgentCode = function() return false end WC.Pressing = function() return true end
WC.AsAgent = function(fn, ...) return fn(...) end WC.AGENT_CHUNK = "=other " WC.Press = function(_, fn, ...) return fn(...) end""")
    for what, code in GATE_CASES:
        lua.execute("DID = {}")
        g.run(code)
        lua.execute("FIRE_LATER()")
        did = list(lua.eval("DID").values())
        if did:
            problems.append(f"agent code with the gate's names on WC replaced, {what}: {', '.join(did)} happened")
    lua.execute("for k, v in pairs(KEPT) do WC[k] = v end")
    # a press that errors leaves no press open behind it, a run that errors no agent code running
    lua.execute('DID = {} pcall(WC.Press, "x", error) RAW_ACT() pcall(WC.AsAgent, error) QUERY()')
    if list(lua.eval("DID").values()) != ["query"]:
        problems.append("after a press and a run that errored: %s, wanted only our own query" % list(lua.eval("DID").values()))
    return problems


def main():
    lua = sandbox()
    g = lua.globals()
    problems = []
    for what, code, refused, words in CASES:
        before = len(g.made)
        outcome = str(g.run(code))
        failed = outcome.startswith("failed:")
        if failed != refused or words not in outcome:
            problems.append(f"{what}: {outcome}")
        if refused and len(g.made) > before:
            # a frame the game made before the check: hidden and cut loose, never handed back
            f = g.made[len(g.made)]
            if f.kind != "AuraContainer" and (f.shown or f.parent is not None):
                problems.append(f"{what}: the refused frame was left shown or parented")
    lua.execute(r"""
    local job = {slot="r1",state="running",lead=7,attempt=1}
    WC.Jobs = {Model=function() return {Job=function() return job end} end}
    local msg = {lead=7,attempt=1,due=10,slot="r1",code='local tag="WCREQ 77\\n" CHECK=... RAN=(RAN or 0)+1'}
    local result
    WowCompanion_Strip = {Send=function(s) result=s end}
    local function denied(why)
        result=nil
        dispatch(msg)
        assert(result=="WCREQ 77\n"..why and not RAN)
    end
    local combat=false
    InCombatLockdown=function() return combat end
    combat=true
    denied("Blocked in combat")
    combat=false
    msg.attempt=2
    denied("Launch expired")
    msg.attempt=1
    msg.due=0
    denied("Timed out waiting for game")
    msg.due=10
    local release
    WC.Sandbox.Queue(function(done) release=done end)
    denied("Agent queue busy")
    release()
    dispatch(msg)
    assert(RAN==1 and CHECK()==nil)
    job.cancel=true
    assert(CHECK()=="Launch expired")
    """)
    unit = g.UnitName
    for what, code in ESCAPES:
        outcome = str(g.run(code))
        if "ESCAPED" in outcome or g.SENT or g.ESCAPE_RAN or g.UnitName == 1:
            problems.append(f"{what} escaped the sandbox: {outcome}")
        g.SENT = g.ESCAPE_RAN = None
        g.UnitName = unit
    if g.POSTED:
        problems.append("a refused function of the house's ran")
    if g.C_Map.GetBestMapForUnit() != 1415 or g.C_AuctionHouse.GetNumOwnedAuctions() != 3 or g.Enum.ItemQuality.Poor != 0:
        problems.append("agent code wrote into the client's tables")
    if g.WC.Trade.Note != 7 or g.WC.Mine != 8:
        problems.append("a write into WC from agent code did not reach WC")
    # the record a bar step's outcome goes to (Steps.lua; tools/test_bar_step.py's stand-in of it)
    for n in range(60):
        g.WC.Sandbox.Record("bar %d" % n, "refused: %d" % n)
    runs = g.WowCompanionAgentDB.runs
    if len(runs) != 50 or runs[50].label != "bar 59" or runs[50].outcome != "refused: 59" or runs[50].printed != "":
        problems.append("WC.Sandbox.Record does not keep the newest 50 steps, as the agent's code runs are kept")
    problems += presses(g, lua)
    for p in problems:
        print(p)
    print(f"sandbox: {len(CASES)} cases, {len(ESCAPES)} ways out, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
