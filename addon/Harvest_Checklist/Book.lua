-- B.Add owns only personal observations. Catalogue queries receive joined views from BookStore.
-- An entry, by creature ID ({ npc }) or object ID ({ object }):
--   maps      uiMapID -> the server's time it was last recorded there (any record of it there)
--   first, last   the server's times it was first and last recorded
--   level     { lo, hi } of the levels its units read (none while hidden or never read)
--   class     its classification as last read ("normal", "elite", "rare", "rareelite", ...)
--   reaction, them   its reaction to the player and the player's to it, as last read
--   ctype, uclass, pvp   its creature type and unit class (the game's IDs) and whether it was PvP
--             flagged, each as last read (its level is the range of every one read)
--   reactions   character -> { r, t }: its reaction to that character as that character's newest
--             record of it read (a unit, a shop, lessons): the standing the prices it gives are at
--   attack    some character could attack it (a unit read with UnitCanAttack's yes)
--   kills     kills of it by the player or the pet (Harvest's kill lines)
--   corpses, empty   a creature's: its corpses' loot windows opened, and those that held nothing
--             (an empty window Harvest tied to its corpse is a kill window with nothing in it,
--             schema 17)
--   vendor, trainer   the list read: { rows, reaction (its reaction to whoever read it: the
--             prices are for it), time, whole (nothing left out: no row hidden, for a trainer no
--             filter on), by (the character whose read it was: a trainer's list with a filter on is
--             what that character could learn then), filtered (a trainer's: true a filter was off,
--             nil not known: a read before schema 5, Records.lua), hid (rows the game hid) }; the
--             last whole one, else the last one while none was whole. A trainer's row teaches a
--             spell, or an item (schema 17)
--   facts     name -> its value: a fact newer records carry and older ones lack (B.FACTS, B.Fact:
--             whether a vendor repairs, schema 16; a trainer's kind, C_Trainer.GetTrainerType: 0
--             general (class trainers, weapon masters), 2 a profession's, 3 a pet trainer's, schema
--             17); absent while no record has said it
--   windows   what -> the server's time it first opened: Harvest's dialog lines (gossip,
--             merchant, quest, text, trainer (from schema 17), and the game's other interaction windows by name: banker,
--             taxiNode, binder, mailInfo, auctioneer, stableMaster...)
--   offers    quest -> { [character] = its state in that character's last list of the giver that
--             showed it ("offer", "active", "ready"); an offer lapses when a later whole list of
--             that character's lacks it }: whose list it was is kept, so a quest is
--             "new" only from this character's own list, and the giver takes a quest only where a
--             list showed it active or ready, or its reward window opened (B.Takes)
--   read      character -> the server's time its list of the giver's quests was last read (an offer
--             record whose rows are known, none included: the gossip window, the quest greeting,
--             a quest's detail, progress or reward window; a hand-in line, the reward window as
--             Harvest wrote it before); nil while none was: a giver none was
--             read of has its quests still to learn
--   handins   quest -> { [character] = the server's time its reward window first opened for it }
--   (an object that gave or took a quest has offers and handins too: a wanted board is a giver)
--   opened, gather   an object's: times opened (a loot or dialog window), and the gathering cast's
--             skill line that opened it (182 Herbalism, 186 Mining)
--   fish      an object's: a fishing catch came from it (the bobber: Windows.lua's catch's source
--             is the bobber, never the school), so it is no thing of the world's and no list holds it
--   gave      an object's: item -> how many its loot windows gave (what names a node: its herb)
--   windows   an object's too: the game's interaction windows it opened (a mailbox's mailInfo)
--   gossip    what -> true: the services its gossip window's options offer as its last list showed
--             them (Harvest's gossip line: each option's icon, or the icon the game sets in its place
--             (override, schema 17), the game's fixed art of a service,
--             GOSSIP below), by the name Harvest gives that service's own window: an innkeeper whose
--             options offer binder and merchant is an innkeeper and a vendor before either opened
--             (the research pass, 2026-12-04: 71 gossip lines named services no window had)
--   points    an object's: uiMapID -> { { x, y }, ... }, where the player stood as it was opened
--   approached, failed   observations and failed attempts kept apart from openings
local B = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Book = B

-- the lists, in the order the window shows them: { key, name, of(entry) }. Creatures and
-- objects are the ones no other list holds: a vendor is found under Vendors, never twice.
local SERVICE_SKIP = { gossip = true, merchant = true, quest = true, text = true, trainer = true }
-- A gossip option's icon (GossipInfo's icon: the game's fixed art, Interface/GossipFrame/*GossipIcon,
-- by file ID, as the journal holds them) as the service it offers, by the name Harvest gives that
-- service's window; the plain chat bubble (132053) offers none
B.BANKS = { banker = true, characterBanker = true, accountBanker = true } -- the bank's windows by Harvest's names
B.GOSSIP = { [132050] = "banker", [132051] = "battleMaster", [132052] = "binder", [132054] = "spiritHealer",
	[132057] = "taxiNode", [132058] = "trainer", [132060] = "merchant" }
-- the services entry e gave or offers (its windows, its gossip options: Harvest's names), sorted
function B.Services(e)
	local out, has = {}, {}
	for _, t in ipairs({ e.windows or {}, e.gossip or {}, e.claims and e.claims.windows or {} }) do
		for what in pairs(t) do
			if not SERVICE_SKIP[what] and not has[what] then
				has[what] = true
				out[#out + 1] = what
			end
		end
	end
	table.sort(out)
	return out
end
-- whether e gave or offers a service (B.Services' first, with no table made: every list asks it)
local function service(e)
	for what in pairs(e.windows) do
		if not SERVICE_SKIP[what] then return true end
	end
	for what in pairs(e.gossip or {}) do
		if not SERVICE_SKIP[what] then return true end
	end
	for what in pairs(e.claims and e.claims.windows or {}) do
		if not SERVICE_SKIP[what] then return true end
	end
	return false
end
-- a service of e's: a window of ours, a gossip option of ours, or one other players opened (claims)
local function claimed(e, what) return e.claims ~= nil and e.claims.windows[what] ~= nil end
local function offers(e, what) return (e.windows[what] or (e.gossip and e.gossip[what]) or claimed(e, what)) and true or false end
B.Offers = offers
local function vendor(e) return e.npc and (e.vendor or offers(e, "merchant")) and true or false end
local function trainer(e) return e.npc ~= nil and (e.trainer ~= nil or offers(e, "trainer")) end
local function giver(e)
	return (next(e.offers) or next(e.handins) or e.windows.quest
		or (e.claims and (next(e.claims.offers) or next(e.claims.takes)))) and true or false
end
-- An object is listed once opened (a loot or a dialog window: one the player only stood at, a door
-- or a chair at the soft target, is no find), never a fishing bobber; one that gave or took a
-- quest is a quest giver.
B.KINDS = {
	{ key = "vendor", name = "Vendors", of = vendor },
	{ key = "trainer", name = "Trainers", of = trainer },
	{ key = "giver", name = "Quest givers", of = function(e) return not e.fish and giver(e) end },
	{ key = "service", name = "Services", of = function(e) return not e.fish and service(e) end },
	{ key = "creature", name = "Creatures", of = function(e) return e.npc ~= nil end },
	{ key = "object", name = "Objects", of = function(e)
		return e.object and not e.fish and (e.opened > 0 or e.unseen)
	end },
	{ key = "gather", name = "Gathering", of = function(e) return e.gather ~= nil and not e.fish end },
}

-- what entry e is, in one word: the first kind (B.KINDS' order) that holds it; nil for one no
-- list holds (an object never opened, a fishing bobber). Nearby's one list says it of every row.
function B.KindOf(e)
	for _, k in ipairs(B.KINDS) do
		if k.of(e) then return k.key end
	end
	return nil
end
-- what entry e is called, in one word: its kind (B.KindOf), else what it is, a creature or an object
-- (one no list holds still has a page: an object only other players opened, a bobber)
function B.Word(e) return B.KindOf(e) or (e.npc and "creature" or "object") end
-- Only unseen services and quest contacts warrant a visit.
function B.NeedsVisit(kind) return kind ~= nil and kind ~= "creature" and kind ~= "object" end
-- whether Nearby's filter holds entry e: "all" every entry some kind holds, else that kind's
function B.Holds(e, filter)
	if filter == "all" then return B.KindOf(e) ~= nil end
	for _, k in ipairs(B.KINDS) do
		if k.key == filter then return k.of(e) end
	end
	return false
end

-- whether e gives or takes quests: its records name one (what it holds for a character the
-- window asks of the game's live log)
function B.QuestsAt(e) return (next(e.offers) or next(e.handins)) and true or false end

-- A window for an active quest is not an offer.
function B.Gives(e, q)
	for _, state in pairs(e.offers[q] or {}) do
		if state == "offer" then return true end
	end
	return false
end
-- whether giver e takes quest q: a list of it showed the quest active or ready, or its reward
-- window opened (a quest taken from one NPC may be handed in to another: only these say which)
function B.Takes(e, q)
	if e.handins[q] then return true end
	for _, state in pairs(e.offers[q] or {}) do
		if state == "active" or state == "ready" then return true end
	end
	return false
end
-- whether character's own list of giver e offered quest q
function B.OfferedTo(e, q, character)
	local by = e.offers[q]
	return by ~= nil and by[character or "?"] == "offer"
end

-- Use a plain record: folding and a restored observation have identical fields.
function B.OnZone(rec, z)
	if not z then return rec end
	local out = {}
	for k,v in pairs(rec) do out[k] = v end
	out.map = z.map
	out.x = (rec.x / 1000 - z.x0) / (z.x1 - z.x0) * 1000
	out.y = (rec.y / 1000 - z.y0) / (z.y1 - z.y0) * 1000
	return out
end

-- Monotonic revision counters for derived caches (persisted across dev-load reloads).
local rev = WC and WC.Kept and WC.Kept("HarvestChecklist/BookRev") or {}
local revGen, revRecipe = rev.gen or 0, rev.recipe or 0
local npcRev, objRev, itemRev, questRev = rev.npc, rev.obj, rev.item, rev.quest
function B.Gen() return revGen end
function B.TouchGen()
	revGen = revGen + 1
	rev.gen = revGen
	return revGen
end
function B.EntityRev(key, id)
	if id ~= nil then
		if key == "npc" then return npcRev and npcRev[id] or 0 end
		if key == "object" then return objRev and objRev[id] or 0 end
		return 0
	end
	if type(key) ~= "string" then return 0 end
	local side, num = key:match("^(%a+):(%d+)$")
	num = tonumber(num)
	if not num then return 0 end
	if side == "npc" then return npcRev and npcRev[num] or 0 end
	if side == "object" then return objRev and objRev[num] or 0 end
	return 0
end
function B.ItemRev(id) return itemRev and itemRev[id] or 0 end
function B.QuestRev(id) return questRev and questRev[id] or 0 end
function B.RecipeRev() return revRecipe end
local function bumpItem(id)
	if not id then return end
	if not itemRev then itemRev = {}; rev.item = itemRev end
	itemRev[id] = (itemRev[id] or 0) + 1
end
local function bumpQuest(id)
	if not id then return end
	if not questRev then questRev = {}; rev.quest = questRev end
	questRev[id] = (questRev[id] or 0) + 1
end

function B.Facts()
	revGen = revGen + 1
	rev.gen = revGen
	return { npcs = {}, objects = {}, quests = {}, flights = {}, items = {} }
end

-- Upgrade a verified format-19 book root in place into format 20's book.items directory
-- without dirtying untouched npc/object/quest blocks, then drop obsolete made/variants dirs.
function B.Migrate19(b, tx, cut, pause)
	local K = HarvestChecklist.Checkpoint
	local items = {}
	local function bucket(id, field)
		local f = items[id]
		if not f then f = {}; items[id] = f end
		local t = f[field]
		if not t then t = {}; f[field] = t end
		return t
	end
	if rawget(b, "made") then
		for id in K.Keys(b.made) do
			pause()
			local per = b.made[id]
			if tx.rejected then return end
			if per then
				local out = bucket(id, "made")
				for who, m in pairs(per) do out[who] = { n = m.n, units = m.units, t = m.t } end
			end
		end
	end
	if rawget(b, "variants") then
		for id in K.Keys(b.variants) do
			pause()
			local per = b.variants[id]
			if tx.rejected then return end
			if per then
				local out = bucket(id, "variants")
				for k, v in pairs(per) do
					local src, sid = v.src, v.id
					if not src and type(v.from) == "table" then
						local fk = next(v.from)
						if type(fk) == "string" then
							local s, n = fk:match("^(%a+):(%d+)$")
							if s and n then src, sid = s, tonumber(n) end
						end
					end
					out[k] = { suffix = v.suffix, bonus = v.bonus, n = v.n, t = v.t, src = src, id = sid }
				end
			end
		end
	end
	for npc in K.Keys(b.npcs) do
		pause()
		local e = b.npcs[npc]
		if tx.rejected then return end
		if e then
			if e.vendor and e.vendor.rows then
				local v = e.vendor
				for _, row in ipairs(v.rows) do
					if row.item then
						bucket(row.item, "vendors")[npc] = { t = v.time, by = v.by, reaction = v.reaction }
					end
				end
			end
			if e.trainer and e.trainer.rows then
				local tr = e.trainer
				for _, row in ipairs(tr.rows) do
					if row.item then
						bucket(row.item, "trainers")[npc] = { t = tr.time, by = tr.by }
					end
				end
			end
		end
	end
	for q in K.Keys(b.quests) do
		pause()
		local qf = b.quests[q]
		if tx.rejected then return end
		if qf and qf.handin then
			for who, h in pairs(qf.handin) do
				for item, n in pairs(h.rewards or {}) do
					local by = bucket(item, "rewards")
					by[q] = by[q] or {}
					by[q][who] = { t = h.t, choice = false, quantity = n }
				end
				for item, n in pairs(h.choices or {}) do
					local by = bucket(item, "rewards")
					by[q] = by[q] or {}
					by[q][who] = { t = h.t, choice = true, quantity = n }
				end
			end
		end
	end
	for obj in K.Keys(b.objects) do
		pause()
		local e = b.objects[obj]
		if tx.rejected then return end
		if e and not e.fish and e.gave and next(e.gave) then
			local way = e.gather == 182 and "herb" or e.gather == 186 and "mine" or "open"
			local row = { type = way, object = obj, t = e.last }
			local key = B.LootKey(row)
			for item in pairs(e.gave) do
				bucket(item, "loot")[key] = row
			end
		end
	end
	tx.seq, tx.line = cut, 1
	for id, facts in pairs(items) do
		pause()
		b.items[id] = facts
	end
	tx.line = nil
	K.DropDir(tx, "book", "made")
	K.DropDir(tx, "book", "variants")
end

local GATHER = { herb = 182, mine = 186 }
-- the giver's windows that list all it has for the player: an offer line of one of these with
-- nothing hidden is whole
local WHOLE = { gossip = true, greeting = true }

function B.blank(npc, object)
	return npc and { npc = npc, maps = {}, windows = {}, offers = {}, handins = {}, kills = 0, corpses = 0, empty = 0 }
		or { object = object, maps = {}, opened = 0, points = {}, approached = {}, failed = {}, gave = {}, windows = {}, offers = {}, handins = {} }
end
local function entry(b, npc, object)
	local t, id = npc and b.npcs or b.objects, npc or object
	local e = t[id]
	if not e then
		e = B.blank(npc, object)
		t[id] = e
	end
	return e
end

-- a fact of B.FACTS that other players' records say (Claims: whether a vendor repairs, a trainer's
-- kind); nil when none says; only ever shown as theirs
local CLAIMED = { repair = "repairs", trainerType = "trainerType" }
function B.Claimed(e, name)
	return e.claims and CLAIMED[name] and e.claims[CLAIMED[name]]
end

-- the record seen at time on its map: the entry's times and maps
local function seen(e, rec, time)
	if time then
		if not e.first or time < e.first then e.first = time end
		if not e.last or time > e.last then e.last = time end
	end
	if rec.map and rec.map > 0 then
		local was = e.maps[rec.map]
		if not was or (time and time > was) then e.maps[rec.map] = time or was or 0 end
	end
end

-- where the player stood at an object: one point per whole thousandth of the map
-- a point into list l (a map's): one a whole thousandth, the earliest record's there (has: the whole
-- thousandths held), the list in order of place (x, then y): neither depends on the order records came
-- in (live ones fold before the journal's older ones), nor then what is made of them (B.ObjectSpots)
local function keepPoint(l, x, y, time)
	local fx, fy = math.floor(x), math.floor(y)
	local k = fx .. " " .. fy
	if l.has[k] then
		for i, q in ipairs(l) do
			if math.floor(q.x) == fx and math.floor(q.y) == fy then
				if not (time and (not q.t or time < q.t)) then return end
				table.remove(l, i)
				break
			end
		end
	end
	local p = { x = x, y = y, t = time }
	l.has[k] = true
	local at = #l + 1
	for i, q in ipairs(l) do
		if x < q.x or (x == q.x and y < q.y) then
			at = i
			break
		end
	end
	table.insert(l, at, p)
end
local function point(e, rec, time, field)
	if not (rec.map and rec.map > 0 and rec.x and rec.y) then return end
	local maps = e[field or "points"]
	local l = maps[rec.map] or { has = {} }
	maps[rec.map] = l
	e.positionRev = (e.positionRev or 0) + 1
	keepPoint(l, rec.x, rec.y, time)
end

-- a list read (vendor, trainer): the last whole one, else the last while none was; a list whose
-- rows are unknown (a line's "-", read back as nil; never "." a list known empty) is no read
local function list(e, kind, rec, time, whole, character)
	if rec.rows == nil then return false end
	local was = e[kind]
	if was and was.whole and not whole then return false end
	if was and was.time and time and time < was.time and (was.whole or not whole) then return false end
	e[kind] = { rows = rec.rows, reaction = rec.reaction, time = time, whole = whole, by = character,
		filtered = rec.filtered, hid = rec.hid }
	return true
end

-- A fact of a thing some of its records carry and older ones lack (a field Harvest began to write
-- at a schema): known (its value; false a known no) or not known (nil), never guessed from what
-- lacks it. The newest record that carries it says it, whichever list that record's rows are kept
-- in (a shop read with a row hidden still says whether its keeper repairs). Each fact: the record
-- kind and field it comes from, and what would check it where it is not known.
B.FACTS = {
	repair = { kind = "vendor", field = "repair", check = "Open its shop" },       -- schema 16
	trainerType = { kind = "trainer", field = "type", check = "Open its lessons" }, -- schema 17
}
local function fact(e, rec, time)
	for name, f in pairs(B.FACTS) do
		local v = f.kind == rec.kind and rec[f.field]
		if f.kind == rec.kind and v ~= nil then
			e.facts, e.factAt = e.facts or {}, e.factAt or {}
			local at = e.factAt[name]
			if not at or not time or time >= at then
				e.facts[name], e.factAt[name] = v, time or at or 0
			end
		end
	end
end
-- fact name (B.FACTS) of e: its value, false a known no, nil not known
function B.Fact(e, name)
	return e.facts and e.facts[name]
end

-- a giver's quests read by character at time: an offer record whose rows are known, or a
-- reward window (a hand-in line, as an offer line with the reward window since round 4: one
-- window, one rule)
local function read(e, time, character)
	e.read = e.read or {}
	local was = e.read[character]
	if not was or (time and time > was) then e.read[character] = time or was or 0 end
end

-- the giver of a quest record (an offer or a hand-in): an NPC's entry or an object's, and its side
local function giverOf(b, rec, time)
	if not rec.id then return nil end
	if rec.src == "npc" then return entry(b, rec.id), "npc" end
	if rec.src == "object" then
		local e = entry(b,nil,rec.id)
		point(e,rec,time)
		return e,"object"
	end
end

-- its reaction to character, as read at time (the newest kept)
local function reacted(e, rec, time, character)
	if not rec.reaction then return end
	e.reactions = e.reactions or {}
	local was = e.reactions[character]
	if not was or not was.t or (time and time >= was.t) then e.reactions[character] = { r = rec.reaction, t = time } end
end
-- creature e's reaction to character as that character's newest record read it; nil when none did
function B.ReactionOf(e, character)
	local r = e.reactions and e.reactions[character]
	return r and r.r or nil
end

-- What Harvest's records say of quest q (b.quests[q], made at its first): { frequency (the game's:
-- 1 daily, 2 weekly) and repeatable, as an offer of it last said; trivial = { [character] = whether
-- it was grey to them }; line (its quest line, as a map's quest lines gave it); handin = { [character]
-- = their newest reward window's { took (items its progress window asked), currencies, rewards,
-- choices (items: n), coin, xp, spells ("id,id"), skill (points), t } }; turnin = { [character] =
-- their newest turn-in's { coin, xp, t } } (coin and experience are a character's at their level);
-- creatures = { [npc] = true } whose tooltips named it; ticks = { [character] = { [objective] = their
-- newest count { have, need, t } } }; done = { [objective] = { [map] = { {x, y}, ... } } } where any
-- character's ticked (where it is done); areas, lines = { [map] = { {x, y}, ... } } where the map put
-- it (its quest areas, the quest lines' offers) }
local function questOf(b, q)
	b.quests = b.quests or {}
	local qf = b.quests[q]
	if not qf then
		qf = { trivial = {}, creatures = {}, handin = {}, turnin = {}, ticks = {}, done = {}, areas = {}, lines = {} }
		b.quests[q] = qf
	end
	bumpQuest(q)
	return qf
end
-- what Harvest's records say of quest q (questOf's shape); nil when none says anything
function B.Quest(b, q) return b.quests and b.quests[q] end
-- a list of "id:n" (read back) or { [id] = n } (live) as { [id] = n }; nil for nil
local function counts(v)
	if type(v) == "table" then return v end
	if type(v) ~= "string" then return nil end
	local out = {}
	for id, n in v:gmatch("(%d+):(%d+)") do out[tonumber(id)] = tonumber(n) end
	return out
end
-- a point once per whole thousandth of the map into list
local function pointInto(lists, map, x, y, time, source)
	if not (map and x and y) then return end
	local l = lists[map] or { has = {}, source = source }
	lists[map] = l
	keepPoint(l, x, y, time)
end
-- the first time a window of e's was used (e.windows[what]): the earliest record's
local function firstUse(e, what, time)
	local was = e.windows[what]
	if not was or (time and time < was) then e.windows[what] = time or was or 0 end
end
local function newer(was, time) return not was or not was.t or not time or time >= was.t end
-- t[name] = v as the newest record says it: kept with its time (times[name]), so an older record
-- arriving later never overwrites it (live records fold before the journal's older chunks are read,
-- 2026-12-05: whatever the order, the same answer)
local function latest(t, times, name, v, time)
	local was = times[name]
	if was and time and time < was then return end
	t[name], times[name] = v, time or was or 0
end
local function timesOf(t)
	t.lastAt = t.lastAt or {}
	return t.lastAt
end
-- a quest q offered by giver e to character at time (state "offer", or another the row says), or
-- lapsed (state nil); the newest says it. A whole list (the gossip window, the greeting) is all the
-- giver had for them then: e.whole[character] keeps the newest one's time and quests, and an offer
-- older than it that it did not show has lapsed, whichever arrived first
local function offerState(e, q, character, state, time)
	e.offerAt = e.offerAt or {}
	local at = e.offerAt[q] or {}
	e.offerAt[q] = at
	local was = at[character]
	if was and time and time < was then return end
	at[character] = time or was or 0
	local w = e.whole and e.whole[character]
	if state and w and time and time < w.t and not w.shows[q] then state = nil end
	local by = e.offers[q]
	local prev = by and by[character]
	if state then
		if not by then
			by = {}
			e.offers[q] = by
		end
		by[character] = state
	elseif by then
		by[character] = nil
		if not next(by) then e.offers[q] = nil end
	end
	if prev ~= state then bumpQuest(q) end
end

-- whether a loot window's items (or currencies) hold anything: live, a table of ID -> count; read
-- back, Harvest's "id:n,id:n" text ("" for "." known empty; nil unknown or none)
local function held(v)
	if type(v) == "table" then return next(v) ~= nil end
	return type(v) == "string" and v:find("%d") ~= nil
end

-- Record positive sightings independently of the latest complete shop or quest window.
local function observed(b, item, field, changed)
	local facts = b.items[item] or {}
	b.items[item] = facts
	facts[field] = facts[field] or {}
	bumpItem(item)
	if changed then changed[item] = true end
	return facts[field]
end
local byKind = {}
byKind.unit = function(b, rec, time, character, kind)
	if not rec.npc then return nil end
	local e = entry(b, rec.npc)
	seen(e, rec, time)
	if type(rec.level) == "number" and rec.level > 0 then
		local l = e.level
		if not l then e.level = { lo = rec.level, hi = rec.level }
		else l.lo, l.hi = math.min(l.lo, rec.level), math.max(l.hi, rec.level) end
	end
	local at = timesOf(e)
	if rec.class then latest(e, at, "class", rec.class, time) end
	if rec.reaction then latest(e, at, "reaction", rec.reaction, time) end
	reacted(e, rec, time, character)
	-- the quests its tooltip named (none read when the game said it bears on none)
	if rec.related ~= false and rec.quests then
		for q in tostring(rec.quests):gmatch("%d+") do questOf(b, tonumber(q)).creatures[rec.npc] = true end
	end
	if rec.them then latest(e, at, "them", rec.them, time) end
	-- what it is, as last read: its creature type and unit class (the game's IDs), PvP flag
	if rec.ctype then latest(e, at, "ctype", rec.ctype, time) end
	if rec.uclass then latest(e, at, "uclass", rec.uclass, time) end
	if rec.pvp ~= nil then latest(e, at, "pvp", rec.pvp, time) end
	if rec.attack then e.attack = true end
	return "npc", rec.npc
end
byKind.edge = function(b, rec, time, character, kind)
	local id = rec.npc or rec.id
	if not id then return nil end
	seen(entry(b, id), rec, time)
	return "npc", id
end
-- a vignette of a creature's: where it stood, as an edge says
byKind.vignette = function(b, rec, time, character, kind)
	if rec.src ~= "npc" then return nil end
	return byKind.edge(b, rec, time, character, kind)
end
byKind.dialog = function(b, rec, time, character, kind)
	-- when each character last opened its bank (the bank's contents as the game last read them); a
	-- record of no known time says nothing of when
	if B.BANKS[rec.what] and time and character then
		b.banked = b.banked or {}
		b.banked[character] = math.max(b.banked[character] or time, time)
	end
	if not rec.id then return nil end
	if rec.src == "object" then
		local e = entry(b, nil, rec.id)
		seen(e, rec, time)
		point(e, rec, time)
		e.opened = e.opened + 1
		if rec.what then firstUse(e, rec.what, time) end
		return "object", rec.id
	end
	if rec.src ~= "npc" then return nil end
	local e = entry(b, rec.id)
	seen(e, rec, time)
	if rec.what then firstUse(e, rec.what, time) end
	return "npc", rec.id
end
byKind.interaction = byKind.dialog
byKind.recipes = function(b, rec, time, character, kind)
	-- the recipes each character knows (a profession window's list): b.recipes[character][spell]
	b.recipes = b.recipes or {}
	local known = b.recipes[character] or {}
	b.recipes[character] = known
	for _, r in ipairs(type(rec.rows) == "table" and rec.rows or {}) do
		if type(r) == "table" and r.spell then known[r.spell] = true end
	end
	revRecipe = revRecipe + 1
	rev.recipe = revRecipe
	return nil
end
byKind.vendor = function(b, rec, time, character, kind, changed)
	if not rec.npc then return nil end
	if kind == "vendor" then
		for _, row in ipairs(rec.rows or {}) do
			if row.item then
				local sellers = observed(b, row.item, "vendors", changed)
				if newer(sellers[rec.npc], time) then
					sellers[rec.npc] = { t = time, by = character, reaction = rec.reaction }
				end
			end
		end
	end
	local e = entry(b, rec.npc)
	seen(e, rec, time)
	local whole = rec.hid == nil and (kind == "vendor" or rec.filtered == false)
	local previous = e[kind]
	if list(e, kind, rec, time, whole, character) and previous then
		for _, w in ipairs(previous.rows) do
			if w.item then
				bumpItem(w.item)
				if changed then changed[w.item] = true end
			end
		end
	end
	reacted(e, rec, time, character)
	fact(e, rec, time)
	return "npc", rec.npc
end
byKind.trainer = function(b, rec, time, character, kind, changed)
	if rec.npc then
		b.trainerSpells = b.trainerSpells or {}
		local anySpell
		for _, row in ipairs(rec.rows or {}) do
			if row.spell then
				local tutors = b.trainerSpells[row.spell] or {}
				b.trainerSpells[row.spell] = tutors
				tutors[rec.npc] = true
				anySpell = true
			end
			if row.item then
				local tutors = observed(b, row.item, "trainers", changed)
				if newer(tutors[rec.npc], time) then tutors[rec.npc] = { t = time, by = character } end
			end
		end
		if anySpell then revRecipe = revRecipe + 1; rev.recipe = revRecipe end
	end
	return byKind.vendor(b, rec, time, character, kind, changed)
end
byKind.offer = function(b, rec, time, character, kind)
	local e, side = giverOf(b, rec, time)
	if not e then return nil end
	seen(e, rec, time)
	if rec.rows ~= nil then read(e, time, character) end
	local shows = {}
	for _, row in ipairs(rec.rows or {}) do
		if row.quest then
			local qf = questOf(b, row.quest)
			local at = timesOf(qf)
			if row.frequency ~= nil then latest(qf, at, "frequency", row.frequency, time) end
			if row.repeatable ~= nil then latest(qf, at, "repeatable", row.repeatable, time) end
			if row.trivial ~= nil then
				qf.trivialAt = qf.trivialAt or {}
				latest(qf.trivial, qf.trivialAt, character, row.trivial, time)
			end
			shows[row.quest] = true
		end
	end
	-- a whole list (the gossip window or the quest greeting, nothing hidden) is all the giver had
	-- for this character then: an offer to them it lacks has lapsed (taken, done, or withdrawn; the
	-- critique's sixth round: 13 of 64 offers outlived a later whole list). A detail, progress or
	-- reward window shows one quest and proves nothing of the others
	if WHOLE[rec.window] and rec.rows ~= nil and not rec.hid then
		e.whole = e.whole or {}
		local w = e.whole[character]
		if not w or not w.t or not time or time >= w.t then
			e.whole[character] = { t = time or (w and w.t) or 0, shows = shows }
			for q, by in pairs(e.offers) do
				if by[character] == "offer" and not shows[q] then offerState(e, q, character, nil, time) end
			end
		end
	end
	for _, row in ipairs(rec.rows or {}) do
		if row.quest then offerState(e, row.quest, character, row.state or "offer", time) end
	end
	return side, rec.id
end
byKind.handin = function(b, rec, time, character, kind, changed)
	if not rec.quest then return end
	local rewards, choices = counts(rec.rewards), counts(rec.choices)
	local function offers(items, choice)
		for item, n in pairs(items or {}) do
			local quests = observed(b, item, "rewards", changed)
			local by = quests[rec.quest] or {}
			quests[rec.quest] = by
			if newer(by[character], time) then by[character] = { t = time, choice = choice, quantity = n } end
		end
	end
	offers(rewards, false)
	offers(choices, true)
	local qf = questOf(b, rec.quest)
	if newer(qf.handin[character], time) then
		qf.handin[character] = { took = counts(rec.items), currencies = counts(rec.currencies), rewards = rewards,
			choices = choices, coin = rec.coin, xp = rec.xp, spells = rec.spells, skill = rec.skill, t = time }
	end
	local e, side = giverOf(b, rec, time)
	if not e then return "quest", rec.quest end
	seen(e, rec, time)
	read(e, time, character)
	local by = e.handins[rec.quest] or {}
	e.handins[rec.quest] = by
	local was = by[character]
	if not was or (time and time < was) then by[character] = time or was or 0 end
	return side, rec.id
end
byKind.turnin = function(b, rec, time, character, kind)
	if not rec.quest then return nil end
	local qf = questOf(b, rec.quest)
	if newer(qf.turnin[character], time) then qf.turnin[character] = { coin = rec.coin, xp = rec.xp, t = time } end
	return "quest", rec.quest
end
-- Character reputation standings (Harvest/Character.lua's rep lines): b.reps[character][faction] =
-- { reaction, standing, t, base } (newest timestamp wins per character and faction).
byKind.rep = function(b, rec, time, character)
	if type(rec.rows) ~= "table" then return nil end
	b.reps = b.reps or {}
	local per = b.reps[character] or {}
	b.reps[character] = per
	local base = rec.base == true
	for _, row in ipairs(rec.rows) do
		if row.faction and newer(per[row.faction], time) then
			per[row.faction] = { reaction = row.reaction, standing = row.standing, t = time, base = base }
		end
	end
	return nil
end
byKind.progress = function(b, rec, time, character, kind)
	if not (rec.quest and rec.objective) then return nil end
	local qf = questOf(b, rec.quest)
	local mine = qf.ticks[character] or {}
	qf.ticks[character] = mine
	local tick = mine[rec.objective] or {}
	mine[rec.objective] = tick
	if newer(tick, time) then tick.have, tick.need, tick.t = rec.have, rec.need, time end
	qf.done[rec.objective] = qf.done[rec.objective] or {}
	pointInto(qf.done[rec.objective], rec.map, rec.x, rec.y, time)
	return "quest", rec.quest
end
byKind.questmap = function(b, rec, time, character, kind)
	-- Map markers describe search areas. Only interactions establish a spot.
	if not (rec.map and type(rec.rows) == "table") then return nil end
	for _, row in ipairs(rec.rows) do
		if row.quest then
			local qf = questOf(b, row.quest)
			pointInto(kind == "questmap" and qf.areas or qf.lines, rec.map, row.x, row.y, time, kind)
			if kind == "questline" and row.line then
				local at = timesOf(qf)
				latest(qf, at, "line", row.line, time)
				latest(qf, at, "lineMap", rec.map, time)
			end
		end
	end
	return nil
end
byKind.questline = byKind.questmap
-- The soft target was seen, not necessarily used. Count distinct messages
-- separately even when WoW reports them all as ERR_SPELL_FAILED_S.
byKind.balk = function(b, rec, time)
	if rec.src ~= "object" or not rec.id then return nil end
	local e = entry(b, nil, rec.id)
	seen(e, rec, time)
	point(e, rec, time, "failed")
	e.balks = e.balks or {}
	local k = rec.messageID or ((rec.error or "?") .. ":" .. (rec.need or ""))
	local was = e.balks[k] or { n = 0, error = rec.error, number = rec.need }
	e.balks[k] = was
	was.n = was.n + 1
	return "object", rec.id
end
-- What each character crafted (Harvest's craft line: the recipe's spell, its colour then, the
-- profession and its rank, where): b.crafts[spell][character] = { n, colors = { [colour] = n }, color
-- (the newest), lo, hi (the ranks crafted at), line, places = { [map] = points }, t }; and what
-- crafting made (the made line: an item and how many): b.items[item].made[character] = { n, units, t }
byKind.craft = function(b, rec, time, character)
	if not rec.spell then return nil end
	b.crafts = b.crafts or {}
	local per = b.crafts[rec.spell] or {}
	b.crafts[rec.spell] = per
	local c = per[character] or { n = 0, colors = {}, places = {} }
	per[character] = c
	c.n = c.n + 1
	if rec.color then
		c.colors[rec.color] = (c.colors[rec.color] or 0) + 1
		if newer(c, time) then c.color, c.t = rec.color, time end
	end
	if rec.line then c.line = rec.line end
	if rec.rank then c.lo, c.hi = math.min(c.lo or rec.rank, rec.rank), math.max(c.hi or rec.rank, rec.rank) end
	pointInto(c.places, rec.map, rec.x, rec.y)
	revRecipe = revRecipe + 1
	rev.recipe = revRecipe
	return nil
end
byKind.made = function(b, rec, time, character, kind, changed)
	if not rec.item then return end
	local per = observed(b, rec.item, "made", changed)
	local m = per[character] or { n = 0, units = 0 }
	per[character] = m
	if newer(m, time) then m.t = time end
	m.n, m.units = m.n + 1, m.units + (rec.quantity or 0)
	return "item", rec.item
end
-- Older links still witness a variant, but their shifted fields cannot identify it.
byKind.variant = function(b, rec, time, character, kind, changed)
	if not rec.item then return end
	local per = observed(b, rec.item, "variants", changed)
	local k = tostring(rec.suffix or "-") .. ":" .. tostring(rec.bonus or "-")
	local v = per[k] or { suffix = rec.suffix, bonus = rec.bonus, n = 0 }
	per[k] = v
	v.n = v.n + 1
	if newer(v, time) then v.t, v.src, v.id = time, rec.src, rec.id end
	return "item", rec.item
end
-- A boss encounter's end (Harvest's encounter line: its ID, difficulty, group size, won, its bosses'
-- creature IDs): on each boss the book holds, e.encounters[id] = { n, won, difficulty = { [d] = n },
-- size (the newest) }
byKind.encounter = function(b, rec, time)
	if not rec.id then return nil end
	local bosses = type(rec.creatures) == "table" and rec.creatures or {}
	if type(rec.creatures) == "string" then for n in rec.creatures:gmatch("%d+") do bosses[#bosses + 1] = tonumber(n) end end
	local side, id
	for _, npc in ipairs(bosses) do
		local e = entry(b, npc)
		e.encounters = e.encounters or {}
		local f = e.encounters[rec.id] or { n = 0, won = 0, difficulty = {} }
		e.encounters[rec.id] = f
		f.n = f.n + 1
		if rec.won then f.won = f.won + 1 end
		if rec.difficulty then f.difficulty[rec.difficulty] = (f.difficulty[rec.difficulty] or 0) + 1 end
		if rec.size and newer(f, time) then f.size, f.t = rec.size, time end
		side, id = "npc", npc
	end
	return side, id, bosses
end
-- What a map showed of itself, as Blizzard's world map reads it (Harvest's Taxis.lua and Pois.lua):
-- b.taxis[map][character] = that character's newest list of the map's flight points { rows = { { node,
-- x, y, faction, known } }, t } (whether a point is known is the character's); b.pois[map],
-- b.graveyards[map] = the newest list of its points of interest ({ poi, x, y, texture, faction, link })
-- and graveyards ({ graveyard, poi, x, y, selectable }) { rows, t }. An empty graveyard list is none:
-- before schema 25 one was read before the server answered, and an answered empty one shows nothing
-- either. Each says the map it changed. (The old entrance lines, a reader that never answered, are read
-- by nothing: WowCompanion_Travel's client table holds the entrances.)
byKind.taxi = function(b, rec, time, character)
	if not (rec.map and type(rec.rows) == "table") then return nil end
	b.taxis = b.taxis or {}
	local per = b.taxis[rec.map] or {}
	b.taxis[rec.map] = per
	if newer(per[character], time) then per[character] = { rows = rec.rows, t = time } end
	return "map", rec.map
end
-- Travel measurements retain their own endpoints. A flight landing has a place but no destination node.
B.TRAVEL_PAGE = 16
local function travel(b, rec, time, character, kind)
	b.travel = b.travel or {}
	local mine = b.travel[character] or {count=0}
	b.travel[character] = mine
	if kind == "bound" then
		if newer(mine.bound, time) then mine.bound = { t = time, src = rec.src, id = rec.id, map = rec.map, x = rec.x, y = rec.y, area = rec.area } end
	else
		local row = { kind = kind, at = time }
		if kind == "ride" then
			local points = type(rec.rows) == "table" and rec.rows
			if not (points and points[1]) then return end
			local first, last = points[1], points[#points]
			row.from = { inst = rec.inst, wx = first.x, wy = first.y }
			row.to = { inst = rec.inst, wx = last.x, wy = last.y }
			row.seconds = first.t and last.t and first.t - last.t
		else
			row.to = { map = rec.map, x = rec.x, y = rec.y }
			if kind == "flew" then
				row.from, row.seconds = { node = rec.node }, rec.seconds
			else
				row.from = { map = rec.from, x = rec.fx, y = rec.fy }
				row.spell, row.ago, row.load = rec.spell, rec.ago, rec.load
			end
		end
		local key = character..":"..math.floor(mine.count/B.TRAVEL_PAGE)
		local page = b.travel[key] or {}
		page[#page+1] = row
		b.travel[key],mine.count = page,mine.count+1
	end
	return "map", rec.map
end
byKind.ride, byKind.jump, byKind.flew, byKind.bound = travel, travel, travel, travel
local MAP_LISTS = { poi = "pois", graveyard = "graveyards" }
byKind.poi = function(b, rec, time, character, kind)
	if not (rec.map and type(rec.rows) == "table") then return nil end
	if kind == "graveyard" and #rec.rows == 0 then return nil end
	local field = MAP_LISTS[kind]
	b[field] = b[field] or {}
	if newer(b[field][rec.map], time) then b[field][rec.map] = { rows = rec.rows, t = time } end
	return "map", rec.map
end
byKind.graveyard = byKind.poi
-- Store each chart once, under its character and master. The node index
-- names the last master read there, independent of the character.
byKind.flight = function(b, rec, time, character)
	local e, side = giverOf(b, rec, time)
	if not e then return nil end
	seen(e, rec, time)
	local charts = b.flights[character] or {}
	local key = side=="npc" and rec.id or -rec.id
	if newer(charts[key], time) then
		charts[key] = {node=rec.node, rows=type(rec.rows)=="table" and rec.rows or {}, t=time}
		b.flights[character] = charts
		if newer(e.chart,time) then e.chart = {who=character,t=time} end
	end
	if rec.node and side == "npc" then
		b.nodes = b.nodes or {}
		if newer(b.nodes[rec.node], time) then b.nodes[rec.node] = { npc = rec.id, t = time } end
	end
	return side, rec.id
end
byKind.gossip = function(b, rec, time, character, kind)
	-- the services its options offer, as its last list showed them (a list of unknown rows: none)
	if rec.rows == nil then return nil end
	local e, side = giverOf(b, rec, time)
	if not e then return nil end
	seen(e, rec, time)
	local now = {}
	for _, row in ipairs(rec.rows) do
		local what = B.GOSSIP[row.override or row.icon or 0]
		if what then now[what] = true end
	end
	latest(e, timesOf(e), "gossip", now, time)
	return side, rec.id
end
byKind.kill = function(b, rec, time, character, kind)
	if not rec.npc then return nil end
	local e = entry(b, rec.npc)
	seen(e, rec, time)
	e.kills = e.kills + 1
	return "npc", rec.npc
end
function B.LootKey(r)
	return table.concat({r.type, r.npc and "npc" or r.container and "container" or r.object and "object" or "-",
		r.npc or r.container or r.object or 0, r.map or 0, r.group and 1 or 0}, ":")
end
local lootWays = { kill = "drop", item = "inside", object = "open" }
byKind.loot = function(b, rec, time, character, kind, changed)
	if rec.busy then return end
	local items = counts(rec.items)
	local way = kind == "container" and "inside" or lootWays[rec.window] or rec.window or "loot"
	local side = way == "inside" and "container" or rec.src
	local row = { type = way, t = time, map = way == "fish" and (rec.map or 0) or nil }
	if way == "fish" then
		row.object = side == "object" and rec.id or 0
	elseif side then
		row[side] = rec.id
		if side == "npc" then row.group = (rec.group or 0) > 0 end
	end
	local key = B.LootKey(row)
	for item in pairs(items or {}) do
		local loot = observed(b, item, "loot", changed)
		if newer(loot[key], time) then loot[key] = row end
	end
	if kind == "container" then
		if rec.id then
			local opened = observed(b, rec.id, "opened", changed)
			if newer(opened, time) then opened.t = time end
		end
		return
	end
	if rec.src == "npc" and rec.window == "kill" then
		-- a corpse's loot window: opened, and whether it held nothing (no coin, no item, no currency)
		if not rec.id then return nil end
		local e = entry(b, rec.id)
		seen(e, rec, time)
		e.corpses = e.corpses + 1
		-- empty: its items known to be none (an unknown list, "-", says nothing), and no coin or currency
		if rec.items ~= nil and not held(rec.items) and not held(rec.currencies) and not ((rec.copper or 0) > 0) then e.empty = e.empty + 1 end
		return "npc", rec.id
	end
	if rec.src ~= "object" or not rec.id then return nil end
	local e = entry(b, nil, rec.id)
	seen(e, rec, time)
	point(e, rec, time)
	if rec.window == "fish" then
		e.fish = true
	else
		e.opened = e.opened + 1
		if GATHER[rec.window] then latest(e, timesOf(e), "gather", GATHER[rec.window], time) end
		for item, n in pairs(items or {}) do e.gave[item] = (e.gave[item] or 0) + n end
	end
	return "object", rec.id
end
byKind.container = byKind.loot
byKind.object = function(b, rec, time)
	if rec.src ~= "object" or not rec.id then return nil end
	local e = entry(b, nil, rec.id)
	seen(e, rec, time)
	point(e, rec, time, "approached")
	return "object", rec.id
end
-- the record kinds B.Add reads: its handlers' (and its facts', B.FACTS, which are its vendor's and
-- trainer's)
local recordKinds = {}
for kind in pairs(byKind) do recordKinds[#recordKinds + 1] = kind end
table.sort(recordKinds)
B.RECORD_KINDS = recordKinds
function B.RecordKinds() return recordKinds end
-- Return the primary address and any encounter bosses. Live callers collect affected item IDs in changed.
function B.Add(b, rec, time, character, changed)
	character = character or "?"
	local add = byKind[rec.kind]
	if not add then return nil end
	local side, id, bosses = add(b, rec, time, character, rec.kind, changed)
	if side == "npc" and id then
		if not npcRev then npcRev = {}; rev.npc = npcRev end
		npcRev[id] = (npcRev[id] or 0) + 1
	elseif side == "object" and id then
		if not objRev then objRev = {}; rev.obj = objRev end
		objRev[id] = (objRev[id] or 0) + 1
	end
	if bosses then
		if not npcRev then npcRev = {}; rev.npc = npcRev end
		for _, npc in ipairs(bosses) do
			if npc ~= id then npcRev[npc] = (npcRev[npc] or 0) + 1 end
		end
		return side, id, bosses
	end
	if side == nil then return nil end
	return side, id
end

-- A creature's standing by the reaction last read, the game's own three (UnitReaction: 1 hated,
-- 2 hostile and 3 unfriendly are red and orange, 4 neutral yellow, 5 friendly and above green);
-- nil while none was read
function B.Standing(e)
	local r = e.reaction
	if not r then return nil end
	if r <= 3 then return "hostile" end
	if r == 4 then return "neutral" end
	return "friendly"
end

-- A place's areas that say something of their own: an area whose shape reaches one of its spots
-- adds nothing to where the thing stands (it may be the one at that spot, bounded more loosely);
-- one clear of every spot says where else it may stand (a vendor's crescent beside its window's
-- spot, which the circle round it hid: its pin and that ground both, the player, 2026-12-04; a mob's
-- area 240 yd off while its nearest pin was 1,328, the critique's sixth round). The areas of a
-- place with no spot are all its own. An area's shape is T.Shape's (Places.lua): every point its
-- bounds allow.
function B.Apart(placed, pace)
	local spots, areas = placed and placed.spots or {}, placed and placed.areas or {}
	if #spots == 0 then return areas end
	-- a place is never changed once made (solved again, it is a new one): its answer kept with it
	if placed.areasApart then return placed.areasApart end
	local G = HarvestChecklist.Grid
	local out = {}
	for _, a in ipairs(areas) do
		local reaches = false
		for _, s in ipairs(spots) do
			if G.ShapeNear(a.shape, s.x, s.y) <= (s.r or 0) then reaches = true break end
		end
		if not reaches then out[#out + 1] = a end
		if pace then pace() end
	end
	placed.areasApart = out
	return out
end

-- The ground a place is drawn as: its areas apart from its spots as the one shape they make
-- (placed.apart: a creature of a hundred lives is one edge, not a hundred) and where it may be
-- while it moves (placed.weak, which holds placed.sure: Places' T.Tiers); B.Drawn their union, the one ground the shapes are drawn as and the heat map's
-- "it was there" is held to (BookTab's UI.occView), nil with none. Kept with the place, which is
-- never changed once made. pace as Grid.lua's G.Union's (the solver's slice).
function B.Drawn(placed, pace)
	if not placed then return nil end
	local G = HarvestChecklist.Grid
	if placed.apart == nil then
		local shapes = {}
		for _, a in ipairs(B.Apart(placed, pace)) do shapes[#shapes + 1] = a.shape end
		placed.apart = G.Union(shapes, pace) or false
	end
	if placed.drawn == nil then
		local shapes = {}
		if placed.apart then shapes[#shapes + 1] = placed.apart end
		if placed.weak then shapes[#shapes + 1] = placed.weak end
		placed.drawn = G.Union(shapes, pace) or false
	end
	return placed.drawn or nil
end

-- Match the guide. A standing spot wins, then the nearest supported ground.
local RANK = { spot = 1, roams = 2, area = 3 }
function B.Place(placed, x, y)
	if not placed then return nil end
	-- asked of every row as a list is drawn and sorted: the last answer kept with the place, for the
	-- one point it was asked from
	local last = placed.placeAt
	if last and last.x == x and last.y == y then
		if last.kind == "area" then return last.kind, last.near, last.far end
		return last.kind, last.near
	end
	local kind, near, far, best
	local G = HarvestChecklist.Grid
	local function take(list, k)
		for _, p in ipairs(list or {}) do
			if x then
				-- a spot by its circle (a pin's place and how exactly it is known); an area or a
				-- patch by its true shape (its farthest point asked only of the one that speaks)
				local a
				if k == "spot" then
					a = math.max(0, math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2) - (p.r or 0))
				else
					a = G.ShapeNear(p.shape, x, y)
				end
				if not near or a < near or (a == near and RANK[k] < RANK[kind]) then kind, near, best = k, a, p end
			elseif not kind or RANK[k] < RANK[kind] then
				kind = k
			end
		end
	end
	take(placed.spots, "spot")
	if kind then
		placed.placeAt = { x=x, y=y, kind=kind, near=near }
		return kind, near
	end
	local moves = placed.sure or placed.weak
	take(moves and { { shape = moves } }, "roams") -- where it moves: Sure, else Weakly, once made
	if not kind and placed.moved then kind = "roams" end -- it moves, its tiers not made: no distance
	take(B.Apart(placed), "area")
	if kind == "area" and x then far = G.ShapeFar(best.shape, x, y) end
	placed.placeAt = { x = x, y = y, kind = kind, near = near, far = far }
	if kind == "area" then return kind, near, far end
	return kind, near
end
-- How far the player at x, y is from where a thing stands, as its words say it (B.Place's near);
-- nil with no place there or without the player's place
function B.Distance(placed, x, y)
	if not (placed and x) then return nil end
	local _, near = B.Place(placed, x, y)
	return near
end

-- Where an object stands on a map, from the points it was opened from (yards; each within reach
-- yards of it). Points can be one object when one spot is within reach of every one: exactly when the
-- smallest circle round them (G.Enclose) is at most reach across its radius, the object then at its
-- centre. Points joined by chains of overlapping reaches are told apart from those far off first; a
-- chain no one spot holds is several objects, each spot taken in turn: from the point with the most
-- others still unplaced within two reaches (ties to the west, then the north: never the points' order),
-- joined by its unplaced neighbours nearest first while their circle stays within reach. Every point is
-- within reach of its spot. Keep the window radius and contributing points for contact ownership. pace, when given, called after each
-- group and each circle asked.
function B.ObjectSpots(points, reach, pace)
	local G = HarvestChecklist.Grid
	local far = (2 * reach) ^ 2
	local function d2(a, b) return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 end
	local function circle(group)
		local flat = {}
		for k, g in ipairs(group) do flat[2 * k - 1], flat[2 * k] = g.x, g.y end
		return G.Enclose(flat)
	end
	local function before(a, b)
		if a.x ~= b.x then return a.x < b.x end
		return a.y < b.y
	end
	local spots, joined = {}, {}
	for i, a in ipairs(points) do
		if pace then pace() end
		if not joined[i] then
			joined[i] = true
			local group, n = { a }, 1
			while n <= #group do
				local g = group[n]
				for j, b in ipairs(points) do
					if not joined[j] and d2(g, b) <= far then
						joined[j] = true
						group[#group + 1] = b
					end
				end
				n = n + 1
			end
			local x, y, r = circle(group)
			if r <= reach then
				spots[#spots + 1] = { x=x, y=y, r=reach, windows=group }
			else
				local near = {}
				for _, g in ipairs(group) do
					near[g] = {}
					for _, h in ipairs(group) do
						if h ~= g and d2(g, h) <= far then near[g][#near[g] + 1] = h end
					end
				end
				local left, count = {}, #group
				for _, g in ipairs(group) do left[g] = true end
				while count > 0 do
					local seed, most
					for _, g in ipairs(group) do
						if left[g] then
							local k = 0
							for _, h in ipairs(near[g]) do if left[h] then k = k + 1 end end
							if not seed or k > most or (k == most and before(g, seed)) then seed, most = g, k end
						end
					end
					local cands = {}
					for _, h in ipairs(near[seed]) do if left[h] then cands[#cands + 1] = h end end
					table.sort(cands, function(p, q)
						local dp, dq = d2(seed, p), d2(seed, q)
						if dp ~= dq then return dp < dq end
						return before(p, q)
					end)
					-- a point within the cluster's circle leaves it as it is (the smallest circle round
					-- points and one inside it is theirs): only one outside asks it anew (each asked anew
					-- made a mailbox's hundreds of points one call of 39 ms, tools/load_all.py, 2026-12-09)
					local cluster = { seed }
					local cx, cy, cr = seed.x, seed.y, 0
					for _, h in ipairs(cands) do
						if (h.x - cx) ^ 2 + (h.y - cy) ^ 2 <= (cr + 1e-9) ^ 2 then
							cluster[#cluster + 1] = h
						else
							if pace then pace() end
							cluster[#cluster + 1] = h
							local nx, ny, nr = circle(cluster)
							if nr > reach then cluster[#cluster] = nil else cx, cy, cr = nx, ny, nr end
						end
					end
					for _, g in ipairs(cluster) do left[g] = nil end
					count = count - #cluster
					x, y = circle(cluster)
					spots[#spots + 1] = { x=x, y=y, r=reach, windows=cluster }
				end
			end
		end
	end
	return spots
end

-- What an entry's records leave open that a visit would answer with content, each { key, words },
-- in the words of what to do: its wares unread or read in part, its lessons read with a filter on
-- or a lesson hidden, its quests never read, its place never recorded (an older recorder's list
-- with no map: seeing it once records it). Nothing else is a gap (the critique's second round,
-- 2026-12-04: a mark on every row marks nothing): how well a place is known its row says itself
-- ("38-62 yd"), and drops are a count of kills, a fact of its page. Each is asked of the list the
-- records hold, never of which dialog lines exist (Harvest writes none for a trainer window).
-- title: the creature's title as the game gives it (its tooltip's second line, BookTab's: "Stable
-- Master", "Leatherworking Supplies"): a friendly creature with a title no window of which was ever
-- recorded is one never spoken to, which a visit answers (the critique's sixth round: 216 such
-- rows among the friendly, unmarked). Its words are never read for a kind (a heuristic, and
-- titles are guilds' names too): the title alone, a plain fact of the game's, makes the gap.
function B.Gaps(e, title)
	local out = {}
	if e.unseen then
		if B.NeedsVisit(B.KindOf(e)) then
			out[1] = { key = "unseen", words = "Not visited yet" }
		end
		return out
	end
	if e.npc and title and B.Standing(e) == "friendly" and not next(e.windows) and not e.vendor and not e.trainer
		and not next(e.offers) and not next(e.handins) then
		out[#out + 1] = { key = "talk", words = "Never spoken to" }
	end
	if e.npc then
		if offers(e, "merchant") and not (e.vendor and e.vendor.whole) then
			out[#out + 1] = { key = "sells", words = e.vendor and "Shop: partly read" or "Shop: not read" }
		end
		if e.trainer and not e.trainer.whole then
			-- a filter seen off: the two a whole list needs on; not known (an old read): again
			out[#out + 1] = { key = "teaches", words = e.trainer.filtered
				and "Lessons: read filtered" or "Lessons: partly read" }
		elseif not e.trainer and offers(e, "trainer") then
			out[#out + 1] = { key = "teaches", words = "Lessons: not read" }
		end
	end
	if not e.fish and giver(e) and not e.read then
		out[#out + 1] = { key = "quests", words = "Quests: not read" }
	end
	if not next(e.maps) then
		out[#out + 1] = { key = "place", words = "Place: not recorded" }
	end
	return out
end

-- a gap in a row's few words (B.Gaps' keys)
local GAP_SHORT = { unseen = "not visited yet", talk = "never spoken to", sells = "shop not read", teaches = "lessons not read", quests = "quests not read",
	place = "place not recorded" }
-- To do's sections, in the order it shows them: what a visit, a kill or a walk would answer
B.TASKS = { todo = {
	{ key = "handin", name = "To hand in" },
	{ key = "take", name = "To take" },
}, recording = {
	{ key = "visit", name = "To visit" },
	{ key = "kill", name = "Never killed" },
	{ key = "pin", name = "Spot not known" },
} }
function B.Todo(q)
	local out = {}
	if q and q.ready > 0 then
		out[#out + 1] = { key = "handin", words = q.ready == 1 and "1 quest to hand in" or ("%d quests to hand in"):format(q.ready),
			short = q.ready == 1 and "1 quest" or ("%d quests"):format(q.ready) }
	end
	if q and q.offered > 0 then
		out[#out + 1] = { key = "take", words = q.offered == 1 and "1 quest to take" or ("%d quests to take"):format(q.offered),
			short = q.offered == 1 and "1 quest" or ("%d quests"):format(q.offered) }
	end
	return out
end
function B.Recording(e, title, placed)
	local out = {}
	for _, g in ipairs(B.Gaps(e, title)) do out[#out + 1] = { key = "visit", words = g.words, short = GAP_SHORT[g.key], gap = g.key } end
	if e.unseen then return out end -- its place and kills are other players' claims: no walk or kill to-do
	if e.npc and e.attack and e.kills == 0 then
		out[#out + 1] = { key = "kill", words = "Never killed: one kill shows its drops", short = "drops not known" }
	end
	if e.npc and placed and #placed.spots == 0 and not placed.moved and #placed.areas > 0 then
		out[#out + 1] = { key = "pin", words = "Walk near it to pin its spot", short = "walk near it" }
	end
	return out
end

-- A search starts on supported ground, including for disjoint shapes.
function B.Ground(shape, x, y)
	if x then
		local distance, a, b = HarvestChecklist.Grid.ShapeNear(shape, x, y)
		return a, b, distance
	end
	local j = shape.j0
	return (shape.rows[j][1]+0.5)*shape.step, (j+0.5)*shape.step
end

return B
