local C = HarvestChecklist
local Cl, B = C.Claims, C.Book
local errs = {}
local function need(cond, msg) if not cond then errs[#errs + 1] = msg end end

local function payouts(id) return PROVIDED.compendium.thing("quest", id).payouts end
local ti8467 = payouts(8467)
need(ti8467 and #ti8467.obs >= 1, "quest 8467 missing turn_ins observations")
local saw576 = false
for _, o in ipairs(ti8467 and ti8467.obs or {}) do
	for _, r in ipairs(o.rep) do
		if r.faction == 576 and r.change == 50 and r.to and o.repFrom == "event" and o.xp == 566 and o.money == 0 then saw576 = true end
	end
end
need(saw576, "quest 8467 missing 566 XP and +50 Timbermaw Hold rep via event")

local ti77 = payouts(77)
local sawLegacy = false
for _, o in ipairs(ti77 and ti77.obs or {}) do
	if o.legacy and o.diplomat == 5 and o.race == "Skyborne" and o.money == 6600 then sawLegacy = true end
end
need(sawLegacy, "quest 77 missing withLegacy Diplomat 5 Skyborne observation")

local function evidence(id)
	local rows = {}
	for _, s in ipairs(C.BookZoneModel.questHowSections(id)) do
		for _, row in ipairs(s.rows) do rows[row.key] = row.note or row.right end
	end
	return rows
end
for _, id in ipairs({1, 17}) do
	local q, rows = Cl.Quest(id), evidence(id)
	need(q.build == 24 and #q.reputation > 0, "missing quest definition rewards for " .. id)
	need(not Cl.TurnIn(id) and not payouts(id), "definition created a turn-in for " .. id)
	need(rows["qhow:reputation"] and not rows["qhow:turnin"], "wrong reward credit for " .. id)
end
local rows = evidence(8467)
need(Cl.Quest(8467).build == 20 and Cl.TurnIn(8467).build == 22, "quest 8467 mixed reward builds")
need(rows["qhow:rep:576"] == "Tier 3" and rows["qhow:reputation"], "quest 8467 missing listed reward")
need(rows["cq:ti:1"] and rows["cq:ti:1"] ~= "" and rows["qhow:turnin"], "quest 8467 missing recorded payouts")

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
	if q.quest == 8467 then has8467 = q.rewards[1].amount == 50 and #q.obs == 2 end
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
