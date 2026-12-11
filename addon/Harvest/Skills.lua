-- The professions' ranks as they change: a "skill" record (its skill line and rank) each time a
-- profession's rank differs from what the session header or the last record held
-- (SKILL_LINES_CHANGED: a skill-up, a profession learned). The header holds every rank at
-- each chunk's start (Journal.lua's prof), so a gather, a catch or a craft is read under the
-- rank it was made at, never its chunk's starting one (the audit, M16: Cooking went 5 to 59 and
-- Fishing 1 to 8 between two headers). A profession dropped writes nothing.
local H = Harvest

local held -- { [skill line] = rank }, from the header and the records since

H.On("Skills", function(rec)
	if rec.kind ~= "session" then return end
	held = {}
	for line, rank in pairs(type(rec.prof) == "table" and rec.prof or {}) do held[line] = rank end
end)

H.Events("Skills", {
	SKILL_LINES_CHANGED = function()
		if not held then return end
		H.Professions(function(line, rank)
			if held[line] ~= rank then
				held[line] = rank
				H.Write({ kind = "skill", line = line, rank = rank })
			end
		end)
	end,
})
