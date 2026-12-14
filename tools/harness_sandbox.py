"""Isolated agent capabilities shared by the Lua and MCP tests."""
import os
import luagame

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SANDBOX = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Sandbox.lua")

STAND_IN = r"""
WowCompanionAgentDB = {}
made = {}
local handlers = {}
WC = { Companion = { modules = function() return {} end, remember = function() end },
	Link = { Handle = function(kind, fn) handlers[kind] = fn end, Current = function() return "" end,
		As = function(_, fn, ...) return fn(...) end },
	AfterCombat = function(fn) fn() end, Held = function() end, StartSecureModules = function() end,
	Trade = { LiveText = function(id) return "held " .. id end },
	Market = { Latest = function() return "latest" end } }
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
function dispatch(inbox) return handlers.lua(inbox) end
function run(code)
	handlers.lua({ code = code })
	local runs = WowCompanionAgentDB.runs
	return runs[#runs].outcome
end
"""

def sandbox():
    lua = luagame.runtime()
    lua.execute(STAND_IN)
    luagame.gate(lua)
    lua.execute(open(SANDBOX, encoding="utf-8").read())
    return lua
