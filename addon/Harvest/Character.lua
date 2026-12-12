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
-- - "gain": experience and reputation as they come (M22): xp, the points gained at each
--   PLAYER_XP_UPDATE (across a level-up: what the old level still needed, plus the new one's;
--   experience falls only at a level-up, so a fall is one even while UnitLevel still reads the
--   old level, which Polestar found it does at PLAYER_LEVEL_UP); pool and rested, the rested
--   pool before and after it (GetXPExhaustion; 0: none), so a reader tells the rested bonus
--   inside a kill's experience (the Fable audit's 3); rows, each faction's points changed since
--   the last read of the standings this session (read as above, so a fight holds them back to
--   its end). A gain names no kill or hand-in: the game ties none to it (the chat line that
--   would names the creature in text, and can come before the kill's event: Polestar holds a
--   tick 3 s for that), so it is written unpaired.
-- - "drunk": the character's drunkenness at each change the game tells it (the system message's
--   DRUNK_MESSAGE_SELF1-4 or DRUNK_MESSAGE_ITEM_SELF2-4, matched against the client's own strings,
--   nothing of the text kept): 0 sober, 1 tipsy, 2 drunk, 3 completely smashed. UnitLevel can
--   read a creature's level wrong while drunk (Wowhead Looter's guard; unmeasured on Forever: the
--   Fable audit's 13), so Units.lua writes H.drunk with each sighting; nil until the game has told
--   one this UI session (none is said at login).
local H = Harvest
local M = H.Model

local function row(rows, seen, d)
	local faction = d and H.Read("rep.faction", d.factionID)
	if not faction or seen[faction] then return end
	seen[faction] = true
	local reaction = H.Read("rep.reaction", d.reaction)
	if reaction then rows[#rows + 1] = { faction = faction, reaction = reaction, standing = H.Read("rep.standing", d.currentStanding) } end
end

local points = {} -- faction -> its points at the last read this session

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
	local gains = {}
	for _, r in ipairs(rows) do
		local was = points[r.faction]
		if r.standing and was and r.standing ~= was then gains[#gains + 1] = { faction = r.faction, delta = r.standing - was } end
		if r.standing then points[r.faction] = r.standing end
	end
	if #gains > 0 then
		table.sort(gains, function(a, b) return a.faction < b.faction end)
		H.Write({ kind = "gain", rows = gains })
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

H.On("Character", function(rec)
	if rec.kind == "session" then calm() end
end)

-- the rested pool: GetXPExhaustion gives none (nil) when there is no pool
local function pool()
	local rested = GetXPExhaustion()
	if rested == nil then return 0 end
	return H.Read("xp.rested", rested)
end

local xp, xpMax, xpLevel, xpPool -- at the last PLAYER_XP_UPDATE
local function experience()
	local now, max, level = H.Read("xp", UnitXP("player")), H.Read("xp.max", UnitXPMax("player")), H.Read("xp.level", UnitLevel("player"))
	if not (now and max and level) then
		xp = nil
		return
	end
	local rested = pool()
	local gain
	if xp and (now < xp or level == xpLevel + 1) then
		-- a level-up: what the old level still needed, plus the new one's
		gain = xpMax - xp + now
		level = math.max(level, xpLevel + 1)
	elseif xp and level == xpLevel then
		gain = now - xp
	end
	local was = xpPool
	xp, xpMax, xpLevel, xpPool = now, max, level, rested
	if gain and gain > 0 then H.Write({ kind = "gain", xp = gain, pool = was, rested = rested }) end
end

-- the game's drunk messages as patterns, by the state each tells
local DRUNK = {}
local function said(state, text)
	if type(text) ~= "string" then return end
	local pattern = "^" .. text:gsub("[%%%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", ".+") .. "$"
	DRUNK[#DRUNK + 1] = { pattern = pattern, state = state }
end
for i = 1, 4 do said(i - 1, _G["DRUNK_MESSAGE_SELF" .. i]) end
for i = 2, 4 do said(i - 1, _G["DRUNK_MESSAGE_ITEM_SELF" .. i]) end
local function drunk(text)
	text = H.Read("drunk.text", text)
	if type(text) ~= "string" then return end
	for _, d in ipairs(DRUNK) do
		if text:find(d.pattern) then
			if H.drunk ~= d.state then
				H.drunk = d.state
				H.Write({ kind = "drunk", degree = d.state })
			end
			return
		end
	end
end

H.Events("Character", {
	CHAT_MSG_SYSTEM = drunk,
	PLAYER_LOGIN = experience,
	PLAYER_XP_UPDATE = experience,
	UPDATE_FACTION = calm,
	PLAYER_LEVEL_UP = function(level)
		H.Write({ kind = "level", level = H.Read("level", level) })
	end,
})
