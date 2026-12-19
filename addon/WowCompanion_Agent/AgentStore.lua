-- WowCompanion_Agent: sole owner of SavedVariables (WowCompanionAgentDB) and
-- session-wide handles kept across dev-load (WC.Kept("Agent/Store")). Loaded first so
-- every sibling file depends strictly downward with zero raw DB or frame reads.

-- Retired/moved top-level keys discarded once at load (panels moved to
-- WowCompanionPanelsDB; windowSize/windowScale moved to WowCompanionWindowDB;
-- the rest belonged to retired Agent UI/chord features).
local RETIRED = {
	"panels", "windowSize", "windowScale", "windowFontScale",
	"frameLook", "wellStyle", "convLook", "focusGlow", "offers",
	"viewSlot", "windowCombat", "contextSize",
	"chords", "chordsFixed", "chordStats", "chordMisses",
}
WC.Saved("WowCompanion_Agent", "WowCompanionAgentDB", nil, RETIRED)

local K = WC.Kept("Agent/Store")
K.viewSlot = K.viewSlot or ""

local S = {}

function S.Ready()
	return type(WowCompanionAgentDB) == "table"
end

function S.Get(key)
	if type(WowCompanionAgentDB) ~= "table" then return nil end
	return WowCompanionAgentDB[key]
end

function S.Set(key, value)
	if type(WowCompanionAgentDB) ~= "table" then return end
	WowCompanionAgentDB[key] = value
end

function S.Table(key)
	if type(WowCompanionAgentDB) ~= "table" then return {} end
	local t = WowCompanionAgentDB[key]
	if type(t) ~= "table" then
		t = {}
		WowCompanionAgentDB[key] = t
	end
	return t
end

function S.Log()
	return S.Get("log") or {}
end

function S.SetLog(entries)
	S.Set("log", entries)
end

function S.Blocked()
	return S.Get("blocked") or {}
end

function S.AddBlocked(event, addon, func)
	local list = S.Table("blocked")
	local last = list[#list]
	local what = ("%s called %s"):format(tostring(addon), tostring(func))
	if last and last.what == what and last.event == event then
		last.count, last.at = (last.count or 1) + 1, time()
	else
		list[#list + 1] = { at = time(), event = event, what = what, count = 1, combat = InCombatLockdown() or nil }
		while #list > 20 do table.remove(list, 1) end
	end
end

function S.UnreadSet()
	return S.Table("unread")
end

function S.EngineLabel(slot)
	local agent = WC.Conversations.Agent(slot)
	return agent and (agent.label or agent.cli) or "Claude"
end

-- Modules.lua loads after the agent files and before PLAYER_LOGIN.
function S.Modules()
	return WowCompanion_DiskModules and WowCompanion_DiskModules.code or {}
end

function S.ModuleRevision()
	return WowCompanion_DiskModules and WowCompanion_DiskModules.rev or 0
end

function S.ViewSlot()
	return K.viewSlot
end

function S.SetViewSlot(slot)
	K.viewSlot = slot or ""
end

function S.ConvAnchor(slot)
	local w = WC.WindowStore.Built()
	return w and w.convButtons and (slot == K.viewSlot and w.convTitle or w.convButtons[slot]) or nil
end

function S.SetTabMark(fn)
	K.tabMark = fn
end

function S.TabMark(key)
	if K.tabMark then return K.tabMark(key) end
end

function S.SetConversationHandler(fn)
	K.setConversation = fn
end

function WowCompanion_ViewSlot()
	return K.viewSlot
end

function WowCompanion_SetConversation(slot)
	if K.setConversation then return K.setConversation(slot) end
	K.viewSlot = slot or ""
end

WC.AgentStore = S
