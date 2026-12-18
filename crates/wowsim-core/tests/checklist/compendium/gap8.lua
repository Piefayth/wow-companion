local C = HarvestChecklist
local Cl, B = C.Claims, C.Book
local errs = {}
local function need(cond, msg) if not cond then errs[#errs + 1] = msg end end

-- Timbermaw Hold (faction 576): Quest 8467 (Feathers for Nafien) measured +50 rep, 566 XP, event repFrom
local ti8467 = Cl.TurnIn(8467)
need(ti8467 and #ti8467.obs >= 1, "quest 8467 missing turn_ins observations")
local saw576 = false
for _, o in ipairs(ti8467 and ti8467.obs or {}) do
	for _, r in ipairs(o.rep) do
		if r.faction == 576 and r.change == 50 and r.to and o.repFrom == "event" then saw576 = true end
	end
end
need(saw576, "quest 8467 missing +50 Timbermaw Hold rep via event")

-- Quest 77 has withLegacy Diplomat 5 payout
local ti77 = Cl.TurnIn(77)
local sawLegacy = false
for _, o in ipairs(ti77 and ti77.obs or {}) do
	if o.legacy and o.diplomat == 5 and o.race == "Skyborne" then sawLegacy = true end
end
need(sawLegacy, "quest 77 missing withLegacy Diplomat 5 Skyborne observation")

-- Payout observations belong to the quest's evidence page.
local hasTurnin = false
for _, s in ipairs(C.BookZoneModel.questHowSections(8467)) do
	for _, row in ipairs(s.rows) do
		if row.key:match("^cq:ti:") and row.right ~= "" then hasTurnin = true end
	end
end
need(hasTurnin, "quest 8467 missing recorded payouts")

-- Creature 3381 (Southsea Brigand) has measured kill rep; Creature 3247 has measured kill XP
local cp3381 = Cl.CreaturePay(3381)
need(cp3381 and #cp3381.rep > 0, "creature 3381 missing creatures.rep")
local cp3247 = Cl.CreaturePay(3247)
need(cp3247 and #cp3247.xp > 0, "creature 3247 missing creatures.xp")

-- Fold a Harvest/Character.lua rep record and verify Provide.lua joins it with faction 576 payouts
local book = C.BookStore.book
B.Add(book, { kind = "rep", base = true, rows = { { faction = 576, reaction = 3, standing = -2490 } } }, 1700000000, "char1")
local prov = PROVIDED.compendium
need(prov and prov.standings and prov.faction, "Provide.lua missing compendium.standings or compendium.faction")
local st576 = prov.standings(576)
need(st576 and st576.harvest and st576.harvest.char1 and st576.harvest.char1.standing == -2490 and st576.harvest.char1.reaction == 3,
	"Provide.standings(576) missing Harvest standing -2490 reaction 3")
local fac576 = prov.faction(576)
need(fac576 and fac576.standing and fac576.standing.harvest.char1.standing == -2490, "Provide.faction(576) missing standing join")
local has8467 = false
for _, q in ipairs(fac576 and fac576.quests or {}) do
	if q.quest == 8467 then has8467 = true end
end
need(has8467, "Provide.faction(576) missing quest 8467")

-- Faction 576 page renders Quests (EG Link)
local fsecs = C.BookZoneModel.factionSections(576)
local hasFacQuests = false
for _, s in ipairs(fsecs) do
	if s.label == "Quests (EG Link)" and #s.rows > 0 then hasFacQuests = true end
end
need(hasFacQuests, "faction 576 page missing Quests (EG Link)")
return errs
