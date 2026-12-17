"""Our save files stay loadable, and modules' data lives in a save of its own
(python -I tools/guard.py tools/test_saveguard.py; needs `pip install lupa`).

The game reads a save file back as one Lua 5.1 chunk, which holds at most 262,142 distinct
constants: past it nothing of the file loads (a module's saved queue made the game load none of
Core's settings, 2026-12-04). This loads the real save block of addon/WowCompanion/Engine.lua
(WC.Saved, WC.SaveConstants and the logout guard) and addon/WowCompanion_Agent/ModuleSaves.lua
under Lua 5.1 on a stand-in of the game's frames, and checks:
  1. WC.SaveConstants agrees with Lua 5.1's own compiler: a table written as the game writes it
     loads exactly when the count is within the limit (random tables either side of it);
  2. settings requested before the save loads keep their identity and get their saved values.
     At logout the guard drops oversized module data, names the module in a problem and keeps
     small modules and conversations.
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ENGINE = os.path.join(ROOT, "addon", "WowCompanion", "Engine.lua")
SAVES = os.path.join(ROOT, "addon", "WowCompanion_Agent", "ModuleSaves.lua")

GAME = r"""
WC = {}
PROBLEMS = {}
function WC.Problem(text) PROBLEMS[#PROBLEMS + 1] = text end
FRAMES = {}
LISTENERS = {}
function CreateFrame()
	local f = { events = {}, scripts = {} }
	function f:RegisterEvent(e)
		if self.events[e] then return end
		self.events[e] = true
		LISTENERS[e] = LISTENERS[e] or {}
		LISTENERS[e][#LISTENERS[e] + 1] = self
	end
	function f:UnregisterEvent(e)
		if not self.events[e] then return end
		self.events[e] = nil
		local list = LISTENERS[e]
		if list then
			for i = 1, #list do
				if list[i] == self then table.remove(list, i) break end
			end
		end
	end
	function f:SetScript(k, fn) self.scripts[k] = fn end
	FRAMES[#FRAMES + 1] = f
	return f
end
LOADING = {}
LOADED = {}
C_AddOns = {
	IsAddOnLoaded = function(name)
		return not not (LOADED[name] or LOADING[name]), not not LOADED[name]
	end,
}
function FIRE(event, ...)
	if event == "ADDON_LOADED" then
		local name = ...
		LOADING[name] = nil
		LOADED[name] = true
	end
	local list = LISTENERS[event]
	if not list then return end
	local snap = {}
	for i = 1, #list do snap[i] = list[i] end
	for _, f in ipairs(snap) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
function CopyTable(t)
	local o = {}
	for k, v in pairs(t) do o[k] = type(v) == "table" and CopyTable(v) or v end
	return o
end
geterrorhandler = function() return error end
unpack = unpack or table.unpack
"""


def save_block():
    text = open(ENGINE, encoding="utf-8").read()
    start = text.index("\t-- An addon's own saved table")
    end = text.index("\nend\n", start)
    # (the block's kept tables, as the top of Engine.lua's block makes them)
    return ("do\nlocal E = WC.Kept('Engine')\nlocal function kept(key) E[key] = E[key] or {} return E[key] end\n"
            + text[start:end] + "\nend\n")


def serialize(name, value):
    """A saved global as the game writes it: an array's positions bare, every other key bracketed."""
    out = []

    def lit(v):
        if isinstance(v, str):
            return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
        if isinstance(v, bool):
            return "true" if v else "false"
        return repr(v)

    def walk(t):
        out.append("{\n")
        if isinstance(t, list):
            for v in t:
                walk(v) if isinstance(v, (dict, list)) else out.append(lit(v))
                out.append(",\n")
        else:
            for k, v in t.items():
                out.append("[" + lit(k) + "] = ")
                walk(v) if isinstance(v, (dict, list)) else out.append(lit(v))
                out.append(",\n")
        out.append("}")

    out.append(name + " = ")
    walk(value)
    out.append("\n")
    return "".join(out)


def fresh():
    lua = luagame.runtime(unpack_returned_tuples=False)
    lua.execute(GAME)
    lua.execute(save_block())
    return lua


def main():
    problems = 0
    rng = random.Random(int(sys.argv[1]) if len(sys.argv) > 1 else random.randrange(1 << 30))
    lua = fresh()
    limit = lua.eval("WC.SAVE_LIMIT")
    compiles = lua.eval("function(s) return loadstring(s) ~= nil end")
    to_lua = lua.eval("function(s) local f = loadstring(s) f() end")
    count = lua.eval("function(name) return WC.SaveConstants(name) end")

    # 1. the counter against the compiler, either side of the limit
    for target in (limit - 2, limit - 1, limit, limit + 1, limit + 3000):
        n_kv = rng.randrange(0, 2000)
        keyed = {f"k{i}": f"v{i}" for i in range(n_kv)}
        shared = {f"s{i}": 7 for i in range(rng.randrange(0, 50))}  # 7 counted once
        used = 1 + 2 * n_kv + (len(shared) + 1 if shared else 0) + 4  # the name, k/v, keys + 7, the four keys below
        arr = [100000 + i for i in range(max(0, target - used))]
        value = {"keyed": keyed, "shared": shared, "arr": arr, "flag": True}
        text = serialize("SaveProbe", value)
        ok = compiles(text)
        if ok:
            to_lua(text)
            n = count("SaveProbe")
        else:
            n = None
        expect = target <= limit
        if ok != expect:
            print(f"1: {target} constants planned: compiles {ok}, expected {expect}")
            problems += 1
        if ok and n != target:
            print(f"1: SaveConstants says {n}, the table holds {target}")
            problems += 1

    # 2. settings before load and the guard at logout
    lua = fresh()
    lua.execute(open(SAVES, encoding="utf-8").read())
    lua.execute("""
		EARLY = WC.Settings("Kept", { a = 1, c = 4 })
		WowCompanionModulesDB = { Kept = { a = 2, b = 3 } }
		WowCompanionAgentDB = { conv = "hello" }
		FIRE("ADDON_LOADED", "WowCompanion_Agent")
		LOGOUT_ORDER = {}
		local packer = CreateFrame()
		packer:RegisterEvent("PLAYER_LOGOUT")
		packer:SetScript("OnEvent", function()
			LOGOUT_ORDER[#LOGOUT_ORDER + 1] = "packer"
			local packed = {}
			for i = 1, WC.SAVE_SAFE + 10 do packed[i] = 2000000 + i end
			WowCompanionModulesDB.LatePacker = { packed = packed }
		end)
		-- wrap guardFrame's OnEvent to record when it runs relative to packer
		local guardFrame = FRAMES[1]
		local guardOnEvent = guardFrame.scripts.OnEvent
		guardFrame:SetScript("OnEvent", function(self, event, ...)
			if event == "PLAYER_LOGOUT" then LOGOUT_ORDER[#LOGOUT_ORDER + 1] = "guard" end
			return guardOnEvent(self, event, ...)
		end)
		local big = {}
		for i = 1, WC.SAVE_SAFE + 10 do big[i] = 1000000 + i end
		WowCompanionModulesDB.Hoarder = { queue = big }
		FIRE("PLAYER_ENTERING_WORLD")
		FIRE("PLAYER_LOGOUT")
	""")
    checks = {
        "settings keep their early table": "WC.Settings('Kept') == EARLY",
        "saved values override defaults": "EARLY.a == 2 and EARLY.b == 3 and EARLY.c == 4",
        "guard ran after module packer on PLAYER_LOGOUT": "table.concat(LOGOUT_ORDER, ',') == 'packer,guard'",
        "the late packer's oversized data dropped": "WowCompanionModulesDB.LatePacker == nil",
        "the hoarder's data dropped": "WowCompanionModulesDB.Hoarder == nil",
        "the small module kept": "WowCompanionModulesDB.Kept ~= nil",
        "the conversations kept": "WowCompanionAgentDB.conv == 'hello'",
        "a problem names it": "PROBLEMS[1] and (PROBLEMS[1]:find('Hoarder') ~= nil or PROBLEMS[1]:find('LatePacker') ~= nil)",
        "the save now fits": "WC.SaveConstants('WowCompanionAgentDB', 'WowCompanionModulesDB') <= WC.SAVE_SAFE",
    }
    for what, expr in checks.items():
        if not lua.eval(expr):
            print("2:", what, list(lua.eval("PROBLEMS").values()))
            problems += 1

    fresh().execute("""
        WC.Saved("Broken", "BrokenDB", function() error("packer failed") end)
        WC.Saved("Healthy", "HealthyDB", function() cleaned = true end)
        WC.SaveConstants = function() return WC.SAVE_SAFE + 1 end
        FIRE("PLAYER_ENTERING_WORLD")
        FIRE("PLAYER_LOGOUT")
        assert(cleaned)
        assert(table.concat(PROBLEMS, "\\n"):match("Broken[^\\n]*packer failed"))
    """)

    # 3. a save named while its addon is still loading waits for ADDON_LOADED; one named after
    # ADDON_LOADED is made at once without queuing in saved[addon]; another addon's waits
    late = fresh().execute("""
        LOADING["WowCompanion_Travel"] = true
        WC.Saved("WowCompanion_Travel", "EarlyDB")
        local early_waited = EarlyDB == nil
        EarlyDB = { kept = 1 }
        FIRE("ADDON_LOADED", "WowCompanion_Travel")
        WC.Saved("WowCompanion_Travel", "LateDB")
        WC.Saved("WowCompanion_Travel", "EarlyDB")
        WC.Saved("NotYetLoaded", "WaitingDB")
        return early_waited, type(LateDB), EarlyDB.kept, WaitingDB == nil, WC.Kept("Engine").saved["WowCompanion_Travel"] == nil
    """)
    if tuple(late) != (True, "table", 1, True, True):
        print("3: loading/late/early/other save came out", tuple(late))
        problems += 1

    # 4. dev-load into a session booted on an older Engine.lua: ADDON_LOADED already fired before
    # this save block ran, so C_AddOns.IsAddOnLoaded is the only record; a newly named save is made
    # at once without queuing and keeps its identity on a second run
    upgrade = luagame.runtime(unpack_returned_tuples=False)
    upgrade.execute(GAME)
    upgrade.execute('FIRE("ADDON_LOADED", "WowCompanion_Travel")')
    upgrade.execute(save_block())
    res = upgrade.execute("""
        WC.Saved("WowCompanion_Travel", "WowCompanionGroundDB")
        local first = WowCompanionGroundDB
        if type(first) == "table" then first[0] = "ok" end
        WC.Saved("WowCompanion_Travel", "WowCompanionGroundDB")
        return type(first), WowCompanionGroundDB == first, type(first) == "table" and first[0] or nil, WC.Kept("Engine").saved["WowCompanion_Travel"] == nil
    """)
    if tuple(res) != ("table", True, "ok", True):
        print("4: dev-load into pre-patch session came out", tuple(res))
        problems += 1

    print("saveguard:", "ok" if not problems else f"{problems} problems")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
