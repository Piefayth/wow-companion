local C = HarvestChecklist
local Cl = C.Claims
local errs = {}
local function need(cond, msg) if not cond then errs[#errs + 1] = msg end end

-- Real packed Quest 29 (Trial of the Lake — underwater shrine in Moonglade 1450)
local qo29 = Cl.QuestObjectives(29)
need(qo29 ~= nil, "quest 29 missing QuestObjectives")
need(qo29 and qo29.completed and qo29.completed.points[1450], "quest 29 missing completed spot on Moonglade 1450")
need(qo29 and #qo29.itemUses > 0 and qo29.itemUses[1].points[1450], "quest 29 missing item_uses spot on Moonglade 1450")
local secs29 = C.BookZoneModel.questSections(29)
local where29 = {}
for _, s in ipairs(secs29) do
	if s.label == "Where" then
		for _, r in ipairs(s.rows) do where29[#where29 + 1] = r end
	end
end
local hasUsed, hasEnded = false, false
for _, r in ipairs(where29) do
	if r.name and r.name:find("used here", 1, true) and r.map == 1450 then hasUsed = true end
	if r.name and r.name:find("Event ended here", 1, true) and r.map == 1450 then hasEnded = true end
end
need(hasUsed, "quest 29 Where section missing separate 'used here' row on map 1450")
need(hasEnded, "quest 29 Where section missing separate 'Event ended here' row on map 1450")

-- Real packed Quest 4921 (Lost in Battle — Mankrik at Crossroads 520,316 vs Beaten Corpse at 493,503 + gossip)
local qo4921 = Cl.QuestObjectives(4921)
need(qo4921 and qo4921.ticks[1] and qo4921.ticks[1].points[1413], "quest 4921 missing objective tick on Barrens 1413")
local pt = qo4921 and qo4921.ticks[1] and qo4921.ticks[1].points[1413][1]
need(pt and pt.y > 450, "quest 4921 tick spot should be at Beaten Corpse (y > 450)")
local secs4921 = C.BookZoneModel.questSections(4921)
local hasAdvanced, hasGossip = false, false
for _, s in ipairs(secs4921) do
	if s.label == "Where" then
		for _, r in ipairs(s.rows) do
			if r.name and r.name:find("counter advanced here", 1, true) and r.map == 1413 then hasAdvanced = true end
		end
	end
	if s.label == "Actions" then
		for _, r in ipairs(s.rows) do
			if r.key and r.key:find("cq:gossip:n10668:", 1, true) then hasGossip = true end
		end
	end
end
need(hasAdvanced, "quest 4921 Where section missing 'counter advanced here' row on Barrens 1413")
need(hasGossip, "quest 4921 Actions section missing gossip actor n10668 (Beaten Corpse)")

-- Real packed Quest 214 (Red Silk Bandanas — giver in Westfall 1436, instance objective has gains without open-world spot)
local qo214 = Cl.QuestObjectives(214)
need(qo214 and qo214.ticks[1] and qo214.ticks[1].gains > 0, "quest 214 missing objective tick gains")
local secs214 = C.BookZoneModel.questSections(214)
local hasInstTick = false
for _, s in ipairs(secs214) do
	if s.label == "Where" then
		for _, r in ipairs(s.rows) do
			if r.name and r.name:find("counter advanced here", 1, true) and r.map ~= 1436 then hasInstTick = true end
		end
	end
end
need(hasInstTick, "quest 214 Where section should not point at giver's Westfall map 1436")

-- Objective ID preserved on quest cache objectives (Quest 2: Sharptalon's Claw, startItem + objectiveId)
local q2 = Cl.Quest(2)
need(q2 and q2.objectives[1] and q2.objectives[1].objectiveId == 379945, "quest 2 missing objectiveId 379945")

-- The quest page must not confuse instructions, the giver and the recipient.
local function section(q, key)
	for _, s in ipairs(C.BookZoneModel.questSections(q)) do
		if s.part == key then return s.rows, s.label, s.right end
	end
	return {}
end
local function mentions(q, key, words)
	for _, r in ipairs(section(q, key)) do
		if (r.name or ""):find(words, 1, true) then return true end
	end
end
need(mentions(8283, "instructions", "Vish Kozus"), "Deathclasp: missing written instructions")
need(mentions(8283, "description", "Watchtower"), "Deathclasp: missing location in description")
for q, id in pairs({[1125]=13220, [8280]=15191, [5961]=11878}) do
	local found
	local rows, title = section(q, "handed-in-at")
	need(title == "Turn in to", "observed recipient not presented plainly for " .. q)
	for _, r in ipairs(rows) do
		if r.dest and r.dest.place.key == "npc:" .. id then found = true end
	end
	need(found, "missing observed recipient for " .. q)
end
local ready = C.Ready
C.Ready = function() return false end
local pending = section(8320, "handed-in-at")[1]
need(pending and not pending.dest and pending.name == C.BookFormat.PENDING, "premature answer while reading journal")
C.Ready = function() return true end
for q, id in pairs({[8320]=15270, [7926]=14828}) do
	local rows, title, status = section(q, "handed-in-at")
	local r = rows[1]
	need(title == "Possible recipient" and status == "Not confirmed" and #rows == 1
		and r.dest and r.dest.place.key == "npc:" .. id, "missing reviewed lead for " .. q)
	need(#PROVIDED.compendium.thing("quest", q).turnins == 0, "lead escaped into recorded hand-ins")
end
local zone = C.BookZoneModel
zone.possibleRecipients[987653] = { 15270, 14828, 99999999 }
local options, title = section(987653, "handed-in-at")
need(title == "Possible recipients" and #options == 2 and options[1].dest and options[2].dest
	and options[1].dest.place.key ~= options[2].dest.place.key, "multiple leads not independently browsable")
zone.possibleRecipients[987653] = nil
local quest = Cl.Quest(8320)
local old = quest.enders
quest.enders = { {npc=15270}, {npc=15270} }
local confirmed, label = section(8320, "handed-in-at")
need(label == "Turn in to" and #confirmed == 1 and confirmed[1].dest.place.key == "npc:15270",
	"new observations must replace leads and deduplicate")
quest.enders = old
local dungeon, heading = section(4867, "handed-in-at")
need(heading == "Turn in inside" and #dungeon == 1 and dungeon[1].dest.place.key == "instance:229"
	and dungeon[1].right == "Recipient unknown" and not dungeon[1].name:find("hidden"), "dungeon without a speaker")
local unknown = section(8283, "handed-in-at")
need(#unknown == 1 and unknown[1].name == "Recipient unknown" and not unknown[1].dest, "unverified external IDs linked")
local beforeIndex, beforeText = C_QuestLog.GetLogIndexForQuestID, GetQuestLogQuestText
local index, calls = 9, 0
C_QuestLog.GetLogIndexForQuestID = function(q) if q == 987654 then return index end end
GetQuestLogQuestText = function(i)
	calls = calls + 1
	if i == 9 then return "A note.", "Take this to Mira." end
end
need(mentions(987654, "instructions", "Mira"), "live log without a cached definition")
local missing = section(987654, "handed-in-at")
need(#missing == 1 and missing[1].kind == "fact" and not missing[1].dest and missing[1].name == "Recipient unknown",
	"prose alone must give a read-only unknown, not an observed recipient")
C.Ready = ready
index, calls = 0, 0
need(#section(987654, "instructions") == 0 and calls == 0, "stale log instructions after removal")
C_QuestLog.GetLogIndexForQuestID, GetQuestLogQuestText = beforeIndex, beforeText
return errs
