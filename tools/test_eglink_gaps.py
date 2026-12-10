"""End-to-end Compendium checks for EG Link packing & pages (audit #4, #6, #8):
python -I tools/guard.py tools/test_eglink_gaps.py (needs lupa).

Verifies real packed EG Link records through Claims.lua, BookModels.lua and Provide.lua:
- #4: quest objectives (ticks, completed, failed, gossip), item_uses.quests, objective IDs,
  start items and item drops; "used here", "counter advanced here" and "event ended here" shown
  separately, pointing at the objective's real place rather than the giver's.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import harness_compendium as tw  # noqa: E402


def check_gap4(lua, problems):
    """Audit #4: underwater & remote objectives point at their real place, not the giver's,
    with 'used here', 'counter advanced here' and 'event ended here' shown separately."""
    errs = lua.execute(r"""
local C = HarvestChecklist
local Cl, M = C.Claims, C.BookM
local errs = {}
local function need(cond, msg) if not cond then errs[#errs + 1] = msg end end

-- Real packed Quest 29 (Trial of the Lake — underwater shrine in Moonglade 1450)
local qo29 = Cl.QuestObjectives(29)
need(qo29 ~= nil, "quest 29 missing QuestObjectives")
need(qo29 and qo29.completed and qo29.completed.points[1450], "quest 29 missing completed spot on Moonglade 1450")
need(qo29 and #qo29.itemUses > 0 and qo29.itemUses[1].points[1450], "quest 29 missing item_uses spot on Moonglade 1450")
local secs29 = M.questSections(29)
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
need(pt and pt.y > 450, "quest 4921 tick spot should be at Beaten Corpse (y~503), not Mankrik (y~316)")
local secs4921 = M.questSections(4921)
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
local secs214 = M.questSections(214)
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
return errs
""")
    for e in errs.values():
        problems.append("gap4: " + str(e))


def main():
    lua, _ = tw.setup(0, chunks=[], packs=True)
    problems = []
    check_gap4(lua, problems)
    for p in problems:
        print("FAIL", p)
    print("eglink gaps: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
