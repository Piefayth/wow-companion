-- Shared names, prices, places and quest vocabulary.
local C = HarvestChecklist
local Src, B, T, R = C.Sources, C.Book, C.Places, C.Game
local S = WC.Style
local Fmt = WC.Kept("HarvestChecklist/BookFormat")
C.BookFormat = Fmt

Fmt.ART = {
	-- a quest's marks (Style.QUEST): to take, to hand in, under way, done
	quest = S.QUEST.offered, ready = S.QUEST.ready, log = S.QUEST.log, done = S.QUEST.done,
	mark = "communities-icon-notification", -- the game's own unread dot (the Communities list's): a visit would read more
}

Fmt.SERVICE = Fmt.SERVICE or {}
for key, label in pairs({ banker = "Banker", taxiNode = "Flight master", binder = "Innkeeper", mailInfo = "Mailbox",
	auctioneer = "Auctioneer", stableMaster = "Stable master", battleMaster = "Battlemaster", guildBanker = "Guild bank",
	registrar = "Guild registrar", petitionVendor = "Charters", guildTabardVendor = "Guild tabards",
	talentMaster = "Talents", spiritHealer = "Spirit healer", areaSpiritHealer = "Spirit healer",
	transmogrifier = "Transmogrifier", characterBanker = "Banker", accountBanker = "Warband bank",
	blackMarketAuctioneer = "Black market" }) do Fmt.SERVICE[key] = label end
function Fmt.serviceName(key) return key and Fmt.SERVICE[key] end
Fmt.TRAINER = { general = 0, profession = 2, pet = 3 }
Fmt.NODE_WORDS = { [182] = "Herb", [186] = "Ore" }
Fmt.CLASS = { elite = "elite", rare = "rare", rareelite = "rare elite", worldboss = "boss", minus = "weak" }
function Fmt.keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
Fmt.WIDE = { [Enum.UIMapType.Cosmic] = true, [Enum.UIMapType.World] = true, [Enum.UIMapType.Continent] = true }
-- Only complete map answers are reusable. nil type, ownership or rectangle means
-- pending; false means WoW actually returned this map (or another wide map).
Fmt.wideMap = Fmt.wideMap or {}
function Fmt.wide(map)
	local w = Fmt.wideMap[map]
	if w == nil then
		local info = R.MapInfo(map)
		if not (info and info.mapType) then return nil end
		w = Fmt.WIDE[info.mapType] == true
		Fmt.wideMap[map] = w
	end
	return w
end
Fmt.PENDING = "…"

-- A page can still be waiting after it has rows to read. Only the
-- loading fact in place of those rows makes it a placeholder.
function Fmt.placeholder(model)
	model.placeholder = true
	model.items[#model.items + 1] = { key = "pending", kind = "fact", name = Fmt.PENDING, quiet = true }
	return model
end

-- Pages and cached sections record wanted IDs; per-ID arrival sequence numbers invalidate only awaited caches.
Fmt.arrivedSeq = (Fmt.arrivedSeq or 0) + 1
Fmt.arrivedAt = Fmt.arrivedAt or {}
local arrivedAt = Fmt.arrivedAt
Fmt.wants = Fmt.wants or { items = {}, spells = {}, quests = {}, npcs = {} }
local curWants = Fmt.wants
Fmt.askedItems = curWants.items
Fmt.askedQuests = curWants.quests
function Fmt.want(kind, id)
	if not id then return end
	local set = curWants[kind]
	if set then set[id] = true end
end
function Fmt.arrivalSeq() return Fmt.arrivedSeq end
function Fmt.arrived(kind, id)
	Fmt.arrivedSeq = Fmt.arrivedSeq + 1
	local a = arrivedAt[kind]
	if not a then a = {}; arrivedAt[kind] = a end
	a[id] = Fmt.arrivedSeq
end
function Fmt.current(wants, since)
	if Fmt.arrivedSeq == since then return true end
	for kind, a in pairs(arrivedAt) do
		local set = wants[kind]
		if set then
			for id in pairs(set) do
				if (a[id] or 0) > since then return false end
			end
		end
	end
	return true
end
function Fmt.include(wants)
	for kind, set in pairs(wants) do
		for id in pairs(set) do Fmt.want(kind, id) end
	end
end
function Fmt.getWants() return curWants end
function Fmt.clearAsked(kind, id)
	if not id then return nil end
	local set = curWants[kind]
	local had = set and set[id]
	if had then set[id] = nil end
	return had
end
function Fmt.setWants(w)
	curWants = w or { items = {}, spells = {}, quests = {}, npcs = {} }
	Fmt.wants = curWants
	Fmt.askedItems = curWants.items
	Fmt.askedQuests = curWants.quests
	return curWants
end
function Fmt.swapWants(w)
	local prev = curWants
	Fmt.setWants(w)
	return prev
end
-- A cost, recipe or chat link can have a name without an icon.
function Fmt.itemIcon(id)
	local icon = R.ItemIcon(id)
	if not icon then
		Fmt.want("items", id)
		R.LoadItem(id)
	end
	return icon
end
-- an item's name in its quality's colour; nil while the game has not sent it
function Fmt.itemName(id)
	local name = R.ItemName(id)
	if not name then
		Fmt.want("items", id)
		R.LoadItem(id)
		return nil
	end
	local colour = ITEM_QUALITY_COLORS[R.ItemQuality(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end
function Fmt.areaName(area)
	if not area then return nil end
	return R.AreaName(area) or C.Claims.InstanceName(area) or nil
end
function Fmt.factionName(id)
	if not id then return nil end
	return R.FactionName(id) or nil
end
function Fmt.referenceName(kind,id)
	local name = C.Claims.BaselineName(kind,id)
	if name then return name.." · "..C.Claims.REFERENCE end
end
local function knownQuestTitle(q)
	local title = R.QuestTitle(q)
	if title then return title end
	Fmt.want("quests", q)
	R.LoadQuest(q)
	return C.Claims.PackedName("quest", q)
end
function Fmt.questTitle(q)
	return knownQuestTitle(q) or Fmt.referenceName("quest",q)
end
function Fmt.questName(q)
	return knownQuestTitle(q) or C.Claims.BaselineName("quest",q) or ("quest %d"):format(q)
end

Fmt.me = Src.CharacterID

-- the quests a giver's records name, in order
function Fmt.questsOf(e)
	local qs, out = {}, {}
	for q in pairs(e.offers) do qs[q] = true end
	for q in pairs(e.handins) do qs[q] = true end
	for q in pairs(qs) do out[#out + 1] = q end
	table.sort(out)
	return out
end

-- an object by what its records say it is (the game names no object by its ID, and Harvest
-- journals IDs and numbers only): a service, a giver by its first quest's title, a gathering node
-- or a container by what it gave most (its kind beside it), else the kind of window it opened
function Fmt.best(e)
	local item, most
	for i, n in pairs(e.gave) do
		if not most or n > most or (n == most and i < item) then item, most = i, n end
	end
	return item
end
function Fmt.nameOf(e, what)
	if e.npc then
		local n = C.NpcLabel(e.npc, e.claims)
		if not C.NpcGameName(e.npc) then Fmt.want("npcs", e.npc) end
		return n or C.Claims.BaselineName("npc",e.npc) or "Creature "..e.npc
	end
	if what and Fmt.SERVICE[what] then return Fmt.SERVICE[what] end
	-- the object's own name as other players' games gave it (EG Link's object cache): the game's word
	if e.claims and e.claims.name then return e.claims.name end
	local name = C.Claims.BaselineName("object",e.object)
	if name then return name end
	local services = B.Services(e)
	if services[1] then return Fmt.SERVICE[services[1]] or "Service" end
	if next(e.offers) or next(e.handins) then
		-- named by its first quest, said to be a thing and not an NPC (as a herb says "(herb)")
		for _, q in ipairs(Fmt.questsOf(e)) do
			local title = knownQuestTitle(q) or C.Claims.BaselineName("quest",q)
			if title then return ("%s (object)"):format(title) end
		end
		return "Something with a quest"
	end
	if e.gather or next(e.gave) then
		local item = Fmt.best(e)
		local name = item and R.ItemName(item)
		if not name and item then Fmt.itemName(item) end
		local what = e.gather and Fmt.NODE_WORDS[e.gather] or "Container"
		return name and ("%s (%s)"):format(name, what:lower()) or what
	end
	if e.windows.text then return "Something to read" end
	return "Object"
end

function Fmt.zoneName(map)
	local info = map and R.MapInfo(map)
	return info and info.name or "Unknown place"
end
-- whether map is a continent, the world or the cosmos (no zone a thing is seen in: onZone)
function Fmt.isWide(map) return Fmt.wide(map) == true end
-- the player's place on map in yards (nil while the game hides it)
function Fmt.playerPlace(map)
	local m = map and C.Map(map)
	if not m then return end
	local x, y = R.PlayerPlace(map)
	if x then return x * m.w, y * m.h end
end
-- the player's map and place on it in yards (nil while the game hides it)
function Fmt.player()
	local map = R.PlayerMap()
	if not map then return nil end
	local x, y = Fmt.playerPlace(map)
	if not x then return map end
	return map, x, y
end

Fmt.yards = S.Yards -- the one distance format of our pages
function Fmt.day(t)
	if not (t and t > 0) then return "" end
	return date("%b ", t) .. tonumber(date("%d", t))
end
Fmt.money = S.Money
function Fmt.pct(x) return x >= 0.1 and ("%.0f%%"):format(100 * x) or ("%.1f%%"):format(100 * x) end
function Fmt.join(sep, ...)
	local out = {}
	for i = 1, select("#", ...) do
		local p = select(i, ...)
		if p and p ~= "" then out[#out + 1] = p end
	end
	return table.concat(out, sep or " · ")
end
function Fmt.plural(n, one, many) return n == 1 and ("1 " .. one) or ("%d %s"):format(n, many) end

function Fmt.levels(e)
	if not e.level then return nil end
	return e.level.lo == e.level.hi and ("level %d"):format(e.level.lo) or ("level %d-%d"):format(e.level.lo, e.level.hi)
end

-- where it stands from the player, short (a row) or whole (the head); mapped: the head has the map
-- beside it, so its shaded area may be named (a narrow pane has none)
function Fmt.whereWords(placed, x, y, whole, mapped)
	local k, near, far = B.Place(placed, x, y)
	if k == "spot" then
		if placed.reference then return Fmt.join(" · ",whole and C.Claims.REFERENCE,near and Fmt.yards(near)) end
		if placed.rank==3 then return Fmt.join(" · ","Estimated spot",near and Fmt.yards(near)) end
		if not near then return whole and "Its spot is known" or "spot known" end
		return whole and ("%s away"):format(Fmt.yards(near)) or Fmt.yards(near)
	elseif k == "area" then
		if not near then return whole and (mapped and "Somewhere in the shaded area" or "Somewhere in an area seen") or "somewhere near" end
		if near < 0.5 then
			return whole and ((mapped and "Inside the shaded area, within %d yd" or "Inside its area, within %d yd")):format(math.floor(far + 0.5))
				or ("within %s"):format(Fmt.yards(far))
		end
		return whole and ("%d-%d yd away%s"):format(math.floor(near + 0.5), math.floor(far + 0.5), mapped and ", in the shaded area" or "")
			or ("Search area · %d-%d yd"):format(math.floor(near + 0.5), math.floor(far + 0.5))
	elseif k == "roams" then
		if not near then return whole and "Roams" or "roams" end
		return whole and ("Roams   %s"):format(Fmt.yards(near)) or ("roams, %s"):format(Fmt.yards(near))
	end
	return whole and "Its spot is not known yet" or "spot not known"
end

-- a vendor's wares in a few words: how many, and the kind most of them are (the item class)
function Fmt.wares(e)
	if not e.vendor then return "wares not read" end
	local n, kinds, order2 = #e.vendor.rows, {}, {}
	if n == 0 then return e.vendor.whole and "sells nothing" or "wares not read" end
	for _, r in ipairs(e.vendor.rows) do
		local class = R.ItemType(r.item)
		if class then
			if not kinds[class] then order2[#order2 + 1] = class end
			kinds[class] = (kinds[class] or 0) + 1
		end
	end
	table.sort(order2, function(a, b) if kinds[a] ~= kinds[b] then return kinds[a] > kinds[b] end return a < b end)
	local head = Fmt.plural(n, "ware", "wares")
	-- the kind most of them are, when more than half are ("30 wares, most Consumable"); a class's
	-- name is no noun to count by ("12 Weapon", the critique's sixth round)
	if #order2 == 0 or kinds[order2[1]] * 2 <= n then return head end
	return ("%s, most %s"):format(head, order2[1])
end
-- a creature's title as the game gives it (Creatures.lua's C.NpcTitle): nil for an object or none
function Fmt.titleOf(e)
	if not e.npc then return nil end
	local t = C.NpcTitle(e.npc)
	if not t then Fmt.want("npcs", e.npc) end
	return t or (e.claims and e.claims.title) or nil
end
function Fmt.gapsOf(e) return B.Gaps(e, Fmt.titleOf(e)) end

-- A quest at giver e as it stands for this character, from the game's live log and the records:
-- "done" (turned in); "ready" (complete in the log, and this giver takes it: B.Takes); "log" (in the log,
-- or complete but for another giver); "offered" (this character's own list of e offered it);
-- "theirs" (another of the player's characters' list did); "takes" (e takes it, nothing else known)
function Fmt.questState(e, q)
	if R.QuestDone(q) then return "done" end
	if R.QuestReady(q) then return B.Takes(e, q) and "ready" or "log" end
	if R.OnQuest(q) then return "log" end
	if B.OfferedTo(e, q, Fmt.me()) then return "offered" end
	for _, state in pairs(e.offers[q] or {}) do
		if state == "offer" then return "theirs" end
	end
	return "takes"
end
-- a quest's mark by its state; one offered or handed in here by its side of the quest
Fmt.ICONS = { offered = Fmt.ART.quest, ready = Fmt.ART.ready, takes = Fmt.ART.ready, log = Fmt.ART.log, done = Fmt.ART.done, theirs = Fmt.ART.quest }
Fmt.QUEST_WORDS = { done = "turned in", ready = "ready to hand in", log = "in your log", offered = "offered to you",
	theirs = "offered to an alt", takes = "hand-in here" }
-- a giver's page leads with what to do there: hand in, then take, then the rest; turned in last,
-- the newest first
Fmt.QUEST_ORDER = { ready = 1, offered = 2, log = 3, theirs = 4, takes = 5, done = 6 }
-- what a giver holds for this character: how many it offers, are ready there, were turned in
function Fmt.questCounts(e)
	local n = { offered = 0, ready = 0, done = 0 }
	for _, q in ipairs(Fmt.questsOf(e)) do
		local s = Fmt.questState(e, q)
		if n[s] then n[s] = n[s] + 1 end
	end
	return n
end
-- a giver's row's words: what the icons do not say (they say what to take and to hand in), asked
-- of the same fact as its gap (e.read: a list of its quests read), so a row never denies its mark;
-- "none to take" is of the day this character's list was read, never of now (quests open with
-- level and with other quests); what the icons show, the words count
function Fmt.quests(e)
	local n = Fmt.questCounts(e)
	local done = n.done > 0 and ("%d turned in"):format(n.done) or nil
	if not e.read then return Fmt.join(", ", "quests not read", done) end
	-- the icons say there is something; the words say how much
	if n.offered > 0 or n.ready > 0 then
		return Fmt.join(", ", n.ready > 0 and ("%d to hand in"):format(n.ready) or nil, n.offered > 0 and ("%d to take"):format(n.offered) or nil,
			done)
	end
	local mine = e.read[Fmt.me()]
	if mine then return Fmt.join(", ", ("Quests: none (%s)"):format(Fmt.day(mine)), done) end
	-- read by another character, or in a session that named none ("?": no claim of whose)
	local last
	for _, t in pairs(e.read) do if not last or t > last then last = t end end
	return Fmt.join(", ", (e.read["?"] and "quests read %s" or "quests read by an alt %s"):format(Fmt.day(last)), done)
end

-- what the row's second line says of the thing itself, by the list: a creature's title first, the
-- game's own word for what it is
function Fmt.says(e, k)
	local title = Fmt.titleOf(e)
	if k == "vendor" then return Fmt.join(", ", title, B.Fact(e, "repair") and "repairs" or nil, Fmt.wares(e)) end
	if k == "trainer" then return Fmt.join(", ", title, e.trainer and Fmt.plural(#e.trainer.rows, "lesson", "lessons") or "lessons not read") end
	if k == "giver" then return Fmt.join(", ", title, Fmt.quests(e)) end
	if k == "creature" then
		return Fmt.join(", ", title, Fmt.CLASS[e.class or ""], Fmt.levels(e), e.kills > 0 and ("%d killed"):format(e.kills) or nil)
	end
	if k == "object" then
		-- its name says what it gave most: the line, how many more kinds and how often it was opened
		local others = -1
		for _ in pairs(e.gave) do others = others + 1 end
		return Fmt.join(", ", others > 0 and Fmt.plural(others, "more item", "more items") or nil,
			e.opened == 1 and "opened once" or e.opened > 1 and ("opened %d times"):format(e.opened) or nil)
	end
	if k == "service" then
		-- the services it gave, in words (an object's name is its service already)
		local words = {}
		for _, what in ipairs(B.Services(e)) do words[#words + 1] = Fmt.SERVICE[what] end
		return Fmt.join(", ", title, e.npc and table.concat(words, ", ") or nil)
	end
	return ""
end

-- To do's items of e (Book's B.Todo), with this character's quests at it and its place here
function Fmt.todosOf(e, placed, set)
	if set == "recording" then return B.Recording(e, Fmt.titleOf(e), placed) end
	return B.Todo(B.QuestsAt(e) and Fmt.questCounts(e) or nil)
end
Fmt.NO_ICON, Fmt.COIN_ICON = 134400, 133784
Fmt.NOTE_ICON = [[Interface\Icons\INV_Misc_Note_01]]
Fmt.ATLAS = { vendor = "crosshair_buy_32", trainer = "crosshair_trainer_32", giver = S.QUEST.offered,
	service = "chatballon", creature = "vignettekill", object = "vignetteloot" }
local NODES = { [182] = "professions_tracking_herb", [186] = "professions_tracking_ore" }
function Fmt.costsOf(v)
	local out = {}
	if type(v) == "table" then
		for id, n in pairs(v) do out[#out + 1] = { id, n } end
	elseif type(v) == "string" then
		for id, n in v:gmatch("(%d+)%*(%d+)") do out[#out + 1] = { tonumber(id), tonumber(n) } end
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	return out
end
function Fmt.price(w)
	local parts = {}
	if (w.price or 0) > 0 then parts[1] = Fmt.money(w.price) end
	for _, c in ipairs(Fmt.costsOf(w.currencies)) do
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], R.CurrencyIcon(c[1]) or Fmt.NO_ICON)
	end
	for _, c in ipairs(Fmt.costsOf(w.items)) do
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], Fmt.itemIcon(c[1]) or Fmt.NO_ICON)
	end
	local s = table.concat(parts, " ")
	-- a ware sold several at once: its price is for the stack ("10c for 5")
	if s ~= "" and (w.stack or 1) > 1 then s = s .. (" for %d"):format(w.stack) end
	return s
end

-- a boss encounter's name: the packs', else the client's (Encounters.lua), else its bosses' (round
-- R1's compare said "Encounter 236"), else its ID; every page that names one asks here
function Fmt.encounterName(id)
	local enc = C.Claims.Encounter(id)
	local name = enc and enc.name or C.Encounters[id]
	if name then return name end
	local said = {}
	for _, npc in ipairs(enc and enc.bosses or {}) do said[#said + 1] = C.NpcLabel(npc) end
	return #said > 0 and table.concat(said, ", ") or ("Encounter " .. id)
end
-- what others' ware w costs: its coin at each standing (Fmt.prices) and what it costs besides coin, each
-- by its count and its name ("2 Alterac Valley Mark of Honor": the game's, else the packs'), never a
-- bare icon or number ("unnamed" while no source names it)
function Fmt.wareCost(w, own, one)
	local parts = { (one and Fmt.priceAt or Fmt.prices)(w.cost, own, w.stack) }
	for _, c in ipairs(w.costs or {}) do
		local name
		if c.item then
			name = R.ItemName(c.item)
			if not name then
				Fmt.want("items", c.item)
				R.LoadItem(c.item)
				name = C.Claims.ItemName(c.item)
			end
		elseif c.currency then
			name = R.CurrencyName(c.currency)
		end
		parts[#parts + 1] = ("%d %s"):format(c.n, name or "unnamed")
	end
	return Fmt.join("  ", unpack(parts))
end
-- a limited ware: the most any of them read in stock ("limited, at most 5": stockMax over every read,
-- never the stock at one moment)
function Fmt.wareStock(w)
	if not w.limited then return nil end
	return w.stockMax and ("limited, at most %d"):format(w.stockMax) or "limited"
end
-- one price of a ware, lesson or flight (cost as Fmt.prices'), for a row with a name beside it: the price
-- at this character's standing, else, their standing not known or unpriced, the lowest to the highest
-- recorded ("25c to 30c for 5"); nil when none was recorded
function Fmt.priceAt(cost, own, stack)
	if own and (cost[own] or 0) > 0 then return Fmt.forStack(cost[own], stack) end
	local lo, hi
	for st = 4, 8 do
		local c = cost[st] or 0
		if c > 0 then lo, hi = math.min(lo or c, c), math.max(hi or c, c) end
	end
	if not lo then return nil end
	return lo == hi and Fmt.forStack(lo, stack) or (Fmt.money(lo) .. " to " .. Fmt.forStack(hi, stack))
end
-- copper as a price of stack (a ware sold several at once: "10c for 5")
function Fmt.forStack(copper, stack)
	return Fmt.money(copper) .. ((stack or 1) > 1 and (" for %d"):format(stack) or "")
end
-- what a ware, lesson or flight costs at each standing other players recorded (cost: { [standing
-- 4..8] = copper }, each for stack): the price at this character's own standing first, plain, then
-- every other one by its standing's name ("27c  Neutral 30c  Honored 25c"); with no price at their
-- standing, or their standing not known, each by its name. nil when none was recorded above nothing
function Fmt.prices(cost, own, stack)
	local parts = {}
	if own and (cost[own] or 0) > 0 then parts[1] = Fmt.forStack(cost[own], stack) end
	for st = 4, 8 do
		if st ~= own and (cost[st] or 0) > 0 then
			parts[#parts + 1] = (R.StandingName(st) or ("Standing %d"):format(st)) .. " " .. Fmt.forStack(cost[st], stack)
		end
	end
	return #parts > 0 and table.concat(parts, "  ") or nil
end

-- an entry's own icon, on a row and a pin alike: a node by its kind, a vendor that repairs (our read, else
-- others' when ours never said) the game's repair cursor, else its kind's
Fmt.REPAIR_ATLAS = "crosshair_repairnpc_32"
function Fmt.entryAtlas(e)
	if e.gather and NODES[e.gather] then return NODES[e.gather] end
	local kind = B.Word(e)
	local repairs = B.Fact(e, "repair")
	if repairs == nil then repairs = B.Claimed(e, "repair") end
	if kind == "vendor" and repairs then return Fmt.REPAIR_ATLAS end
	return Fmt.ATLAS[kind]
end
-- a row's icon: the game's "?" or "!" for a giver with a quest to hand in or to take, else its own
local function rowIcon(e, item)
	if item.ready then return Fmt.ART.ready end
	if item.offered then return Fmt.ART.quest end
	return Fmt.entryAtlas(e)
end

-- A reaction from one faction alone leaves the other unknown.
function Fmt.npcSide(e)
	if not e.npc then return end
	local c = e.claims
	if c and c.side then return c.side end
	local r = c and c.react
	local a,h = r and r.A, r and r.H
	if a and h then
		if a >= 4 and h < 4 then return "A" end
		if h >= 4 and a < 4 then return "H" end
		return
	end
	local b = C.Claims.BaselineNpc(e.npc)
	local side = b and b.side
	if not Fmt.SIDE[side] then return end
	if a and (a >= 4) ~= (side == "A") or h and (h >= 4) ~= (side == "H") then return end
	return side, true
end
function Fmt.thingBase(e)
	local name = Fmt.join(" · ", Fmt.nameOf(e), Fmt.SIDE[Fmt.npcSide(e)])
	local base = { name = name, mark = #Fmt.gapsOf(e) > 0, unseen = e.unseen }
	if B.QuestsAt(e) then
		local q = Fmt.questCounts(e)
		base.offered, base.ready = q.offered > 0, q.ready > 0
	end
	base.atlas, base.icon = rowIcon(e, base)
	return base
end
-- An encounter's pull spots: where other players' records say it was pulled (EG Link's positions:
-- the instance and its world yards, with the client's zone map where one holds the ground), each
-- { pulled, instance, zone }. No yards: whether those x and y are UnitPosition's in the same order is
-- unproven, so a distance from them would be a guess.
function Fmt.pullSpots(enc)
	local inst = enc.map and C.Claims.Instance(enc.map)
	local out = {}
	for _, p in ipairs(enc.positions or {}) do
		out[#out + 1] = { pulled = true, instance = p.map,
			zone = (p.uiMap and p.uiMap > 0 and Fmt.zoneName(p.uiMap)) or (inst and inst.name) or nil }
	end
	return out
end
-- a boss's places in others' records: the pull spots of the encounters it is a boss of
function Fmt.bossSpots(npc)
	local out = {}
	for _, eid in ipairs(npc and C.Claims.BossEncounters(npc) or {}) do
		local enc = C.Claims.Encounter(eid)
		for _, sp in ipairs(enc and Fmt.pullSpots(enc) or {}) do out[#out + 1] = sp end
	end
	return out
end
-- A place's words, the one way every page, row and panel says it: spots (nearest first, each with
-- a zone) as the zone of the first; pull spots counted ("1 spot in Blackrock Depths"); nil none.
function Fmt.placeWords(spots)
	local s = spots and spots[1]
	if not (s and s.zone) then return nil end
	if s.locationKind=="reference" then return s.zone .. " · " .. C.Claims.REFERENCE end
	if s.locationKind=="area" then return "Search area · " .. s.zone end
	if s.precision=="estimated" then return "Estimated spot · " .. s.zone end
	if not s.pulled then return s.zone end
	local n = 0
	for _, o in ipairs(spots) do if o.pulled and o.zone == s.zone then n = n + 1 end end
	return ("%s in %s"):format(Fmt.plural(n, "spot", "spots"), s.zone)
end
function Fmt.instanceName(area)
	return C.Claims.InstanceName(area) or R.AreaName(area) or "instance " .. area
end
local function context(e)
	local boss = Fmt.placeWords(e.npc and Fmt.bossSpots(e.npc))
	if boss then return boss end
	local b = C.Claims.Baseline(e)
	if not b then return end
	local area = b.instances[1]
	return area and "Inside " .. Fmt.instanceName(area) or Fmt.referenceZone(b.zone), C.Claims.REFERENCE
end
function Fmt.context(e)
	local place, source = context(e)
	if place then return Fmt.join(" · ",place,source) end
end
function Fmt.lastSeen(e,row)
	if row then return row.map, Fmt.zoneName(row.map) end
	return nil, context(e) or ""
end
function Fmt.referenceZone(zone)
	if not zone or zone == "" then return end
	local area = tonumber((zone:match("^inst:(%d+)")))
	if area then return C.Claims.InstanceName(area) or R.AreaName(area) end
	area = tonumber((zone:match("^area:(%d+)")))
	if area then return R.AreaName(area) end
	if tonumber(zone) > 0 then return Fmt.zoneName(tonumber(zone)) end
end
-- the names of the first few things, "A, B…" (plain text: captions read in Style.CAPTION)
function Fmt.names(list, n)
	local out = {}
	for i = 1, #list do
		local name = (list[i].name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
		if name ~= "" then
			out[#out + 1] = name
			if #out >= n then break end
		end
	end
	if #out == 0 then return Fmt.PENDING end
	return table.concat(out, ", ") .. (#list > #out and "…" or "")
end
-- a day as the item page says one: "4 Dec"
function Fmt.dayWords(t)
	if not (t and t > 0) then return nil end
	return tonumber(date("%d", t)) .. date(" %b", t)
end
-- other players' records as the player reads them, plainly and short: "EG Link, 3+ players" (the
-- player, 2026-12-11: no build or file talk on a page; the Credits page names the source whole)
function Fmt.egWords(build, sources, dataset)
	return Fmt.join(", ", "EG Link", sources and ("%d+ players"):format(sources) or nil)
end
-- a character's newest of a table of reads keyed by character (Book's): this character's, else the
-- newest any character made, and whether it is another character's; nil for none
function Fmt.mineElseNewest(per)
	if not per then return nil end
	local f, other = per[Fmt.me()], false
	if not f then
		for _, x in pairs(per) do if not f or (x.t or 0) > (f.t or 0) then f, other = x, true end end
	end
	return f, other
end
Fmt.ANOTHER = " (another character)"
Fmt.SIDE = { A = "Alliance", H = "Horde" }
-- the side a thing or quest is for (others' "A", "H", "AH") when it is not this character's: its name
function Fmt.otherSide(side)
	local mine = (R.PlayerFaction() or ""):sub(1, 1)
	if not Fmt.SIDE[side or ""] or mine == "" or side == mine then return nil end
	return Fmt.SIDE[side]
end

-- Heat uses four share and confidence bins. Ten looks qualify an empty square.
Fmt.OCC_BINS, Fmt.OCC_EMPTY = 4, T.EMPTY
