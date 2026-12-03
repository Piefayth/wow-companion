-- The character's level and standings (the session header's `character` says whose; the
-- header has the level at each chunk's start):
-- - "level": a level gained (PLAYER_LEVEL_UP), at once.
-- - "rep": the reputation standings as what changed since the journal last held them
--   (H.Held): every faction the first time (`base`), then each faction new or at another
--   reaction (a vendor's hostility follows it), with its points then. Read out of a fight at
--   each chunk's start and at UPDATE_FACTION: the reputation list as Blizzard's window reads
--   it (C_Reputation.GetFactionDataByIndex; a header holding a standing of its own counts),
--   and each faction held before by its ID, since a collapsed header hides its rows (counted:
--   rep.collapsed). Nothing is expanded or changed.
local H = Harvest
local M = H.Model

local function row(rows, seen, d)
	local faction = d and H.Read("rep.faction", d.factionID)
	if not faction or seen[faction] then return end
	seen[faction] = true
	local reaction = H.Read("rep.reaction", d.reaction)
	if reaction then rows[#rows + 1] = { faction = faction, reaction = reaction, standing = H.Read("rep.standing", d.currentStanding) } end
end

local function standings()
	local held = H.Held()
	local rows, seen = {}, {}
	for i = 1, C_Reputation.GetNumFactions() or 0 do
		local d = C_Reputation.GetFactionDataByIndex(i)
		if d and d.isHeader and d.isCollapsed then H.Count("rep.collapsed") end
		if d and (not d.isHeader or d.isHeaderWithRep) then row(rows, seen, d) end
	end
	for faction in pairs(held.rep or {}) do
		if not seen[faction] then row(rows, seen, C_Reputation.GetFactionDataByID(faction)) end
	end
	-- every character has a standing from its first login (a level 1's five, 2026-12-02): none
	-- is a list not loaded yet
	if #rows == 0 then
		H.Count("rep.none")
		return
	end
	local rec = M.Standings(held.rep, rows)
	if rec and H.Write(rec) then
		local kept = {}
		for faction, reaction in pairs(held.rep or {}) do kept[faction] = reaction end
		for _, r in ipairs(rows) do kept[r.faction] = r.reaction end
		held.rep = kept
	end
end
local calm = H.Calm(standings)

H.On(function(rec)
	if rec.kind == "session" then calm() end
end)

H.Events({
	UPDATE_FACTION = calm,
	PLAYER_LEVEL_UP = function(level)
		H.Write({ kind = "level", level = H.Read("level", level) })
	end,
})
