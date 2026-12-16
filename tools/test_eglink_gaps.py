"""End-to-end Compendium checks for player records and unverified reference gaps.
python -I tools/guard.py tools/test_eglink_gaps.py (needs lupa).

Verifies real packed EG Link records through Claims.lua, the Compendium models and Provide.lua:
- #4: quest objectives (ticks, completed, failed, gossip), item_uses.quests, objective IDs,
  start items and item drops; "used here", "counter advanced here" and "event ended here" shown
  separately, pointing at the objective's real place rather than the giver's.
- #6: boss encounters (DungeonEncounter names, bosses, map, difficulties, pulls, kills, runs,
  sameRun wings, positions), loot rolls by threshold (e.g. Angerforge's Battle Axe 11816 at General
  Angerforge), and npcs.hidden instance-only quests (e.g. Dark Iron Legacy 3802 in BRD 230).
- #8: quest turn-in payouts (quests/withLegacy, race, level, standing/result, Diplomat, XP
  settings, faction, change, bonus, repFrom), creature rep/XP, cache reward factions, and
  Harvest/Character.lua standings joined in Provide.lua.
- the Baseline's drops: every creature a shipped item drops from is one QuestieDB's own Item row
  names, never one from the emulator- and Wowhead-generated drop tables beside it (read where the
  pinned upstream release is unpacked, tools/data/baseline_pack.py's SOURCE; said and skipped elsewhere).
"""
from pathlib import Path
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from wowsim import compendium as tw  # noqa: E402


def check_gap4(lua, problems):
    """Audit #4: underwater & remote objectives point at their real place, not the giver's,
    with 'used here', 'counter advanced here' and 'event ended here' shown separately."""
    errs = lua.execute(r"""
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
""")
    for e in errs.values():
        problems.append("gap4: " + str(e))


def check_gap6(lua, problems):
    """Audit #6: encounters, wings (sameRun), rolled loot by threshold, and hidden instance quests."""
    errs = lua.execute(r"""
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
""")
    for e in errs.values():
        problems.append("gap6: " + str(e))


def check_gap8(lua, problems):
    """Audit #8: turn_ins (quests & withLegacy), creatures.rep/xp, cache reward factions,
    and Harvest/Character.lua standings joined in Provide.lua."""
    errs = lua.execute(r"""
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
""")
    for e in errs.values():
        problems.append("gap8: " + str(e))


def check_baseline():
    lua, _ = tw.setup(0, chunks=[], packs=True)
    root = Path(tw.ROOT) / "addon"
    pack = root / "Compendium_Baseline"
    for file in ("Items.lua", "Data.lua"):
        lua.execute((root / "WowCompanion_Items" / file).read_bytes())
    lua.execute("assert(not HarvestChecklist.Claims.BaselineHas()); HarvestChecklist.Claims.Generation()")
    for line in (pack / "Compendium_Baseline.toc").read_text().splitlines():
        if line.endswith(".lua"):
            lua.execute((pack / line).read_bytes())
    lua.execute(r"""
local C = HarvestChecklist
local Cl, Store, FX = C.Claims, C.BookStore, C.BookIndex
local api = PROVIDED.compendium
C.Read()
for i=1,100 do TICK(.05,true) if Store.known() then break end end
assert(Store.known())
local function tagged(sections, text)
    for _, section in ipairs(sections) do
        for _, row in ipairs(section.rows) do
            if row.right == Cl.REFERENCE and row.name:find(text,1,true) then return true end
        end
    end
end
assert(Cl.BaselineHas() and #Cl.CREDITS() >= 3)
for id in Cl.BaselineIds("item") do assert(Cl.ItemName(id), id) end
for kind, read in pairs({quest=Cl.BaselineQuest, npc=Cl.BaselineNpc, object=Cl.BaselineObject}) do
    for id in Cl.BaselineIds(kind) do
        local row = read(id)
        for _, area in ipairs(row.instances) do assert(Cl.InstanceName(area), area) end
        for map, points in pairs(row.points) do
            local last = -1
            for _, point in ipairs(points) do
                assert(map>0 and point.x>=0 and point.x<=1000 and point.y>=0 and point.y<=1000, id)
                local value = point.x*1001 + point.y
                assert(value>last, id)
                last = value
            end
        end
    end
end
for _, id in ipairs({4742,4743,7848,4903,6501,6502,7761}) do
    local ref = api.thing("quest",id).baseline_unverified
    assert(ref and ref.source.tier=="baseline_unverified", id)
    local sections = C.BookZoneModel.questSections(id)
    if id==4742 or id==4743 or id==7848 then
        local giver = id==7848 and 14387 or 10299
        assert(ref.givers[1].npc==giver and ref.enders[1].npc==giver)
        assert(tagged(sections, "From ") and tagged(sections, "To "))
        if id==4742 or id==4743 then
            local inside
            for _,s in ipairs(sections) do if s.part=="offered-inside" then inside=s.rows[1] end end
            assert((inside~=nil)==(id==4742) and (not inside or inside.right=="Giver not recorded"),id)
            local q=api.thing("quest",id)
            assert(q.givers[1].id==giver and q.turnins[1].id==giver)
            assert(q.givers[1].reference and q.turnins[1].reference)
            assert(api.thing("npc",giver).instances[1].name)
            assert(not q.starts.spots[1] and not q.ends.spots[1])
        end
    end
end
assert(not C.BookZoneModel.reference(4742).next and not C.BookZoneModel.reference(4743).pre)
assert(not C.BookZoneModel.reference(4742).objectives)
local vaelan = Store.entry("npc",10296)
assert(vaelan.referenceOnly and not next(vaelan.maps) and not C.BookPlaces.subject(vaelan))
assert(tagged(C.BookEntityModel.sections(vaelan),"Inside Blackrock Spire"))
local ref = api.thing("npc",10296).baseline_unverified
assert(ref.instances[1]==1583 and not ref.points and not Store.catalogue.npcs[10296])
local answer=api.thing("npc",10296)
assert(answer.where:find("Inside Blackrock Spire",1,true) and answer.locationKind=="instance")
local found=PROVIDED.nav.find({kind="npc",name="Vaelan",zone="Blackrock Spire"})
assert(found[1] and found[1].locationKind=="instance" and not found[1].x)
local hidden=Cl.HiddenQuest
Cl.HiddenQuest=function() return {offers={{instance=1583}}} end
local anonymous
for _,s in ipairs(C.BookZoneModel.questSections(990099)) do
    if s.part=="offered-inside" then anonymous=s.rows[1] end
end
assert(anonymous and anonymous.right=="Giver not recorded")
Cl.HiddenQuest=hidden
local ways = C.BookItemModel.itemWaySections(11815)
assert(tagged({C.BookItemModel.getItSection(11815,ways)}, "Emperor Dagran Thaurissan"))
assert(api.thing("item",11815).baseline_unverified.npcDrops[1]==9019)
assert(not Cl.Item(11815))
local item = C.BookItemModel
assert(not item.reference(11815,{drop=true}))
assert(#Cl.BaselineItem(117).vendors>0 and #Cl.Item(117).vendors>0)
local food = api.thing("item",117).baseline_unverified
assert(not food or not food.vendors)
local source = C.BookZoneModel.questHowSections(7848)
local credited
for _, section in ipairs(source) do
    for _, row in ipairs(section.rows) do
        if row.name==Cl.REFERENCE and row.right=="QuestieDB-Forever v1.1.14" then credited=true end
    end
end
assert(credited)
local own = C.Book.blank(10299)
own.offers[4742] = { mine="offer" }
local origForQuest = FX.forQuest
FX.forQuest = function(q) if q == 4742 then return {own} end return origForQuest(q) end
assert(not C.BookZoneModel.reference(4742).givers)
FX.forQuest = origForQuest
local npc = Store.entry("npc",14387)
local map = 1427
local pts = Cl.BaselineNpc(14387).points[map]
local layer = {marks={}}
local before = C.Fused.Lookup(14387,map)
local originalMap = C.Map
C.Map = function(id) if id==map then return {w=2000,h=3000} end return originalMap(id) end
local subject = C.BookPlaces.subject(npc,map)
assert(subject.placed.reference and subject.placed.spots[1].x==pts[1].x*2)
C.BookLayers.placeLayers(subject,layer)
C.Map = originalMap
assert(layer.marks[1].other and layer.marks[1].locationKind=="reference" and not layer.heatKey and not layer.fused)
assert(C.Fused.Lookup(14387,map)==before and not Cl.Npc(14387).points[map])
local seen = C.Book.blank(14387)
seen.maps[map] = 1
assert(C.BookPlaces.referencePoints(seen)[map])
local rev = C.Facts().rev
rev["14387:1427"] = {n=1, located=1}
assert(not C.BookPlaces.referencePoints(seen)[map])
rev["14387:1427"] = nil
npc.claims.points[map] = {{x=10,y=5}}
assert(not C.BookPlaces.referencePoints(npc)[map])
local originalMap=C.Map
C.Map=function() return {w=1000,h=1000} end
local function settle(e,map)
    Store.sliceEnd=math.huge
    for i=1,100 do
        local p,pending=Store.placeOf(e,map)
        if not pending then return p end
        Store.solve()
        Store.resolve()
    end
    error("did not settle")
end
for kind,id in pairs({npc=6491,object=630863}) do
    local before=Store.entry(kind,id)
    local maps={}
    for m in pairs(before.maps) do maps[m]=true end
    if kind=="npc" then
        Store.onRecord({kind="unit",npc=id,map=99999,x=100,y=100},100,"A")
    else
        Store.onRecord({kind="object",src="object",id=id,map=99999,x=100,y=100},100,"A")
    end
    local after=Store.entry(kind,id)
    assert(after.maps[99999] and next(maps),kind)
    for m in pairs(maps) do assert(after.maps[m],m) end
    if kind=="object" then
        local area=settle(after,99999)
        assert(not area.spots[1] and area.source=="approach" and area.areas[1])
        Store.onRecord({kind="loot",src="object",id=id,map=99999,x=100,y=100},101,"A")
        assert(settle(after,99999).source=="direct_window")
    end
end
local runner=Store.entry("npc",205)
local ground=settle(runner,1431)
assert(ground.rank==4 and ground.areas[1] and not ground.spots[1])
local mixed=Store.entry("npc",12792)
for m in pairs(mixed.maps) do settle(mixed,m) end
local summary=api.thing("npc",12792)
assert(summary.instances[1].area==2917 and summary.spots[1].locationKind=="spot")
C.Map=originalMap
local original = CompendiumBaseline
CompendiumBaseline = nil
assert(not Cl.BaselineQuest(7848) and not Store.entry("npc",10296))
CompendiumBaseline = original
for query,key in pairs({Vaelan="npc:10296", ["Attunement to the Core"]="quest:7848", ["Hand of Justice"]="item:11815"}) do
    FX.search(query)
    FX.work(function() return false end, function() end)
    assert(FX.ix.entries[key] or Cl.BaselineName(key:match("^%a+"),tonumber(key:match("%d+$"))))
    Store.sliceEnd = math.huge
    for i=1,5 do Store.frameNo=Store.frameNo+1; Store.searchWork() end
    assert(FX.hits[key], query)
end
""")


def uncompact(text):
    """tools/data/baseline_pack.py's compact() read back: sorted integers, delta encoded in 5-bit groups"""
    out, value, scale, last = [], 0, 1, 0
    for ch in text:
        x = ord(ch) - 63
        value += (x % 32) * scale
        if x < 32:
            last += value
            out.append(last)
            value, scale = 0, 1
        else:
            scale *= 32
    return out


def check_baseline_drops(problems):
    import importlib.util
    spec = importlib.util.spec_from_file_location("baseline_pack", os.path.join(HERE, "data", "baseline_pack.py"))
    bp = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bp)
    if not bp.SOURCE.exists():
        print("baseline drops: upstream release not unpacked at %s, not checked" % bp.SOURCE)
        return
    own = {key: set(row.get(2) or []) for key, row in bp.tables(bp.SOURCE)("Item", 2)}
    for line in (bp.OUT / "Data_item.lua").read_text(encoding="utf-8").splitlines()[1:]:
        key, _, value = line.partition("]=\"")
        item = int(key.removeprefix("d["))
        mobs = value.split("\t", 1)[0].replace("\\\\", "\\")
        extra = set(uncompact(mobs)) - own.get(item, set())
        if extra:
            problems.append("baseline: item %d drops from %s, which QuestieDB's own Item row does not name" % (item, sorted(extra)[:5]))


def main():
    lua, _ = tw.setup(0, chunks=[], packs=True)
    problems = []
    check_gap4(lua, problems)
    check_gap6(lua, problems)
    check_gap8(lua, problems)
    check_baseline()
    check_baseline_drops(problems)
    for p in problems:
        print("FAIL", p)
    print("eglink gaps: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
