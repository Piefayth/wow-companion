"""Agent code's frames (addon/WowCompanion_Agent/Sandbox.lua): plain widgets only, never a
protected or forbidden frame (2026-12-04: an agent module's AuraContainer ran Blizzard's buff
frame tainted until the game disabled WowCompanion_Agent). And our own wrappers of what the
sandbox refuses are refused too: the house's queries (WC.Trade.Look, Browse: agent code's went
unanswered and held the house's throttle until the game was quit, 2026-12-05), the presses' and
the scan's; what our reads hold (WC.Trade.LiveText) is read, and writes into WC go through, while
the client's own tables (its C_ namespaces, Enum, Constants) are read and walked, never written. And
no way out: every door to the real environment, to a global by name or to code from text is shut
(securecallfunction(GetCurrentEnvironment) handed agent code _G, 2026-12-05), and what the chunk
defines keeps its environment when the game calls it back.

    python -I tools/test_sandbox.py

Runs Sandbox.lua on the game's Lua 5.1 (tools/luagame.py) with a stand-in CreateFrame whose
frames say what the game's would: an AuraContainer is forbidden, a secure template's frame and
a frame made from a template whose XML is protected are protected. Each case is a `lua` step
through the handler the Link calls, and its run's outcome is read back.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402

ROOT = os.path.dirname(HERE)
SANDBOX = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Sandbox.lua")

STAND_IN = r"""
WowCompanionAgentDB = {}
made = {}
local handlers = {}
WC = { Companion = { modules = function() return {} end, remember = function() end },
	Link = { Handle = function(kind, fn) handlers[kind] = fn end, Current = function() return "" end,
		As = function(_, fn, ...) return fn(...) end },
	AfterCombat = function(fn) fn() end, StartSecureModules = function() end,
	Trade = { Look = function() LOOKED = true end, Browse = function() LOOKED = true end,
		LiveText = function(id) return "held " .. id end },
	Market = { Scan = function() LOOKED = true end, Latest = function() return "latest" end } }
function InCombatLockdown() return false end
Enum = {}
function time() return 0 end
function date() return "00:00:00" end
-- the game's frames as far as this needs: protected and forbidden as the game makes them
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
-- the client's doors to its environment, as they answer a C caller: the real one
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
-- what calls agent code back from outside it: each at once, as a C caller would later
function hooksecurefunc(name, fn) fn() end
C_Timer = { After = function(_, fn) fn() end }
-- the client's own tables: a namespace, one with refused names, its constants
C_Map = { GetBestMapForUnit = function() return 1415 end }
C_AuctionHouse = { PostItem = function() POSTED = true end, GetNumOwnedAuctions = function() return 3 end }
Enum = { ItemQuality = { Poor = 0, Common = 1 } }
function run(code)
	handlers.lua({ code = code })
	local runs = WowCompanionAgentDB.runs
	return runs[#runs].outcome
end
"""

CASES = [
    # (what, code, refused?, words the outcome must hold)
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
    ("a look at the house through our wrapper", 'WC.Trade.Look(2672, print) return "sent"', True, "WC.Trade.Look"),
    ("a browse through our wrapper", 'WC.Trade.Browse({ words = "linen" }) return "sent"', True, "WC.Trade.Browse"),
    ("the scan through our wrapper", 'WC.Market.Scan() return "sent"', True, "WC.Market.Scan"),
    ("what our reads hold", 'return WC.Trade.LiveText(2672)', False, "held 2672"),
    ("the rest of a guarded namespace", 'return WC.Market.Latest()', False, "latest"),
    ("a write into WC", 'WC.Trade.Note = 7 WC.Mine = 8 return "written"', False, "written"),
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


# What of ours agent code may call though it reaches something the sandbox refuses: each with why
CALLABLE = {}


def functions(text):
    """Every named function of a Lua file of ours: name -> its lines (`function A.b(`, `local function
    c(`; its body runs to the `end` at its own indentation, as our files are written)."""
    out = {}
    lines = text.replace("\r\n", "\n").split("\n")
    for i, line in enumerate(lines):
        m = re.match(r"^(\s*)(?:local )?function ([\w.:]+)\(", line)
        if not m:
            continue
        indent, name = m.group(1), m.group(2)
        body = [line]
        if not re.search(r"\bend\s*$", line) or line.count("function") > line.count(" end"):
            for nxt in lines[i + 1:]:
                body.append(nxt)
                if nxt.startswith(indent + "end") and not nxt.startswith(indent + "\t"):
                    break
        out[name] = "\n".join(body)
    return out


def acting(text, seeds):
    """The functions of a file that reach a seed (a regex of what the sandbox refuses), themselves or
    through another function of the file; and a name assigned one that does (`T.Look = reads.Look`)."""
    fns = functions(text)
    hit = {name for name, body in fns.items() if re.search(seeds, body.split("\n", 1)[1] if "\n" in body else body.split(")", 1)[1])}
    changed = True
    while changed:
        changed = False
        for name, body in fns.items():
            if name in hit:
                continue
            inner = body.split("\n", 1)[1] if "\n" in body else body.split(")", 1)[1]
            if any(re.search(r"(?<![\w.:])" + re.escape(other) + r"\s*\(", inner) for other in hit):
                hit.add(name)
                changed = True
    for left, right in re.findall(r"(?m)^((?:[\w.]+,\s*)*[\w.]+)\s*=\s*([^\n]+)$", text):
        names, values = [x.strip() for x in left.split(",")], [x.strip() for x in right.split(",")]
        for name, value in zip(names, values):
            if re.fullmatch(seeds, value) or value in hit:
                hit.add(name)
    return hit


def presses(g):
    """The sandbox's refusals of our own code are held to the code, not to a list kept by hand: in
    Market's, Bags' and Core's files every function that reaches a call the sandbox refuses (a refused
    global, a refused member of C_AuctionHouse, a model's method that sends one, a refused wrapper of
    ours, or a tool page's press of its row) is found by reading them; each one agent code can name
    (a global, a member of WC.Trade or WC.Mail) must be refused by the sandbox, or stand in CALLABLE
    with why, and is run from agent code to see it refused. One added without its refusal fails here."""
    import glob
    problems = []
    text = open(SANDBOX, encoding="utf-8").read().replace("\r\n", "\n")
    refused = set(re.findall(r"(\w+) = true", text[text.index("local REFUSED = {"):text.index("local REFUSED_IN = {")]))
    members = set(re.findall(r"(\w+) = true", re.search(r"C_AuctionHouse = \{(.*?)\}", text, re.S).group(1)))
    ours = re.search(r"\n\tWC = \{(.*?)\n\}", text, re.S).group(1)
    refused_in = {ns: set(re.findall(r"(\w+) = true", body)) for ns, body in re.findall(r"(\w+) = \{([^{}]*)\}", ours)}
    # (a namespace refused whole, C_Mail, is refused for what it does and what it says alike: a reader of
    # ours through it is no act, so the names that are namespaces are no seeds)
    game = (r"(?<![\w.:])(?:" + "|".join(sorted(n for n in refused if not n.startswith("C_"))) + r")\b"
            + r"|(?:C_AuctionHouse|g\.ah)\.(?:" + "|".join(sorted(members)) + r")\b"
            + r"|WC\.(?:" + "|".join("%s\\.(?:%s)" % (ns, "|".join(sorted(v))) for ns, v in refused_in.items() if v) + r")\b"
            + r"|press\.fn\s*\(")
    market = os.path.join(ROOT, "addon", "WowCompanion_Market")
    # the models' methods that send: Trade.lua holds each model as a local
    models = {"purchase": "PurchaseModel.lua", "posting": "PostModel.lua", "reads": "ReadModel.lua"}
    sends = []
    for var, name in models.items():
        hit = acting(open(os.path.join(market, name), encoding="utf-8").read(), game)
        sends += [r"%s\.%s\b" % (var, h[2:]) for h in hit if h.startswith("m.")]
    if not sends:
        problems.append("no model method was found to send anything: the reading of the code is broken")
    seeds = game + "|" + "|".join(sends)
    found = {}
    for folder in ("WowCompanion_Market", "WowCompanion_Bags", "WowCompanion"):
        for path in glob.glob(os.path.join(ROOT, "addon", folder, "*.lua")):
            code = open(path, encoding="utf-8").read()
            prefix = {"Trade.lua": ("T.", "Trade"), "Mail.lua": ("M.", "Mail")}.get(os.path.basename(path))
            for name in acting(code, seeds):
                if re.fullmatch(r"WC[A-Z]\w*", name):
                    found[name] = None
                elif prefix and name.startswith(prefix[0]) and "." not in name[len(prefix[0]):]:
                    found[name[len(prefix[0]):]] = prefix[1]
    for must in ("WCAHBid", "WCToolPress", "CancelPurchase", "Send", "Delete", "AskBids", "LookItem"):
        if must not in found:
            problems.append(f"the reading of the code no longer finds {must}, which acts: the test reads nothing")
    for name, ns in sorted(found.items(), key=lambda kv: (kv[1] or "", kv[0])):
        said = f"WC.{ns}.{name}" if ns else name
        if said in CALLABLE:
            continue
        if not (name in refused_in.get(ns, ()) if ns else name in refused):
            problems.append(f"{said} reaches what the sandbox refuses and is not refused itself (Sandbox.lua, or CALLABLE here with why)")
            continue
        if ns:
            g.WC[ns] = g.WC[ns] or g.WC.Trade
            g.WC[ns][name] = g.WC[ns][name] or g.WC.Trade.Look
        outcome = str(g.run(f'{said}() return "ran"'))
        if not outcome.startswith("failed:"):
            problems.append(f"{said} ran from agent code: {outcome}")
    return problems


def main():
    lua = luagame.runtime()
    lua.execute(STAND_IN)
    lua.execute(open(SANDBOX, encoding="utf-8").read())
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
    if g.LOOKED:
        problems.append("a refused wrapper of ours ran")
    if g.WC.Trade.Note != 7 or g.WC.Mine != 8:
        problems.append("a write into WC from agent code did not reach WC")
    # the record a bar step's outcome goes to (Steps.lua; tools/test_bar_step.py's stand-in of it)
    for n in range(60):
        g.WC.Sandbox.Record("bar %d" % n, "refused: %d" % n)
    runs = g.WowCompanionAgentDB.runs
    if len(runs) != 50 or runs[50].label != "bar 59" or runs[50].outcome != "refused: 59" or runs[50].printed != "":
        problems.append("WC.Sandbox.Record does not keep the newest 50 steps, as the agent's code runs are kept")
    problems += presses(g)
    for p in problems:
        print(p)
    print(f"sandbox: {len(CASES)} cases, {len(ESCAPES)} ways out, {len(problems)} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
