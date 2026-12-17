"""A fast isolated Lua 5.1 runtime for addon/WowCompanion_Agent/Sandbox.lua with Core's gate and
stand-in frames (tools/test_sandbox.py, src/mcp/live/tests.rs)."""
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


def sandbox_runtime():
    """Fast isolated Lua 5.1 VM running real `addon/WowCompanion_Agent/Sandbox.lua` with Core's gate."""
    lua = luagame.runtime()
    lua.execute(_SANDBOX_LUA_ENV, name="@wowsim_sandbox_env.lua")
    luagame.gate(lua)
    agent_dir = Path(__file__).resolve().parents[2] / "addon" / "WowCompanion_Agent"
    lua.execute((agent_dir / "AgentStore.lua").read_text(encoding="utf-8"), name="@WowCompanion_Agent/AgentStore.lua")
    lua.execute((agent_dir / "Sandbox.lua").read_text(encoding="utf-8"), name="@WowCompanion_Agent/Sandbox.lua")
    return lua
