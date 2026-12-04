-- Errands (design: docs/proposals/capabilities-errands.md): a to-do list the
-- player and every conversation share, per character, in WowCompanionErrandsDB; an
-- errand added with `everyone = true` is the account's, on every character's list
-- (its `done` is checked on whichever character is playing). Ids are account wide.
-- It uses capabilities, each optional: pins (where), nav (take me there),
-- itemSource (where to get it), price (what it is worth).
--
-- Every errand completes itself: Add refuses one without a `done` condition from
-- the kinds below, each checked here, and refuses one already true. Adding,
-- removing and editing happen only when the player asks, through agent code.
--   WC.Errands.Add{ text=, note=, place=, item=, done={...},
--                   press={ label, macro }, plan=, step=, after=, needs=, due=, everyone= } -> id | nil, why
--     due: { from = time(), to = time() }, a deadline: the tracker draws the
--     time left as a draining bar (not minutes, which read as travel time).
--     place: { npc = id }, that NPC (any of its spawns, from itemSource.npc), or
--     { object = id }, that object (a wanted poster; itemSource.object); { sells =
--     itemID }, any vendor of the player's faction or neutral that sells it (the
--     route picks the one on the way, Route.lua); a kind
--     of service, the nearest one from wherever the player is: { nearest = "auction" }
--     (nav.nearest's kinds; line = a trainer's skill line); or, from our own code
--     only, a point { map, x, y, f } (0-100).
--     press: the step's button, Square in the Errands tab while it is chosen
--     (ErrandsTab.lua); it stays until the errand completes. plan and step: a
--     plan's errands show in step order, before the rest, as one plan.
--     after: the plan this one waits on (any of its steps may say so); plans show
--     in that order, each after the plans it waits on, else in the order made.
--     needs: an errand id, or a list of them, that must be done before this one
--     (a quest accepted before it is completed): Route keeps each step after them.
--   WC.Errands.Get(id) -> the errand with that id, done or not | nil
--   WC.Errands.Plan(name) -> all its errands, done ones too, in step order
--   WC.Errands.Where(errand) -> { map, x, y, f, name } | nil: the spot the route picked
--     (`e.at`), else the nearest of its spots (nil: none found yet)
--   WC.Errands.Spots(errand) -> every spot it can be done at
--   WC.Errands.Aim(errand) -> true | nil: the arrow on it; a plan's step makes the
--     arrow follow the plan, on to its next open step as each one completes
--   WC.Errands.Route(plan) -> true | nil, why: a plan's stops ordered fastest by
--     Polestar's travel times, each after what it needs, again after each step (Route.lua)
--   WC.Errands.Remove(idOrText) -> true | nil, why
--   WC.Errands.Edit(idOrText, { text=, note=, place=, due= }) -> true | nil, why  (done stays)
--   WC.Errands.List() -> open errands, newest first
-- done kinds (all given must hold; momentary ones count once seen):
--   have  = { item = id, count = n }          that many in the bags
--   have  = { items = { id, ... } }           one of each in the bags (not the bank: carried)
--   bought = { item = id, count = n }         that many bought at the auction house since it was added
--                                             (our AH_BOUGHT: done before the mail comes)
--   bought = { items = { id, ... } }          one of each bought since it was added, or held (WCAHBuyEach's list)
--   posted = { item = id, count = n }         that many posted at the auction house since it was added
--                                             (our AUCTION_POSTED, from WCAHPost)
--   visit = { npc = id, kind = "merchant"|"trainer"|"gossip"|"bank"|"any" }  window opened with that NPC
--   reach = { zone = uiMapID } | { map, x, y, r = yards }  on that map or one inside it, or within r of a point
--   quest = { id = n, state = "accepted"|"complete"|"turnedin" }
--   level = n                                  character level reached
--   skill = { name = "Skinning", rank = n }    profession or secondary skill rank reached (1: learned)
--   known = { spell = id }                    that spell or recipe known (a pattern learned: the item is gone)
--   scanned = { house = "Horde"|"Alliance"|"Neutral", after = time() }  a replicate scan of that house
--                                             saved after that time, by any character (WowCompanion_Market's scans)
--   currency = { id = currencyID, count = n }  that much held (Merchant's Favor, 3402, after a hand-in)
-- This file is the list and its conditions. What shows it: ErrandsTracker.lua
-- (under the board), ErrandsTab.lua (the tab, and the press).
WC.Errands = WC.Errands or {}
local E = WC.Errands
local GOLD = { 1, 0.82, 0 }
WC.Saved("WowCompanion_Errands", "WowCompanionErrandsDB")

local function charKey()
	local name, realm = UnitFullName("player")
	return (name or "?") .. "-" .. (realm or GetNormalizedRealmName() or "?")
end
local function store()
	local k = charKey()
	WowCompanionErrandsDB[k] = WowCompanionErrandsDB[k] or { items = {} }
	return WowCompanionErrandsDB[k]
end
E.Store = store
-- the account's errands, on every character
local function account()
	WowCompanionErrandsDB.account = WowCompanionErrandsDB.account or { items = {} }
	return WowCompanionErrandsDB.account
end
-- this character's errands and the account's, as one list
local function all()
	local out = {}
	for _, list in ipairs({ store().items, account().items }) do
		for _, e in ipairs(list) do out[#out + 1] = e end
	end
	return out
end
-- the next id, one count for the account
local function nextId()
	local db = WowCompanionErrandsDB
	db.next = (db.next or 1) + 1
	return db.next - 1
end

-- the game's answers ---------------------------------------------------------
local function npcID(unit)
	local guid = UnitGUID(unit)
	if not guid then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end
local function skillRank(name)
	local want = name:lower()
	for _, index in ipairs({ GetProfessions() }) do
		if index then
			local pname, _, rank = GetProfessionInfo(index)
			if pname and pname:lower() == want then return rank end
		end
	end
end
-- every profession's skill line, named by the game: a skill errand may name
-- one not learned yet ("learn Leatherworking" is rank 1)
local PROFESSION_LINES = { 129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393 }
local function professionLine(name)
	local want = name:lower()
	for _, line in ipairs(PROFESSION_LINES) do
		local ok, shown = pcall(C_TradeSkillUI.GetTradeSkillDisplayName, line)
		if ok and type(shown) == "string" and shown:lower() == want then return line end
	end
end
local function isProfession(name) return skillRank(name) ~= nil or professionLine(name) ~= nil end
local function questState(id)
	if C_QuestLog.IsQuestFlaggedCompleted(id) then return "turnedin" end
	if C_QuestLog.GetLogIndexForQuestID(id) then
		return C_QuestLog.IsComplete(id) and "complete" or "accepted"
	end
end
local ORDER = { accepted = 1, complete = 2, turnedin = 3 }
local function yardsBetween(c1, a1, b1, c2, a2, b2)
	if not (c1 and c2 and c1 == c2) then return nil end
	local da, db = a1 - a2, b1 - b2
	return math.sqrt(da * da + db * db)
end
-- yards from the player to a map point { map, x, y, f }, or nil off its continent
local function yardsTo(p)
	local nav = WC.Use("nav")
	local hc, ha, hb = nav.here()
	local c, a, b = nav.world(p.map, p.x, p.y, p.f)
	return yardsBetween(hc, ha, hb, c, a, b)
end
-- the player is on that map, or on one inside it
local function inZone(zone)
	local map = C_Map.GetBestMapForUnit("player")
	while map and map ~= 0 do
		if map == zone then return true end
		local info = C_Map.GetMapInfo(map)
		map = info and info.parentMapID
	end
	return false
end
local function zoneName(zone)
	local info = C_Map.GetMapInfo(zone)
	return info and info.name or ("map " .. zone)
end

-- whether one condition holds now (momentary ones remember being seen)
local function holds(kind, c)
	if kind == "have" and c.items then return E.HaveOf(c) == #c.items end
	if kind == "have" then return (C_Item.GetItemCount(c.item) or 0) >= (c.count or 1) end
	if kind == "bought" then
		if c.items then return E.BoughtOf(c) == #c.items end
		return (c.got or 0) >= c.count
	end
	if kind == "posted" then return (c.got or 0) >= c.count end
	if kind == "visit" then return c.seen == true end
	if kind == "reach" then
		if c.seen then return true end
		if c.zone then return inZone(c.zone) end
		local d = yardsTo(c)
		return d ~= nil and d <= (c.r or 30)
	end
	if kind == "quest" then
		local s = questState(c.id)
		return s ~= nil and ORDER[s] >= ORDER[c.state]
	end
	if kind == "level" then return UnitLevel("player") >= c end
	if kind == "skill" then return (skillRank(c.name) or 0) >= c.rank end
	if kind == "known" then return C_SpellBook.IsSpellKnown(c.spell, Enum.SpellBookSpellBank.Player) end
	if kind == "currency" then
		local ci = C_CurrencyInfo.GetCurrencyInfo(c.id)
		return ci ~= nil and (ci.quantity or 0) >= c.count
	end
	if kind == "scanned" then
		local s = WC.Market and WC.Market.Latest(c.house, true)
		return s ~= nil and s.taken > (c.after or 0)
	end
	return false
end
local function allHold(done)
	for kind, c in pairs(done) do
		if not holds(kind, c) then return false end
	end
	return true
end

-- validating a `done` -----------------------------------------------------------
local KINDS = { have = true, bought = true, posted = true, visit = true, reach = true, quest = true, level = true, skill = true, known = true, scanned = true, currency = true }
local VISITS = { merchant = true, trainer = true, gossip = true, bank = true, any = true }
local function num(v) return type(v) == "number" and v == v end
local function checkDone(done)
	if type(done) ~= "table" or next(done) == nil then
		return "no done condition: say what the game will report when it is finished (have, bought, posted, visit, reach, quest, level, skill, known, scanned, currency)"
	end
	for kind, c in pairs(done) do
		if not KINDS[kind] then return "unknown done kind " .. tostring(kind) end
		if kind == "have" and type(c) == "table" and c.items then
			if type(c.items) ~= "table" or #c.items == 0 then return "have needs { items = { id, ... } }" end
			for _, id in ipairs(c.items) do
				if not (num(id) and C_Item.GetItemInfoInstant(id)) then return "have: no item " .. tostring(id) end
			end
		elseif kind == "have" then
			if type(c) ~= "table" or not num(c.item) then return "have needs { item = id, count = n } or { items = { id, ... } }" end
			c.count = c.count or 1
			if not (num(c.count) and c.count >= 1) then return "have: count must be 1 or more" end
			if not C_Item.GetItemInfoInstant(c.item) then return "have: no item " .. c.item end
		elseif kind == "bought" and type(c) == "table" and c.items then
			if type(c.items) ~= "table" or #c.items == 0 then return "bought needs { items = { id, ... } }" end
			for _, id in ipairs(c.items) do
				if not (num(id) and C_Item.GetItemInfoInstant(id)) then return "bought: no item " .. tostring(id) end
			end
			c.got = {}
		elseif kind == "bought" then
			if type(c) ~= "table" or not num(c.item) or not num(c.count) or c.count < 1 then return "bought needs { item = id, count = n } or { items = { id, ... } }" end
			if not C_Item.GetItemInfoInstant(c.item) then return "bought: no item " .. c.item end
			c.got = 0
		elseif kind == "posted" then
			if type(c) ~= "table" or not num(c.item) or not num(c.count) or c.count < 1 then return "posted needs { item = id, count = n }" end
			if not C_Item.GetItemInfoInstant(c.item) then return "posted: no item " .. c.item end
			c.got = 0
		elseif kind == "visit" then
			if type(c) ~= "table" or not num(c.npc) then return "visit needs { npc = id, kind = ... }" end
			c.kind = c.kind or "any"
			if not VISITS[c.kind] then return "visit: kind is merchant, trainer, gossip, bank or any" end
			c.seen = nil
		elseif kind == "reach" then
			if type(c) ~= "table" then return "reach needs { zone = uiMapID } or { map, x, y, r }" end
			if c.zone then
				if not (num(c.zone) and C_Map.GetMapInfo(c.zone)) then return "reach: zone must be a uiMapID" end
			else
				if not (num(c.map) and num(c.x) and num(c.y) and c.x >= 0 and c.x <= 100 and c.y >= 0 and c.y <= 100) then
					return "reach: map, x and y (0-100) needed"
				end
				if not C_Map.GetMapInfo(c.map) then return "reach: no map " .. c.map end
				c.r = c.r or 30
			end
			c.seen = nil
		elseif kind == "quest" then
			if type(c) ~= "table" or not num(c.id) then return "quest needs { id = n, state = ... }" end
			c.state = c.state or "turnedin"
			if not ORDER[c.state] then return "quest: state is accepted, complete or turnedin" end
		elseif kind == "level" then
			if not (num(c) and c >= 2 and c <= 80) then return "level must be a number" end
		elseif kind == "skill" then
			if type(c) ~= "table" or type(c.name) ~= "string" or not num(c.rank) then return "skill needs { name, rank }" end
			if not isProfession(c.name) then return "skill: " .. c.name .. " is not a profession" end
		elseif kind == "known" then
			if type(c) ~= "table" or not num(c.spell) or not C_Spell.GetSpellInfo(c.spell) then return "known needs { spell = id }" end
		elseif kind == "currency" then
			if type(c) ~= "table" or not num(c.id) or not num(c.count) or not C_CurrencyInfo.GetCurrencyInfo(c.id) then
				return "currency needs { id = currencyID, count = n }"
			end
		elseif kind == "scanned" then
			if type(c) ~= "table" or type(c.house) ~= "string" then return "scanned needs { house = \"Horde\"|\"Alliance\"|\"Neutral\", after = time() }" end
			c.after = c.after or time()
		end
	end
	if allHold(done) then return "already done now: it would vanish at once" end
end

-- where each errand can be done: a point is itself; an NPC or object at any of
-- its spawns; an item sold (`sells`) at any spawn of any seller of the player's
-- faction or neutral (Polestar's Codex and every vendor the player opened); a
-- nearest service the nearest one. The route picks among them (`e.at`, Route.lua);
-- until it has, an errand is at the nearest, looked up as the player moves (at
-- login, on entering a zone, while not found yet)
local found = {} -- errand id -> the nearest of its spots now
local function liveSpot(s, name)
	local p = { map = s.map, x = s.x, y = s.y, f = s.f, name = name }
	-- in the live map's frame where it can be, which the travel times take
	local nav = p.f and WC.Use("nav")
	if nav and nav.live then
		local x, y = nav.live(p.map, p.x, p.y, p.f)
		if x and y then p.x, p.y, p.f = x, y, nil end
	end
	return p
end
local function spawnsOf(kind, id, out)
	local src = WC.Use("itemSource")
	local rec = src and src[kind] and src[kind](id)
	for _, s in ipairs(rec and rec.spawns or {}) do out[#out + 1] = liveSpot(s, rec.name) end
	return rec
end
-- every npc that sells the item, from the Codex and the vendors the player opened
-- (Sellers.lua), that the player's faction may buy from
local function sellers(item)
	local src, ids, out = WC.Use("itemSource"), {}, {}
	for _, s in ipairs(src and src.sources and src.sources(item) or {}) do
		if s.type == "vendor" and s.npc then ids[s.npc] = true end
	end
	for npc, items in pairs(E.Sells()) do
		if items[item] then ids[npc] = true end
	end
	local mine = UnitFactionGroup("player") == "Horde" and "H" or "A"
	for npc in pairs(ids) do
		local rec = src and src.npc and src.npc(npc)
		if rec and (rec.faction == nil or rec.faction:find(mine)) then out[#out + 1] = npc end
	end
	table.sort(out)
	return out
end
-- -> every spot the errand can be done at: { { map, x, y, f, name }, ... }
function E.Spots(e)
	local p, out = e.place, {}
	if not p then return out end
	if p.npc or p.object then
		spawnsOf(p.npc and "npc" or "object", p.npc or p.object, out)
	elseif p.sells then
		for _, npc in ipairs(sellers(p.sells)) do spawnsOf("npc", npc, out) end
	elseif p.nearest then
		local nav = WC.Use("nav")
		local n = nav and nav.nearest and nav.nearest(p.nearest, p.line)
		if n then out[1] = n end
	else
		out[1] = p
	end
	return out
end
local function nearestOf(list)
	local best, bestYards
	for _, s in ipairs(list) do
		local y = yardsTo(s)
		if not best or (y and (not bestYards or y < bestYards)) then best, bestYards = s, y end
	end
	return best
end
local function resolve(e) found[e.id] = nearestOf(E.Spots(e)) or found[e.id] end
function E.Where(e)
	local p = e.place
	if not p then return nil end
	if e.at then return e.at end
	if p.nearest or p.npc or p.object or p.sells then return found[e.id] end
	return p
end

-- distance, travel time and "on your route", to decide by: straight-line yards
-- (nav.world/here), travel time from nav.travel, the route flag from the guide's next
-- steps' places. Measured every few seconds; never part of the route itself.
local NEAR_ROUTE = 300 -- yards between an errand and a coming step's goal
local measured = {} -- errand id -> { yards, eta, etaAt, step, stepTitle }
local function measure(full)
	local nav = WC.Use("nav")
	if not nav then return end
	local hc, ha, hb = nav.here()
	local route = full and WC.Use("guide") and WC.Use("guide").places(6) or nil
	local routePts
	if route then
		routePts = {}
		for _, p in ipairs(route) do
			local c, a, b = nav.world(p.map, p.x, p.y, p.f)
			if c then routePts[#routePts + 1] = { c = c, a = a, b = b, step = p.step, title = p.title } end
		end
	end
	for _, e in ipairs(E.List()) do
		if full and e.place and not e.at and not found[e.id] then resolve(e) end
		local p = E.Where(e)
		if p then
			local m = measured[e.id] or {}
			if m.p ~= p then m = { p = p } end -- another place: its time is asked anew
			measured[e.id] = m
			local c, a, b = nav.world(p.map, p.x, p.y, p.f)
			m.yards = c and yardsBetween(hc, ha, hb, c, a, b) or nil
			if full then
				-- Polestar plans the trip in the background and answers "busy" until
				-- it has: ask again in 3 s while there is no answer, every 20 s after
				local wait = m.eta and 20 or 3
				if not InCombatLockdown() and (not m.etaAt or GetTime() - m.etaAt > wait) then
					m.eta, m.etaAt = nav.travel(nil, nil, nil, p.map, p.x, p.y) or m.eta, GetTime()
				end
				m.step, m.stepTitle = nil, nil
				for _, p in ipairs(routePts or {}) do
					local d = c and yardsBetween(c, a, b, p.c, p.a, p.b)
					if d and d <= NEAR_ROUTE and (not m.step or p.step < m.step) then
						m.step, m.stepTitle = p.step, p.title
					end
				end
			end
		end
	end
end
function E.Measured(id) return measured[id] end
-- the views' words for a place and a time, each its own colour
E.C_PLACE, E.C_TIME = "|cff8fc8ff", "|cffffd27a"
function E.YardsText(yards)
	return yards >= 1000 and ("%.1f km"):format(yards / 1000) or ("%d yd"):format(yards)
end
function E.MinutesText(seconds) return ("%d min"):format(math.max(1, math.floor(seconds / 60 + 0.5))) end
E.SkillRank, E.ZoneName = skillRank, zoneName

-- a plan's errands first, in step order; plans each after the plans they wait on
-- (`after`), else in the order their first errand was made (ids, since plans added
-- in one second tie on time); then the rest newest first
function E.List()
	local out, planAt, waits = {}, {}, {}
	for _, e in ipairs(all()) do
		if e.plan and e.after then waits[e.plan] = e.after end
		if not e.doneAt then
			out[#out + 1] = e
			if e.plan then planAt[e.plan] = math.min(planAt[e.plan] or e.id, e.id) end
		end
	end
	-- a plan's place: after everything it waits on that is still open
	local rank = {}
	local function placeOf(plan, seen)
		if rank[plan] then return rank[plan] end
		local r, before = planAt[plan] or 0, waits[plan]
		if before and planAt[before] and not seen[before] then
			seen[before] = true
			r = math.max(r, placeOf(before, seen) + 0.5)
		end
		rank[plan] = r
		return r
	end
	for plan in pairs(planAt) do placeOf(plan, { [plan] = true }) end
	for plan, r in pairs(rank) do planAt[plan] = r end
	table.sort(out, function(a, b)
		if (a.plan ~= nil) ~= (b.plan ~= nil) then return a.plan ~= nil end
		if a.plan and b.plan then
			if a.plan ~= b.plan then return planAt[a.plan] < planAt[b.plan] end
			return (a.step or 0) < (b.step or 0)
		end
		return a.added > b.added
	end)
	return out
end
function E.Plan(name)
	local steps = {}
	for _, e in ipairs(all()) do
		if e.plan == name then steps[#steps + 1] = e end
	end
	table.sort(steps, function(a, b) return (a.step or 0) < (b.step or 0) end)
	return steps
end
-- "Step 3 of 11": where an errand stands in its plan
function E.StepText(e)
	local all = E.Plan(e.plan)
	for i, x in ipairs(all) do
		if x == e then return ("Step %d of %d"):format(i, #all) end
	end
end
local function drawPins()
	local pins = WC.Use("pins")
	if not pins then return end
	local points = {}
	for _, e in ipairs(E.List()) do
		local p = E.Where(e)
		if p and e.pinned ~= false then
			points[#points + 1] = { map = p.map, x = p.x, y = p.y, f = p.f, label = e.text, color = GOLD }
		end
	end
	pins.set("errands", points)
end

-- what shows the list adds its draw here
E.Views = {}
function E.Redraw()
	for _, view in ipairs(E.Views) do WC.Safely("an errands view", view) end
end
-- the tracker hidden or shown again, per character, through reloads
function E.SetTracker(shown)
	store().trackerHidden = not shown or nil
	E.Redraw()
end
function E.Show()
	WC.Safely("errand pins", drawPins)
	E.Redraw()
end

-- the agent's calls ------------------------------------------------------------------
function E.Get(id)
	for _, e in ipairs(all()) do if e.id == id then return e end end
end
-- the list holding it, its index there, the errand
local function find(what)
	for _, list in ipairs({ store().items, account().items }) do
		for i, e in ipairs(list) do
			if e.id == what or (type(what) == "string" and e.text:lower():find(what:lower(), 1, true)) then return list, i, e end
		end
	end
end
local function checkPress(e)
	local p = e.press
	if p ~= nil and (type(p) ~= "table" or type(p.label) ~= "string" or type(p.macro) ~= "string" or p.macro == "") then
		return "press needs { label = text, macro = macro text }"
	end
	if e.plan ~= nil and type(e.plan) ~= "string" then return "plan is its name" end
	if e.step ~= nil and not num(e.step) then return "step is a number" end
	if num(e.needs) then e.needs = { e.needs } end
	for _, id in ipairs(type(e.needs) == "table" and e.needs or {}) do
		if not E.Get(id) then return "needs: no errand " .. tostring(id) end
	end
	if e.needs ~= nil and (type(e.needs) ~= "table" or #e.needs == 0) then return "needs is an errand id or a list of them" end
end
local function checkPlace(place)
	if place == nil then return nil end
	if type(place) == "table" and place.nearest ~= nil then
		if type(place.nearest) ~= "string" or (place.line ~= nil and not num(place.line)) then
			return "place: nearest is a kind (auction, trainer...), line a skill line"
		end
		return nil
	end
	if type(place) == "table" and place.sells ~= nil then
		if not num(place.sells) then return "place: sells is an item id" end
		if #E.Spots({ place = place }) == 0 then return ("place: no seller of item %d known to your faction"):format(place.sells) end
		return nil
	end
	for _, kind in ipairs({ "npc", "object" }) do
		if type(place) == "table" and place[kind] ~= nil then
			if not num(place[kind]) then return ("place: %s is its id"):format(kind) end
			if #E.Spots({ place = place }) == 0 then return ("place: no spawn known for %s %d"):format(kind, place[kind]) end
			return nil
		end
	end
	if type(place) ~= "table" or not (num(place.map) and num(place.x) and num(place.y)) then
		return "place needs { npc = id }, { object = id }, { sells = itemID } or { nearest = kind }"
	end
	if not C_Map.GetMapInfo(place.map) then return "place: no map " .. place.map end
end
local function checkDue(due)
	if not due then return nil end -- false clears it (Edit)
	if type(due) ~= "table" or not (num(due.from) and num(due.to) and due.to > due.from) then
		return "due needs { from = time(), to = a later time() }"
	end
end
function E.Add(e)
	if type(e) ~= "table" or type(e.text) ~= "string" or e.text == "" then return nil, "an errand needs text" end
	local why = checkPlace(e.place) or checkPress(e) or checkDue(e.due) or checkDone(e.done)
	if why then return nil, why end
	-- a profession not learned yet is learned at its trainer, the nearest one,
	-- unless it was given a place
	local skill = e.done.skill
	local line = skill and not e.place and not skillRank(skill.name) and professionLine(skill.name)
	if line then e.place = { nearest = "trainer", line = line } end
	local list = e.everyone and account().items or store().items
	local item = { id = nextId(), added = time(), text = e.text, note = e.note, place = e.place,
		item = e.item or (e.done.have and e.done.have.item) or (e.done.bought and e.done.bought.item) or (e.done.posted and e.done.posted.item), done = e.done,
		press = e.press, plan = e.plan, step = e.step, after = e.after, needs = e.needs, due = e.due,
		everyone = e.everyone and true or nil }
	list[#list + 1] = item
	resolve(item)
	E.Show()
	return item.id
end
function E.Remove(what)
	local list, i = find(what)
	if not list then return nil, "no errand like " .. tostring(what) end
	table.remove(list, i)
	E.Show()
	return true
end
function E.Edit(what, fields)
	local _, _, e = find(what)
	if not e then return nil, "no errand like " .. tostring(what) end
	if type(fields) ~= "table" then return nil, "nothing to change" end
	local why = checkPlace(fields.place) or checkDue(fields.due)
	if why then return nil, why end
	if fields.text then e.text = fields.text end
	if fields.due ~= nil then e.due = fields.due or nil end
	if fields.note then e.note = fields.note end
	if fields.place then
		e.place, e.at, found[e.id] = fields.place, nil, nil
		resolve(e)
	end
	E.Show()
	return true
end

-- the arrow ------------------------------------------------------------------------------
function E.Aim(e)
	local nav, p = WC.Use("nav"), E.Where(e)
	if not (nav and nav.aim and p and nav.aim(p.map, p.x, p.y, e.text)) then return end
	store().following, store().aimed = e.plan, e.id
	WC.Say("Arrow: " .. e.text)
	return true
end
-- the followed plan's next open step after the one just done, else its first open one
local function followOn(after)
	local first, next
	for _, e in ipairs(E.Plan(store().following)) do
		if not e.doneAt and E.Where(e) then
			first = first or e
			if not next and (e.step or 0) > after then next = e end
		end
	end
	local e = next or first
	if e then E.Aim(e) else store().following = nil end
end

-- completing ---------------------------------------------------------------------------
local function openStep(plan)
	for _, e in ipairs(plan and E.Plan(plan) or {}) do
		if not e.doneAt and E.Where(e) then return true end
	end
end
local function finish(e)
	e.doneAt = time()
	WC.Say("Errand done: " .. e.text)
end
local function sweep()
	local changed, followed, aimedDone = false, nil, false
	for _, e in ipairs(all()) do
		if not e.doneAt and allHold(e.done) then
			finish(e)
			changed = true
			aimedDone = aimedDone or e.id == store().aimed
			if e.plan and e.plan == store().following then followed = math.max(followed or 0, e.step or 0) end
		end
	end
	-- a routed plan is ordered again from here (Route.lua), which aims its first stop
	if followed then
		if E.Routed(store().following) then E.Route(store().following, true) else followOn(followed) end
	end
	-- the aim outlives arriving (the nav provider), so a done errand with nothing
	-- after it lets the arrow go back to the guide
	if aimedDone and not openStep(store().following) then
		store().aimed = nil
		local nav = WC.Use("nav")
		if nav and nav.release then nav.release() end
	end
	return changed
end
local function anyPositional()
	for _, e in ipairs(E.List()) do
		local r = e.done.reach
		if r and not r.zone and not r.seen then return true end
	end
end
local VISIT_EVENTS = { MERCHANT_SHOW = "merchant", TRAINER_SHOW = "trainer", GOSSIP_SHOW = "gossip", BANKFRAME_OPENED = "bank" }
local watch = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_LOGIN", "BAG_UPDATE_DELAYED", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
	"PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA",
	"MERCHANT_SHOW", "TRAINER_SHOW", "GOSSIP_SHOW", "BANKFRAME_OPENED" }) do
	pcall(watch.RegisterEvent, watch, ev)
end
watch:SetScript("OnEvent", function(_, event)
	if not WowCompanionErrandsDB then return end
	local ok = pcall(function()
		local window = VISIT_EVENTS[event]
		if window then
			local id = npcID("npc")
			for _, e in ipairs(E.List()) do
				local v = e.done.visit
				if v and id == v.npc and (v.kind == "any" or v.kind == window) then v.seen = true end
			end
		end
		if event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_LOGIN" then
			for _, e in ipairs(E.List()) do resolve(e) end
		end
		if event:find("^ZONE_CHANGED") then
			for _, e in ipairs(E.List()) do
				local r = e.done.reach
				if r and r.zone and inZone(r.zone) then r.seen = true end
			end
		end
		local changed = sweep()
		if changed or event == "PLAYER_LOGIN" or event == "BAG_UPDATE_DELAYED" or event:find("^ZONE_CHANGED") then
			if event == "PLAYER_LOGIN" then C_Timer.After(2, E.Show) else E.Show() end
		end
	end)
	if not ok then WC.Errands.lastError = event end
end)
-- the first full measure soon after login, then every 10 s (3 s while a time is
-- owed); a place to reach is looked at every two seconds, only while one is open
local since, measureAt, fullAt = 0, 2, 9
watch:SetScript("OnUpdate", function(_, dt)
	measureAt, fullAt = measureAt + dt, fullAt + dt
	if measureAt >= 3 and WowCompanionErrandsDB then
		local owed = false
		for _, m in pairs(measured) do if m.yards and not m.eta then owed = true end end
		local full = fullAt >= (owed and 3 or 10)
		measureAt = 0
		if full then fullAt = 0 end
		if pcall(measure, full) then E.Redraw() end
	end
	since = since + dt
	if since < 2 then return end
	since = 0
	if not (WowCompanionErrandsDB and anyPositional()) then return end
	WC.Safely("errands reach", function()
		for _, e in ipairs(E.List()) do
			local r = e.done.reach
			if r and not r.zone then
				local d = yardsTo(r)
				if d and d <= r.r then r.seen = true end
			end
		end
		if sweep() then E.Show() end
	end)
end)

-- a list carried: how many of its items are in the bags, and the first not
function E.HaveOf(c)
	local n, next = 0, nil
	for _, id in ipairs(c.items) do
		if (C_Item.GetItemCount(id) or 0) > 0 then n = n + 1 elseif not next then next = id end
	end
	return n, next
end

-- a list buy's progress: how many of its items are bought or held, and the
-- first still missing
function E.BoughtOf(c)
	local n, next = 0, nil
	for _, id in ipairs(c.items) do
		if c.got[id] or (C_Item.GetItemCount(id, true) or 0) > 0 then n = n + 1 elseif not next then next = id end
	end
	return n, next
end

-- an item bought by any of our buy presses, counted once: toward the errand whose
-- press bought it, the rest toward the others wanting it in list order (two plans'
-- steps for one item were both ticked by one purchase, 2026-11-26)
local Bought = WC.Module("ErrandsBought")
function Bought:Enable()
	self:On("AH_BOUGHT", function(id, n)
		if not WowCompanionErrandsDB then return end
		local list, first = {}, nil
		for _, e in ipairs(E.List()) do
			local b = e.done.bought
			if b and (b.item == id or (b.items and tContains(b.items, id))) then
				if e.id == E.pressing then first = e else list[#list + 1] = e end
			end
		end
		if first then table.insert(list, 1, first) end
		for _, e in ipairs(list) do
			if n <= 0 then break end
			local b = e.done.bought
			if b.items then
				if not b.got[id] then b.got[id] = true; n = n - 1 end
			else
				local take = math.min(n, b.count - (b.got or 0))
				if take > 0 then b.got = (b.got or 0) + take; n = n - take end
			end
		end
		sweep()
		E.Show()
	end)
	-- units posted by WCAHPost, counted toward the pressed errand first, then the rest
	self:On("AUCTION_POSTED", function(_, id, _, n)
		if not WowCompanionErrandsDB or not n then return end
		local list = {}
		for _, e in ipairs(E.List()) do
			local c = e.done.posted
			if c and c.item == id then
				if e.id == E.pressing then table.insert(list, 1, e) else list[#list + 1] = e end
			end
		end
		for _, e in ipairs(list) do
			if n <= 0 then break end
			local c = e.done.posted
			local take = math.min(n, c.count - (c.got or 0))
			if take > 0 then c.got = (c.got or 0) + take; n = n - take end
		end
		sweep()
		E.Show()
	end)
	self:On("MARKET_SCAN", function()
		if not WowCompanionErrandsDB then return end
		sweep()
		E.Show()
	end)
end

-- the agents' view of the list, in the context export
WC.Export.Section("errands", function(line)
	line("-- the player's errands, newest first: WC.Errands.Add/Remove/Edit (rules)")
	local open = E.List()
	if #open == 0 then line("none") end
	for _, e in ipairs(open) do
		local kinds = {}
		for k in pairs(e.done or {}) do kinds[#kinds + 1] = k end
		table.sort(kinds)
		local p, at = E.Where(e), ""
		if e.place and e.place.nearest then at = " @nearest " .. e.place.nearest .. (e.place.line and (":" .. e.place.line) or "") end
		if p then at = at .. (" @%d %.1f,%.1f"):format(p.map, p.x, p.y) end
		line(("%d: %s%s  [done: %s]"):format(e.id, e.text, at, table.concat(kinds, ", ")))
	end
end)
