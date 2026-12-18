local C = HarvestChecklist
local Cl = C.Claims
local errs = {}
local function need(cond, msg) if not cond then errs[#errs + 1] = msg end end

-- General Angerforge (encounter 236, BRD 230, boss 9033) + Angerforge's Battle Axe (11816) roll at threshold 2
local enc236 = Cl.Encounter(236)
need(enc236 and enc236.name == "General Angerforge" and enc236.map == 230, "encounter 236 missing client name or map 230")
need(enc236 and enc236.pulls > 0 and enc236.kills > 0 and enc236.runs > 0, "encounter 236 missing pulls/kills/runs")
need(enc236 and #enc236.sameRun > 0 and #enc236.bosses > 0, "encounter 236 missing sameRun or bosses")

local rkeys = Cl.ItemRolls(11816)
need(#rkeys > 0, "Angerforge's Battle Axe 11816 missing from ItemRolls")
local itemSecs = C.BookItemModel.claimItemSections(11816)
local hasRollSec = false
for _, s in ipairs(itemSecs) do
	if s.way == "roll" and s.label:find("Rolled in", 1, true) then
		for _, r in ipairs(s.rows) do
			if r.dest and r.dest.place.key == "encounter:236" then hasRollSec = true end
		end
	end
end
need(hasRollSec, "item 11816 page missing 'Rolled in' section pointing to encounter:236 (General Angerforge)")

-- Encounter 236 page shows instance, bosses, sameRun wing, and rolled loot with 11816
local esecs = C.BookZoneModel.encounterSections(236)
local hasBoss, hasSame, hasRolled = false, false, false
for _, s in ipairs(esecs) do
	if s.label == "Bosses" and #s.rows > 0 then hasBoss = true end
	if s.label == "Same run (wing)" and #s.rows > 0 then hasSame = true end
	if s.label:find("Rolled loot", 1, true) then
		for _, r in ipairs(s.rows) do
			if r.link and r.link.item == 11816 then hasRolled = true end
		end
	end
end
need(hasBoss and hasSame and hasRolled, "encounter 236 page missing Bosses, Same run, or Rolled loot 11816")

-- Scarlet Monastery (instance 189): multiple wings via sameRun + hidden quest 1051
local inst189 = Cl.Instance(189)
need(inst189 and inst189.name == "Scarlet Monastery", "instance 189 missing client Map name")
local isecs189 = C.BookZoneModel.instanceSections(189)
local wingSecs, hasHidden189 = 0, false
for _, s in ipairs(isecs189) do
	if s.label:find("^Wing %d+ bosses$") then wingSecs = wingSecs + 1 end
	if s.label == "Quests inside (NPC hidden)" and #s.rows > 0 then hasHidden189 = true end
end
need(wingSecs >= 2, "Scarlet Monastery 189 should split into >=2 wings via sameRun, got " .. wingSecs)
need(hasHidden189, "Scarlet Monastery 189 missing hidden quests section")

-- Quest 3802 (Dark Iron Legacy — Shadowforge Key): hidden turn-in inside BRD (230)
local hq3802 = Cl.HiddenQuest(3802)
need(hq3802 and #hq3802.takes > 0 and hq3802.takes[1].instance == 230, "quest 3802 missing hidden turn-in in BRD 230")
local qsecs3802 = C.BookZoneModel.questSections(3802)
local hasBrdTurnin = false
for _, s in ipairs(qsecs3802) do
	if s.label == "Turn in inside" then
		for _, r in ipairs(s.rows) do
			if r.dest and r.dest.place.key == "instance:230" then hasBrdTurnin = true end
		end
	end
end
need(hasBrdTurnin, "quest 3802 Turn in inside missing Blackrock Depths (instance:230) door")
return errs
