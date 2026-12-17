-- PC status owns the ordered list. A slot stays the key of its history,
-- draft and model when moved, pinned, closed or restored.
local DEFAULTS = { [""] = "Main", l1 = "Two", l2 = "Three", r1 = "Four", r2 = "Five", quick = "Six" }

WC.Conversations = {
	pins = { l1 = "l1", l2 = "l2", r1 = "r1", r2 = "r2", quick = "quick" },
	archived = {},
	list = { "", "l1", "l2", "r1", "r2", "quick" },
	DICTATION = "say",
	MAX_NAME = 16, -- the companion keeps no more
}

-- the name in a command to the PC and in the audit: "main" for ""
function WC.Conversations.Wire(slot)
	return (slot == nil or slot == "") and "main" or slot
end

local C = WC.Conversations

-- Install one snapshot before notifying any status listeners. Each Talk hold
-- keeps its own references to the list and shortcuts it started with.
function C.Apply(settings)
	if not (settings and settings.agents) then return end
	local list, pins = {}, {}
	for i, a in ipairs(settings.agents) do
		local slot = a.slot == "main" and "" or a.slot
		list[i] = slot
		settings["dev_load_" .. a.slot] = a.devLoad
		if a.pin and a.pin ~= "" then pins[a.pin] = slot end
	end
	C.list, C.pins, C.archived = list, pins, settings.archived
end

-- The Agent says at its load that it holds the conversations; without it (a
-- dictation install leaves it out) every talk press is dictation.
local K = WC.Kept("Conversations")
function C.Serve() K.served = true end
function C.Served() return K.served == true end

function C.List() return C.list end
function C.Pins() return C.pins end
function C.Pin(key) return C.pins[key] end

if WC.Link and WC.Link.OnStatus then WC.Link.OnStatus(C.Apply) end

function C.Edit(action, slot, arg)
	local text = "set tab_" .. action .. " " .. C.Wire(slot)
	WowCompanion_Strip.Command(text .. (arg and " " .. arg or ""), function(read)
		if not read then WC.Say(WC.Link.Unheard() or "The companion did not read the conversation change.") end
	end)
end

function C.New()
	local settings = WC.Link.Settings()
	if not settings or WC.Link.Unheard() then return WC.Say(WC.Link.Unheard() or "Waiting for settings.") end
	if not settings.nextSlot then return WC.Say("All conversation IDs are in use. Restore an archived chat.") end
	C.Edit("new", settings.nextSlot)
end

function C.Index(slot)
	for i, id in ipairs(C.list) do if slot == id then return i end end
end

-- Each contributor owns one section. Keep its controls on reorder and bind
-- their order to the live directory, independent of status listener order.
function C.SettingsRows(section, prefix, base, add)
	local mounted = {}
	local function sync()
		for slot, key in pairs(mounted) do
			if not C.Index(slot) then
				WC.SettingsPage.Remove(section, key)
				mounted[slot] = nil
			end
		end
		for _, slot in ipairs(C.list) do
			if not mounted[slot] then
				local key = prefix .. C.Wire(slot)
				mounted[slot] = key
				add(slot, key, function() return base + (C.Index(slot) or 0) end)
			end
		end
	end
	sync()
	WC.Module(prefix):On("COMPANION_STATUS", function(inbox)
		if inbox.settings and inbox.settings.agents then WC.AfterCombat(sync) end
	end)
end

-- the name a player reads
function WC.Conversations.Label(slot)
	local a = C.Agent(slot)
	return a and a.name or DEFAULTS[slot or ""] or tostring(slot)
end

function WC.Conversations.Agent(slot)
	local settings = WC.Link and WC.Link.Settings and WC.Link.Settings()
	local wire = WC.Conversations.Wire(slot)
	for _, agent in ipairs(settings and settings.agents or {}) do
		if agent.slot == wire then return agent end
	end
end

function WC.Conversations.Effort(value)
	if value == "" then return "Auto" end
	local label = value:sub(1, 1):upper() .. value:sub(2)
	return (label:gsub("|", "||"))
end

function WC.Conversations.ModelTitle(agent)
	local full = agent.full ~= "" and agent.full or "Default"
	local title = (agent.label or agent.cli) .. " · " .. full
	return (title:gsub("|", "||"))
end

function WC.Conversations.ModelName(agent)
	if not agent then return "Not reported" end
	local name = agent.short or agent.cli
	if agent.model == "" and agent.label then name = agent.label .. " " .. name end
	name = WC.Clip(name:gsub("|", "||"), 20)
	if agent.effort then name = name .. " (" .. WC.Conversations.Effort(agent.effort) .. ")" end
	return name
end

function WC.Conversations.SetAgent(slot, cli, model, effort)
	local value = cli .. " " .. (model == "" and "-" or model)
	if effort then value = value .. " " .. (effort == "" and "-" or effort) end
	WowCompanion_Strip.Command("set agent_cli_" .. WC.Conversations.Wire(slot) .. " " .. value, function(read)
		if not read then WC.Say(WC.Link.Unheard() or "The companion did not read the model change.") end
	end)
end

-- `name` for `slot`, through the companion; "" gives back the default. Its next
-- status carries it (COMPANION_STATUS on the bus), or why not (said here), as
-- does a command it never read.
function WC.Conversations.Rename(slot, name)
	WowCompanion_Strip.Command(("set name_%s %s"):format(WC.Conversations.Wire(slot), strtrim(tostring(name or ""))),
		function(read)
			if read then return end
			WC.Say(("%s: not renamed, %s"):format(WC.Conversations.Label(slot),
				WC.Link.Unheard() or "the companion did not read it"))
		end)
end

WC.Module("Conversations"):On("COMPANION_ANSWER", function(inbox)
	local refused = type(inbox.set) == "table" and inbox.set
	if refused and (tostring(refused.key):find("^name_") or tostring(refused.key):find("^agent_") or tostring(refused.key):find("^tab_")) then
		WC.Say(tostring(refused.error))
	end
end)
