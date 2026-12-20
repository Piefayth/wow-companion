-- Agent files declare their saved keys as they load, before ADDON_LOADED.
-- Keep the declarations across dev-load so reloading this file alone preserves them.
local K = WC.Kept("Agent/Store")
K.viewSlot = K.viewSlot or ""
K.owned = K.owned or {}

local S = {}

function S.Ready()
	return type(WowCompanionAgentDB) == "table"
end

function S.Own(key)
	K.owned[key] = true
	local function get()
		if S.Ready() then return WowCompanionAgentDB[key] end
	end
	local function set(value)
		if S.Ready() then WowCompanionAgentDB[key] = value end
	end
	return get, set
end

function S.OwnTable(key)
	local get, set = S.Own(key)
	local function edit()
		local t = get()
		if type(t) ~= "table" then
			t = {}
			set(t)
		end
		return t
	end
	local function read()
		return get() or {}
	end
	return edit, read
end

-- Preparing a reply can fail. Only a committed reply replaces the log.
local getLog, setLog = S.Own("log")
S.Log = function() return getLog() or {} end
S.SetLog = setLog

local editBlocked, readBlocked = S.OwnTable("blocked")
S.Blocked = readBlocked

WC.Saved("WowCompanion_Agent", "WowCompanionAgentDB", nil, function(db)
	for key in pairs(db) do
		if not K.owned[key] then db[key] = nil end
	end
end)

function S.AddBlocked(event, addon, func)
	local list = editBlocked()
	local last = list[#list]
	local what = ("%s called %s"):format(tostring(addon), tostring(func))
	if last and last.what == what and last.event == event then
		last.count, last.at = (last.count or 1) + 1, time()
	else
		list[#list + 1] = { at = time(), event = event, what = what, count = 1, combat = InCombatLockdown() or nil }
		while #list > 20 do table.remove(list, 1) end
	end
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
