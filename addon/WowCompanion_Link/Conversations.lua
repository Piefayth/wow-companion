-- The conversations, as the PC keys them (src: voice::Slot): "" is Main, then
-- l1, l2, r1, r2 (each picked by its chord held with the talk button) and quick.
-- Dictation is "say", no conversation. The one list in game, in Link: the Agent
-- and Link read it from here. Each has the name the player gives it (Rename, from
-- its menu or an agent's step), which the companion keeps in its settings
-- (`name_main`, `name_l2`...: src/settings_page.rs, with these defaults) and
-- shows in its status; unset, the default (Main, Two, Three, Four, Five, Six).
--   WC.Conversations, WC.Conversations.Label(slot), .Rename(slot, name)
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
	if refused and tostring(refused.key):find("^name_") then WC.Say(tostring(refused.error)) end
end)
