-- Where the player is and with whom, as it changes: an "instance" record (H.Instance: its
-- type, map and difficulty) when an instance is entered or left or its difficulty changes,
-- and a "group" record (H.Company: its size, and whether a raid) when a group is joined, left
-- or changes size. The session header holds both at each chunk's start (Journal.lua), so a
-- record is read under the header's state as the lines after it changed it: an instance or a
-- group entered mid-chunk no longer reads as its chunk's start (the audit, M8 and M9: a chunk
-- headed open world and alone ended inside Alterac Valley in a group of 40). A group joined or
-- an instance left can move the character to another layer (tools/harvest.py's `layered`
-- begins a stretch at each).
local H = Harvest

local FIELDS = { instance = { "type", "id", "difficulty" }, group = { "size", "raid" } }
local held = {} -- kind -> its state as the header or the last record gave it

local function note(kind, now)
	local was = held[kind]
	held[kind] = now
	if not was then return end
	for _, name in ipairs(FIELDS[kind]) do
		if was[name] ~= now[name] then
			local rec = { kind = kind }
			for _, field in ipairs(FIELDS[kind]) do rec[field] = now[field] end
			H.Write(rec)
			return
		end
	end
end

H.On("Company", function(rec)
	if rec.kind ~= "session" then return end
	held.instance = { type = rec.instance, id = rec.iid, difficulty = rec.difficulty }
	held.group = { size = rec.group, raid = rec.raid }
end)

local function instance() note("instance", H.Instance()) end
local function group() note("group", H.Company()) end

H.Events("Company", {
	PLAYER_ENTERING_WORLD = instance,
	ZONE_CHANGED_NEW_AREA = instance,
	PLAYER_DIFFICULTY_CHANGED = instance,
	GROUP_ROSTER_UPDATE = group,
})
