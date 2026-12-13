-- The conversations, as the PC keys them (src: voice::Slot): "" is Main, then
-- l1, l2, r1, r2 (each picked by its chord held with the talk button) and quick.
-- Dictation is "say", no conversation. The one list in game, in Link: the Agent
-- and Link read it from here. Each has the name the player gives it (Rename, from
-- its menu or an agent's step), which the companion keeps in its settings
-- (`name_main`, `name_l2`...: src/settings_page.rs, with these defaults) and
-- shows in its status; unset, the default (Main, Two, Three, Four, Five, Six).
-- Model choices and names both come from status. Only the PC commits edits.
local DEFAULTS = { [""] = "Main", l1 = "Two", l2 = "Three", r1 = "Four", r2 = "Five", quick = "Six" }

WC.Conversations = {
	-- in the order the window lists them
	list = { "", "l1", "l2", "r1", "r2", "quick" },
	DICTATION = "say",
	MAX_NAME = 16, -- the companion keeps no more
}

-- the name in a command to the PC and in the audit: "main" for ""
function WC.Conversations.Wire(slot)
	return (slot == nil or slot == "") and "main" or slot
end

-- the name a player reads
function WC.Conversations.Label(slot)
	local settings = WC.Link and WC.Link.Settings()
	local named = settings and settings["name_" .. WC.Conversations.Wire(slot)]
	return type(named) == "string" and named or DEFAULTS[slot or ""] or tostring(slot)
end

function WC.Conversations.Agent(slot)
	local settings = WC.Link.Settings()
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

function WC.Conversations.SetAgent(slot, field, value)
	local key = "agent_" .. field .. "_" .. WC.Conversations.Wire(slot)
	WowCompanion_Strip.Command("set " .. key .. (value ~= "" and " " .. value or ""), function(read)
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

WC.Module("Conversations"):On("COMPANION_STATUS", function(inbox)
	local refused = type(inbox.set) == "table" and inbox.set
	if refused and (tostring(refused.key):find("^name_") or tostring(refused.key):find("^agent_")) then
		WC.Say(tostring(refused.error))
	end
end)
