local C = HarvestChecklist
local UI, B = WowCompanionCompendium.BookUI, C.Book
local problems = {}
local function problem(...) problems[#problems + 1] = string.format(...) end
local function frames(n)
	for _ = 1, n do TICK(0.6) end
end
-- a page's sections once what they are made of is made: an item's ways (its page's Get it, a way's
-- level, How we know) are made a slice at a time in the background (C.BookItemModel.itemWays)
function SECTIONS_MADE(key) -- (a global: the chunk is at its 200 locals)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if id and (side == "item" or side == "known" or C.BookPlaces.GET_SIDE[side]) then
		for _ = 1, 2000 do
			if C.BookItemModel.itemWays(id) then break end
			frames(1)
		end
	end
	return C.BookListModel.sectionsOf(key)
end
BOOKPAGE:Show()
for _ = 1, 600 do
	frames(1)
	if C.BookStore.claimsReady() and not C.BookStore.finding() then break end
end
if not C.BookStore.claimsReady() then problem("claims never folded") end
local book = C.BookStore.book
local v, w, s8 = C.BookStore.catalogue.npcs[900], C.BookStore.catalogue.npcs[901], C.BookStore.catalogue.npcs[8]
if not (v and v.unseen and B.KindOf(v) == "vendor") then problem("claimed vendor 900: unseen %s kind %s", tostring(v and v.unseen), tostring(v and B.KindOf(v))) end
if not (w and w.unseen and B.KindOf(w) == "creature") then problem("claimed wolf 901: unseen %s kind %s", tostring(w and w.unseen), tostring(w and B.KindOf(w))) end
if not (s8 and not s8.unseen and s8.claims) then problem("seen vendor 8: unseen %s, claims %s", tostring(s8 and s8.unseen), tostring(s8 and s8.claims)) end
if not (v and w) then return problems end
-- its row subtly apart: Nearby holds it, its icon fainter, its name its claims'
WowCompanionCompendium.BookMode(1)
frames(2)
local row
for i, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.entry and b.entry.key == "npc:900" then row = b end end
if not row then
	local keys = {}
	for i = 1, #WowCompanionCompendium.BookList.stops() do keys[#keys + 1] = tostring(WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]].key) end
	problem("Nearby holds no row of the claimed vendor: %s", table.concat(keys, ","))
else
	if math.abs((row.icon.alpha or 1) - 0.6) > 0.01 then problem("the claimed vendor's icon at alpha %s, not fainter", tostring(row.icon.alpha)) end
	-- Flight node 5 belongs to the Horde. The faction follows the resolved creature name.
	local want = (C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor") .. " · Horde"
	if row.entry.name ~= want then problem("the claimed vendor's row named %s, want %s", tostring(row.entry.name), want) end
end
for i, b in pairs(WowCompanionCompendium.BookList.painted()) do
	if b.entry and b.entry.key == "npc:8" and math.abs((b.icon.alpha or 1) - 1) > 0.01 then problem("a seen vendor's icon at alpha %s", tostring(b.icon.alpha)) end
end
-- pages (the design of 2026-12-08): one list a section, ours and other players' never told apart by
-- a label ("(others)" nowhere); where each came from How we know's, the page's last row
local function section(key, label)
	for _, sec in ipairs(SECTIONS_MADE(key)) do if sec.label == label then return sec end end
end
for _, key in ipairs({ "npc:900", "npc:901", "npc:8", "object:903", "quest:777", "quest:778", "getsell:159", "getdrop:159", "getopen:159", "item:2589" }) do
	for _, sec in ipairs(SECTIONS_MADE(key)) do
		if sec.label:find("(others)", 1, true) or sec.label == "Source" then problem("%s: a section %q", key, sec.label) end
	end
end
local sells = section("npc:900", "Sells")
if not sells then problem("the claimed vendor's page has no Sells") end
-- How we know last, a door to its level: plain sentences of whose records and how
-- many players' files, the Credits last (where the source's link is): never a URL as a row
local page900 = SECTIONS_MADE("npc:900")
local how = page900[#page900]
if not (how and how.label == "How we know" and how.rows[1].dest and how.rows[1].dest.place.key == "npcknown:900") then
	problem("the claimed vendor's page ends in %s", how and how.label or "nothing")
end
local known900 = SECTIONS_MADE("npcknown:900")
local said900 = {}
for _, r in ipairs(known900[1] and known900[1].rows or {}) do said900[#said900 + 1] = r.note or "" end
said900 = table.concat(said900, " / ")
-- a source named plainly and short (the player, 2026-12-11): no build or file talk on a page
for _, want in ipairs({ "You have not visited it.", "Other players read its shop (EG Link, 3+ players).",
	"Other players flew its routes (EG Link, 2+ players)." }) do
	if not said900:find(want, 1, true) then problem("the claimed vendor's How we know lacks %q: %s", want, said900) end
end
if not (known900[#known900] and known900[#known900].label == "Credits" and known900[#known900].rows[1].dest) then problem("the claimed vendor's How we know has no Credits last") end
if C.BookPlaces.thingName("npcknown:900") ~= C.BookPlaces.thingName("npc:900") .. ": how we know" then problem("the claimed vendor's How we know is called %s", C.BookPlaces.thingName("npcknown:900")) end
local gapped = false
for _, sec in ipairs(page900) do
	for _, r in ipairs(sec.rows) do if r.name == "Not visited yet" then gapped = true end end
end
if not gapped then problem("the claimed vendor's page has no visit to do") end
-- the seen vendor (a whole read of ours; other players saw one ware more): ours first, theirs our read
-- lacks last in the unseen slate, "Not on sale when you looked"; the count ours; no "in your read"
local theirs = section("npc:8", "Sells")
local last = theirs and theirs.rows[#theirs.rows]
local gone = 0
for _, r in ipairs(theirs and theirs.rows or {}) do
	if r.right == "Not on sale when you looked" then gone = gone + 1 end
	if (r.right or ""):find("in your read", 1, true) or (r.right or ""):find("confirmed", 1, true) then problem("the seen vendor's ware says %q", r.right) end
end
if not (theirs and gone == 1 and last and last.unseen and last.right == "Not on sale when you looked" and theirs.right == tostring(#theirs.rows - 1)) then
	problem("the seen vendor's Sells: %s rows, count %s, %d not on sale, last %s", theirs and #theirs.rows or 0, theirs and theirs.right or "none", gone,
		last and tostring(last.right) or "none")
end
local said8 = {}
for _, r in ipairs(SECTIONS_MADE("npcknown:8")[1].rows) do said8[#said8 + 1] = r.note or "" end
said8 = table.concat(said8, " / ")
if not said8:find("1 ware other players saw on sale here was not on sale when you looked; why is not known.", 1, true) then
	problem("the seen vendor's How we know: %s", said8)
end
local credits = SECTIONS_MADE("credits:1")
if not (credits[1] and credits[1].label:find("Efficient Games", 1, true) and credits[1].rows[1].name:find("CC BY 4.0", 1, true)) then
	problem("the Credits page: %s", credits[1] and credits[1].label or "none")
end
-- Recording: the unseen vendor a visit, the unseen wolf nothing
local function todoKeys(e)
	local out = {}
	for _, t in ipairs(B.Recording(e, nil, nil)) do out[#out + 1] = t.key end
	return table.concat(out, ",")
end
if todoKeys(v) ~= "visit" then problem("the claimed vendor's to-dos: %s", todoKeys(v)) end
if todoKeys(w) ~= "" then problem("the claimed wolf's to-dos: %s", todoKeys(w)) end
-- the wolf's place: their ground, an area, claimed (drawn at half strength)
local it = C.BookPlaces.thingRow(w, MAP, true, 500, 500)
if not (it.placed and it.placed.claimed and #it.placed.areas == 1 and #it.placed.spots == 0) then problem("the claimed wolf's place: %s", tostring(it.placed)) end
local vit = C.BookPlaces.thingRow(v, MAP, true, 500, 500)
if not (vit.placed and vit.placed.claimed and #vit.placed.spots == 1) then problem("the claimed vendor's place: %s", tostring(vit.placed)) end
-- a quest of theirs: its own page, what it asks, gives, who gives and takes it, the quest after it
local function rowsOf(key, label)
	local sec = section(key, label)
	local out = {}
	for _, r in ipairs(sec and sec.rows or {}) do out[#out + 1] = (r.key or "?") .. "=" .. (r.cols and table.concat(r.cols, "|") or r.right or "") end
	return sec, table.concat(out, ",")
end
local asks, asked = rowsOf("quest:777", "Asks")
if not (asks and #asks.rows == 2 and asked:find("Kill x3", 1, true) and asked:find("Bring x2", 1, true)) then problem("quest 777's Asks: %s", asked) end
local gives, given = rowsOf("quest:777", "Rewards")
if not (gives and given:find("item:2589", 1, true) and given:find("reward:coin", 1, true) and given:find("reward:xp=1450 XP", 1, true)) then problem("quest 777's Gives: %s", given) end
local by, byWords = rowsOf("quest:777", "Given by")
if not (by and byWords:find("npc:900", 1, true)) then problem("quest 777's Given by: %s", byWords) end
local at, atWords = rowsOf("quest:777", "Turn in to")
if not (at and atWords:find("npc:8", 1, true)) then problem("quest 777's Turn in to: %s", atWords) end
local chain, chained = rowsOf("quest:777", "Quest")
if not (chain and chained:find("cq:next=after it", 1, true)) then problem("quest 777's Quest: %s", chained) end
local _, before = rowsOf("quest:778", "Quest")
if not before:find("cq:prev:777=before it", 1, true) then problem("quest 778's Quest: %s", before) end
local q777 = SECTIONS_MADE("quest:777")
if not (q777[#q777].label == "How we know" and q777[#q777].rows[1].dest.place.key == "questknown:777") then problem("quest 777's page ends in %s", q777[#q777].label) end
local qsaid = SECTIONS_MADE("questknown:777")[1].rows
if not (qsaid[#qsaid] and qsaid[#qsaid].name == "Other players' records" and (qsaid[#qsaid].right or ""):find("^EG Link")) then problem("quest 777's How we know names no source") end
-- a quest is one row on a giver's page whatever its roles there (R16 brd: Theodora's page listed The
-- Rise of the Machines as offered to the player and again as handed in there, by other players'
-- records); its chain's next part, another quest of the same title, a row of its own
do
	local giver = { offers = { [4061] = { [C.Sources.CharacterID()] = "offer" } }, handins = {},
		claims = { offers = { [4061] = true, [4062] = true }, takes = { [4061] = true } } }
	local seen, words = {}, {}
	for _, r in ipairs(C.BookEntityModel.questRowsOf(giver)) do
		local q = r.link and r.link.quest
		if seen[q] then problem("quest %s is two rows on its giver's page", tostring(q)) end
		seen[q], words[q] = true, r.right
	end
	if words[4061] ~= "offered to you, hand-in here" or words[4062] ~= "starts here" then
		problem("a giver's quests say: 4061 %q, 4062 %q", tostring(words[4061]), tostring(words[4062]))
	end
end
-- an item: who sells it and what dropped it, theirs, each with its sample (a way's level's evidence
-- names whose)
local sold, soldWords = rowsOf("getsell:159", "Sold by (EG Link)")
if not (sold and soldWords:find("npc:900", 1, true)) then problem("item 159's Sold by (EG Link): %s", soldWords) end
local dropped, dropWords = rowsOf("getdrop:159", "Dropped by (EG Link)")
if not (dropped and dropWords:find("2 of 5|", 1, true)) then problem("item 159's Dropped by (EG Link): %s", dropWords) end
-- prices: this character's standing's first, plain, every other by its standing's name, each for its
-- stack; with no standing of this character's (or no price at it), every one named
local cost = { [4] = 30, [5] = 27, [6] = 25 }
for _, case in ipairs({ { 5, nil, "27c  Neutral 30c  Honored 25c" }, { nil, nil, "Neutral 30c  Friendly 27c  Honored 25c" },
	{ 7, nil, "Neutral 30c  Friendly 27c  Honored 25c" }, { 5, 5, "27c for 5  Neutral 30c for 5  Honored 25c for 5" } }) do
	local said = C.BookFormat.prices(cost, case[1], case[2])
	if said ~= case[3] then problem("C.BookFormat.prices at standing %s, stack %s: %s, want %s", tostring(case[1]), tostring(case[2]), tostring(said), case[3]) end
end
-- this character's standing is their own newest reaction read, never another character's nor other
-- players' (the claimed vendor's H5 is theirs)
if C.BookStore.standingWith(900) ~= nil then problem("the claimed vendor's standing %s: other players' reaction taken as ours", tostring(C.BookStore.standingWith(900))) end
if C.BookStore.standingWith(8) ~= 5 then problem("the seen vendor's standing %s, want ours, 5", tostring(C.BookStore.standingWith(8))) end
B.Add(book, { kind = "unit", via = "target", npc = 8, level = 30, reaction = 7, map = MAP, x = 520, y = 520 }, NOW + 10, "c2")
if C.BookStore.standingWith(8) ~= 5 then problem("another character's reaction to the seen vendor taken as ours: %s", tostring(C.BookStore.standingWith(8))) end
B.Add(book, { kind = "unit", via = "target", npc = 8, level = 30, reaction = 6, map = MAP, x = 520, y = 520 }, NOW + 20, "c1")
if C.BookStore.standingWith(8) ~= 6 then problem("our newer reaction to the seen vendor not taken: %s", tostring(C.BookStore.standingWith(8))) end
local _, ours = rowsOf("npc:8", "Sells")
if not ours:find("item:200=5c for 5", 1, true) then problem("the seen vendor's Sells: a ware of five %s", ours) end
if not ours:find("item:201=6c  not buyable then  starts a quest", 1, true) then problem("the seen vendor's Sells, a ware not buyable that starts a quest: %s", ours) end
-- others' ware: what it costs besides coin and its stock
local _, theirWares = rowsOf("npc:900", "Sells")
if not theirWares:find("Honored 25c for 5  2 Claimed Clam Bag  10 Honor  3 unnamed  1 unnamed  limited, at most 7", 1, true) then problem("the claimed vendor's ware, its costs and stock: %s", theirWares) end
-- an item only others' records name is found by its name, a row to its own page (Drop Tables' too)
local FX = C.BookIndex
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
for _, case in ipairs({ { "claimed cloth", 159 }, { "wolf pelt", 2934 } }) do
	FX.search(case[1])
	-- (the first search builds the index: the item names' catalogue, then every entry)
	for _ = 1, 3000 do
		frames(1)
		if not FX.job and FX.built then break end
	end
	local found
	for _, l in ipairs(FX.top or {}) do if l.item == case[2] then found = l end end
	if not found then problem("searching %q found no item %d (%d matches)", case[1], case[2], FX.n or 0) end
	local row
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "item:" .. case[2] then row = it end end
	if not (row and not row.quiet and row.dest and row.dest.place.key == "item:" .. case[2]) then problem("searching %q: no row to item %d's page, or a dim one", case[1], case[2]) end
	-- its right the first way to get it, short (the item page's design, 2026-12-08)
	local short = row and C.BookRecipeModel.itemWayShort(case[2])
	if not (short and short ~= "" and short ~= "item") then problem("searching %q: item %d's first way %s", case[1], case[2], tostring(short)) end
	FX.search("")
	frames(1)
end
-- a thing its own name matches ranks above one the words match only through a field naming it
-- (the player, 2026-12-05: "unsto" found the vendor selling The Unstoppable Force, not the item):
-- "ware 200" finds item 200 first, its seller (vendor 8, whose ware it is) after
FX.search("ware 200")
for _ = 1, 200 do
	frames(1)
	if not FX.job and FX.built then break end
end
local first, seller = FX.top and FX.top[1], nil
for i, l in ipairs(FX.top or {}) do if l.e and l.e.npc == 8 then seller = i end end
if not (first and first.item == 200 and seller and seller > 1) then
	problem("searching \"ware 200\": first %s, the seller at %s", tostring(first and (first.item or first.key)), tostring(seller))
end
FX.search("")
frames(1)
-- the claimed vendor's prices, all named (no standing of ours) and each for its stack of five; its
-- lessons' needs, a level and a rank each by its skill line's name, a line the game does not name
-- its rank alone; its black market a service; a zone's fishing a way of its own, Luremaster's apart
local _, wares = rowsOf("npc:900", "Sells")
if not wares:find("=Neutral 30c for 5  Friendly 27c for 5  Honored 25c for 5", 1, true) then problem("the claimed vendor's Sells prices: %s", wares) end
-- a trainer only other players read: its lessons, each its needs and its prices, in the page's one
-- Teaches, never dimmed
local taught, lessons = rowsOf("npc:900", "Teaches")
if not lessons:find("cspell:2153=Leatherworking 15  Friendly 50c", 1, true) then problem("the claimed vendor's Teaches: %s", lessons) end
if not lessons:find("cspell:2094=level 34  rank 1", 1, true) then problem("the claimed vendor's Teaches, a level and a rank: %s", lessons) end
for _, r in ipairs(taught and taught.rows or {}) do if r.quiet then problem("the claimed vendor's lesson %s dimmed", r.key) end end
if not (taught and taught.right == tostring(#taught.rows)) then problem("the claimed vendor's Teaches counts %s", taught and taught.right or "none") end
-- the page's order: where it is, then what it is for, How we know last
local order900 = {}
for _, s in ipairs(SECTIONS_MADE("npc:900")) do order900[#order900 + 1] = s.label end
order900 = table.concat(order900, ",")
if not order900:find("^Where,Actions,Sells,Teaches,Services,Flies to,") or not order900:find(",How we know$") then problem("the claimed vendor's sections: %s", order900) end
local _, lured = rowsOf("getfish:159", "Fished in, Luremaster 2 (EG Link)")
if not (lured .. ","):find("ci:fishing:" .. MAP .. "|luremaster:2=1 of 3,", 1, true) then problem("item 159's Fished in, Luremaster 2 (EG Link): %s", lured) end
local _, services = rowsOf("npc:900", "Services")
if not services:find("svc:blackMarketAuctioneer", 1, true) then problem("the claimed vendor's Services: %s", services) end
local _, fished = rowsOf("getfish:159", "Fished in (EG Link)")
if not (fished .. ","):find("ci:fishing:" .. MAP .. "=2 of 6,", 1, true) then problem("item 159's Fished in (EG Link): %s", fished) end
do
local _, gave = rowsOf("quest:1", "Rewards")
for _, want in ipairs({ "reward:item:105=", "q:currency:5=x2", "q:spell:900=", "q:skill=5" }) do
	if not ("," .. gave .. ","):find("," .. want .. ",", 1, true) then problem("quest 1's Rewards lacks %s: %s", want, gave) end
end
local _, choices = rowsOf("quest:1","Choose one")
assert(choices == "reward:choice:106=,reward:choice:107=x2",choices)
local _, paid = rowsOf("questknown:1","Records")
assert(paid:find("qhow:personal=950 XP",1,true) and paid:find("160c",1,true),paid)
end
local _, took = rowsOf("quest:1", "Asks")
if took ~= "q:took:104=x3" then problem("quest 1's Asks: %s", took) end
local _, forIt = rowsOf("quest:3", "For it")
if not forIt:find("npc:3=", 1, true) then problem("quest 3's For it: %s", forIt) end
-- a progress of another character's never this character's count
B.Add(book, { kind = "progress", quest = 3, objective = 1, have = 7, need = 8, map = MAP, x = 330, y = 670 }, NOW + 30, "c2")
local where = section("quest:3", "Where")
local tick = where and where.rows[1]
if not (tick and tick.key == "q:tick:1:" .. MAP and tick.name == "Wolves slain  2/8" and tick.right == "Test Zone" and tick.placed and #tick.placed.spots >= 1) then
	problem("quest 3's Where, its objective: %s %s %s", tostring(tick and tick.key), tostring(tick and tick.name), tostring(tick and tick.right))
end
local boars = where and where.rows[2]
if not (boars and boars.key == "q:tick:2:" .. MAP and boars.name == "Boars slain  1/4") then problem("quest 3's Where, its second objective: %s", tostring(boars and boars.name)) end
if not (where and where.rows[3] and where.rows[3].key == "q:area:" .. MAP and where.rows[3].name == "Quest area") then problem("quest 3's Where, its area") end
local _, kind = rowsOf("quest:5", "Quest")
if kind ~= "q:kind=daily, repeatable, grey to you,q:line=Line A" then problem("quest 5's Quest: %s", kind) end
local _, offered = rowsOf("quest:5", "Where")
if offered ~= "q:offer:" .. MAP .. "=Test Zone" then problem("quest 5's Where: %s", offered) end
-- what a creature is: ours (its level, type, class, PvP flag as last read), theirs where ours lack it
-- (levels, kind, type, the side it is for), Drop Tables' levels with its own counts; a quest's side
local _, ours3 = rowsOf("npc:3", "Creature")
if ours3 ~= "cr:level=5,cr:type=Humanoid,cr:uclass=Warrior,cr:pvp=flagged" then problem("creature 3's Creature: %s", ours3) end
-- a type or class the game does not name: no row, never its number (Target and mark lives in Actions)
local _, ours4 = rowsOf("npc:4", "Creature")
-- (other players' type after ours where the game names none; nothing of theirs where ours says it)
if ours4 ~= "cr:level=5,ccr:type=Beast" then problem("creature 4's Creature, its type and class unnamed: %s", ours4) end
do
	local _, acts4 = rowsOf("npc:4", "Actions")
	if acts4 ~= "target=" then problem("creature 4's Actions: %s", acts4) end
end
-- type 10 ("Not specified") is no row; theirs only where our row shows nothing
local _, ours6 = rowsOf("npc:6", "Creature")
if ours6 ~= "cr:level=5" then problem("creature 6's Creature, of type 10: %s", ours6) end
local _, theirs3 = rowsOf("npc:3", "Creature")
if theirs3:find("ccr:type", 1, true) then problem("creature 3's type named by us, theirs shown too: %s", theirs3) end
local _, theirs4 = rowsOf("npc:4", "Creature")
if not theirs4:find("ccr:type=Beast", 1, true) then problem("creature 4's type unnamed by the game, theirs not shown: %s", theirs4) end
local _, wolf = rowsOf("npc:901", "Creature")
if not wolf:find("ccr:level=10-12,ccr:class=elite,ccr:type=Beast", 1, true) then problem("the claimed wolf's Creature: %s", wolf) end
local _, vend = rowsOf("npc:900", "Creature")
if not vend:find("ccr:side=Horde", 1, true) then problem("the claimed vendor's Creature: %s", vend) end
local _, side7 = rowsOf("quest:777", "Quest")
if not side7:find("cq:side=Horde", 1, true) then problem("quest 777's side: %s", side7) end
-- Home's Profession trainers, a level: each profession some profession trainer teaches (ours: its
-- lessons' spells' line; theirs: the pack's line of their lessons' need, named by the game), a door to
-- its trainers; a class trainer's Cooking lesson none; a trainer of no known kind not checked yet
local level = {}
for _, it in ipairs(C.BookListModel.professionLevel({ place = C.BookPlaces.list("pick", "profession") })) do
	level[#level + 1] = (it.heading and ("#" .. it.heading) or it.key) .. "=" .. (it.right or "")
end
local said = table.concat(level, ",")
for _, want in ipairs({ "prof:356=2 trainers", "prof:165=1 trainer", "#Not checked yet=", "npc:14=open its lessons" }) do
	if not said:find(want, 1, true) then problem("Profession trainers lacks %s: %s", want, said) end
end
-- (a class trainer, kind 0, whose lesson is Cooking's spell: never a door, but not checked yet, so a
-- misread kind hides no trainer)
if said:find("prof:185", 1, true) or not said:find("npc:16=open its lessons", 1, true) then
	problem("a class trainer's Cooking lesson: a door, or not under Not checked yet: %s", said)
end
UI.push(C.BookPlaces.list("profession", 356, "Fishing trainers"))
frames(2)
local fishers = {}
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key then fishers[#fishers + 1] = it.key end end
if not (table.concat(fishers, ","):find("npc:9", 1, true) and table.concat(fishers, ","):find("npc:15", 1, true)) then
	problem("Fishing trainers: %s", table.concat(fishers, ","))
end
if said:find("npc:15=", 1, true) then problem("a trainer whose lesson is Fishing's spell is not checked yet: %s", said) end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
-- Find: "<Profession> trainer"
local FXp = C.BookIndex
for _, case in ipairs({ { "fishing trainer", 9 }, { "leatherworking trainer", 900 } }) do
	FXp.search(case[1])
	for _ = 1, 200 do
		frames(1)
		if not FXp.job and FXp.built then break end
	end
	local found
	for _, l in ipairs(FXp.top or {}) do if l.e and l.e.npc == case[2] then found = true end end
	if not found then problem("searching %q found no trainer %d", case[1], case[2]) end
	FXp.search("")
	frames(1)
end
-- a quest line the game does not name: no row (never a bare ID)
local _, six = rowsOf("quest:6", "Quest")
if six:find("q:line", 1, true) then problem("quest 6's unnamed line shown: %s", six) end
-- Gives: this character's records alone; another's newer window never mixed in, and a quest only
-- another character handed in says so
B.Add(book, { kind = "handin", src = "npc", id = 2, quest = 1, rewards = { [108] = 1 }, coin = 999, xp = 1 }, NOW + 40, "c2")
local _, gave1 = rowsOf("quest:1", "Rewards")
if gave1:find("108", 1, true) or gave1:find("reward:coin", 1, true) then problem("quest 1's Gives mixed in another character's: %s", gave1) end
B.Add(book, { kind = "handin", src = "npc", id = 2, quest = 9, coin = 50, xp = 300 }, NOW + 50, "c2")
local nine = section("questknown:9", "Records")
assert(nine.rows[1].name=="Other character's offer" and nine.rows[1].right:find("300 XP",1,true))
local _, theirs = rowsOf("quest:777", "Quest")
for _, want in ipairs({ "cq:zone=Durotar", "cq:race=yours" }) do
	if not theirs:find(want, 1, true) then problem("quest 777's Quest lacks %s: %s", want, theirs) end
end
local _, theirs8 = rowsOf("quest:778", "Quest")
if not theirs8:find("cq:race=not yours", 1, true) then problem("quest 778, for Skyborne alone: %s", theirs8) end
local sky = C.Claims.Quest(778).races
if C.Claims.ForRace(sky, 95) ~= true or C.Claims.ForRace(sky, 2) ~= false or C.Claims.ForRace("*", 33) ~= true then
	problem("Claims.ForRace misreads a quest's races")
end
-- the zone's list holds the quests whose log zone others put in it, by level, each a door to its page,
-- one of an area within the zone saying it; a list of hundreds asks the game only for the rows painted
QUEST_ASKS = 0
local zq = {}
for i, r in ipairs(C.BookZoneModel.zoneQuestRows(MAP)) do if i <= 2 then zq[#zq + 1] = r.key .. "=" .. r.right end end
if table.concat(zq, ",") ~= "quest:1000=,quest:1003=" then problem("the zone's quests by level: %s", table.concat(zq, ",")) end
local named = {}
for _, r in ipairs(C.BookZoneModel.zoneQuestRows(MAP)) do if r.quest == 777 or r.quest == 778 then named[#named + 1] = r.key .. "=" .. r.right end end
if table.concat(named, ",") ~= "quest:777=level 12,quest:778=level 13  Durotar  Alliance" then problem("the zone's quests logged here: %s", table.concat(named, ",")) end
UI.push(C.BookPlaces.list("zone", MAP, "Test Zone"))
frames(2)
local headed = false
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "head:zq" then headed = true end end
if not headed then problem("the zone's list has no Quests logged here heading") end
UI.push(C.BookPlaces.list("zonequests", MAP, "Test Zone: quests"))
frames(2)
if QUEST_ASKS > 60 then problem("a zone's %d quests asked the game for %d titles at once", #C.BookZoneModel.zoneQuestRows(MAP), QUEST_ASKS) end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
local clam = C.BookStore.catalogue.objects[903]
if not (clam and clam.unseen) then problem("the claimed clam 903: %s", tostring(clam and clam.unseen)) end
local _, opened = rowsOf("getopen:159", "Comes from (EG Link)")
if not (opened:find("ci:object:903", 1, true) and opened:find("ci:object:904", 1, true)) then problem("item 159's Comes from (EG Link): %s", opened) end
-- each thing's How we know holds every way its windows gave (a creature's group corpses, an object's),
-- each record's apart, as the item's page names them; a container's on its page
for _, want in ipairs({ { "npcknown:901", "Drops (EG Link)", "item:159=2 of 5" }, { "npcknown:901", "Drops, in groups (EG Link)", "item:159=1 of 3" },
	{ "objectknown:903", "Gave (EG Link)", "item:159=1 of 7" }, { "item:2589", "Contains", "item:159=4 of 4" } }) do
	local _, words = rowsOf(want[1], want[2])
	if not words:find(want[3], 1, true) then problem("%s's %s: %s", want[1], want[2], words) end
end
-- the quests that ask for an item (EG Link's quest 777 asks for 2 of item 159): its page names them, apart
-- from Get it (an objective is never a reward)
do
	local _, asked = rowsOf("item:159", "Quests that ask for it")
	if not asked:find("askedby:777=2 needed", 1, true) then problem("item 159's Quests that ask for it: %s", asked) end
end
-- the item's page through the window: the cursor down every row (the preview drawn for each), each
-- row pressed and its place walked the same way, then circle back: nothing throws, no list is empty
local page = BOOKPAGE
local function walk(where, depth)
	local ok, err = pcall(frames, 1)
	if not ok then problem("%s: %s", where, tostring(err)) return end
	local n = #WowCompanionCompendium.BookList.stops()
	if n == 0 then
		local seen = {}
		for _, slot in ipairs(WowCompanionCompendium.BookList.slots()) do
			WowCompanionCompendium.BookList.setScroll(slot.top)
			for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do
				if b:IsVisible() and not b.stop and b.entry and (b.name:GetText() or "") ~= "" then seen[b.entry] = true end
			end
			if WowCompanionCompendium.BookList.items()[slot.item].heading or WowCompanionCompendium.BookList.items()[slot.item].note then
				for _, h in ipairs(WowCompanionCompendium.BookList.heads()) do
					if h:IsVisible() and h.oy == -(slot.top - WowCompanionCompendium.BookList.scroll()) and (h.text:GetText() or "") ~= "" then seen[WowCompanionCompendium.BookList.items()[slot.item]] = true end
				end
			end
		end
		if #WowCompanionCompendium.BookList.items() == 0 then problem("%s: empty page", where) end
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if not seen[it] then problem("%s: unreadable %s", where, tostring(it.key)) end end
		return
	end
	for i = 1, n do
		ok, err = pcall(WowCompanionCompendium.BookList.choose, i)
		if ok then ok, err = pcall(frames, 1) end
		if not ok then problem("%s, row %d (%s): %s", where, i, tostring(WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]].key), tostring(err)) end
	end
	if depth > 1 then return end
	for i = 1, n do
		local it = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]]
		if it.dest then
			local top = WowCompanionCompendium.BookNav:Top().place.id
			ok, err = pcall(function() WowCompanionCompendium.BookList.choose(i) page.pad.crossDown() end)
			if not ok then problem("%s, row %d (%s) pressed: %s", where, i, tostring(it.key), tostring(err))
			elseif WowCompanionCompendium.BookNav:Top().place.id ~= top then
				walk(where .. " > " .. tostring(it.key), depth + 1)
				page.pad.circle()
				frames(1)
			end
		end
	end
end
for _, key in ipairs({ "item:159", "item:2934", "item:2589", "object:903", "npc:901", "npc:902" }) do
	UI.push(C.BookPlaces.thing(key))
	walk(key, 1)
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
end
-- an item's page: what it is first: the item as the block's own head (its name, its picture, and
-- under the name its level, its slot and its kind: the tooltip's line that says exactly those is the
-- head's), then every other line of its tooltip in the tooltip's order, all of them in one block
-- that is no stop (never a row a line, never behind an "All n" door), what a vendor pays its last
-- line and labelled so, never "Vendor"; the tooltip's blank line and its own price line are no
-- lines of the block
local itemSec = SECTIONS_MADE("item:159")[1]
local block = itemSec and itemSec.rows[1]
if not (itemSec and itemSec.label == "Item" and #itemSec.rows == 1 and block.tip and block.note) then
	problem("item 159's own section is not one block of its tooltip: %d rows", itemSec and #itemSec.rows or -1)
else
	local said = {}
	for _, l in ipairs(block.tip) do said[#said + 1] = l.left:sub(1, 22) .. (l.right and ("=" .. l.right) or "") end
	local want = "Claimed Cloth|Binds when equipped|+5 Agility|Requires Level 20|3 - 7 Damage=Speed 2.60|"
		.. "Use: Restores 1000 hea|Equip: Improves your c|(3) Set: Increases dam|\"A cloth claimed from |Vendors for=3129c"
	if table.concat(said, "|") ~= want then problem("item 159's tooltip block: %s, want %s", table.concat(said, "|"), want) end
	if block.tip.kind ~= "Item Level 25   Head   Leather" or block.tip.icon ~= 1 then
		problem("item 159's head: %s, picture %s", tostring(block.tip.kind), tostring(block.tip.icon))
	end
end
UI.push(C.BookPlaces.thing("item:159"))
local stops, doors = 0, 0
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
	if it.tip and not (it.note and WowCompanionCompendium.BookList.tipHigh(it, 300) > #it.tip * WC.Style.TIP_LINE) then problem("item 159's block is a stop or has no height for its lines") end
	if (it.key or ""):find("^it:") and not it.note then stops = stops + 1 end
	if (it.key or "") == "all:Item" then doors = doors + 1 end
end
if stops > 0 or doors > 0 then problem("item 159's page: %d stops of the item's own lines, %d doors to the rest of them", stops, doors) end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
-- an item with a price history (101): every row under Price goes somewhere (its usual price and
-- how fast it leaves are facts under the chart, never stops that open nothing); units seen gone is the
-- day's four counts as one block that is no stop, the counts adding up to the observed units
do
	local when, idle = nil, {}
	for _, sec in ipairs(SECTIONS_MADE("item:101")) do
		for _, r in ipairs(sec.rows) do
			if (r.key or ""):find("^price:") and not r.dest then idle[#idle + 1] = r.key end
		end
		if sec.label == "Units seen gone" then when = sec end
	end
	if #idle > 0 then problem("item 101's Price rows that go nowhere: %s", table.concat(idle, ", ")) end
	if when then
		local block, sum = when.rows[1], 0
		for _, n in ipairs(block and block.bars or {}) do sum = sum + n end
		if not (#when.rows == 1 and block.note and block.bars and #block.bars == 4 and sum == 30 and when.right == "By time of scan") then
			problem("item 101's units seen gone: %d rows, bars adding to %d under '%s'", #when.rows, sum, when.right)
		end
	else
		problem("item 101 has no Units seen gone section")
	end
end
for _, sec in ipairs(SECTIONS_MADE("item:159")) do
	for _, r in ipairs(sec.rows) do
		if r.name == "Vendor" or (r.key or ""):find("^price:vendor") then problem("item 159's vendor price still a Vendor row in %s", sec.label) end
	end
end
-- what is still to read: values, never sentences ("Horde house  never read")
local _, toFill = rowsOf("item:159", "To fill in")
for k, words in toFill:gmatch("(gap:house:[^=]+)=([^,]*)") do
	if words ~= "never read" then problem("item 159's To fill in %s says %s", k, words) end
end
for _, r in ipairs((section("item:159", "To fill in") or { rows = {} }).rows) do
	if not r.name:find("^%a+ house$") then problem("item 159's To fill in row named %s", r.name) end
end
-- others' sellers: the seller's name, then the price at this character's standing (none: lowest to
-- highest), never every standing's (they are on the seller's page)
local _, soldTerse = rowsOf("getsell:159", "Sold by (EG Link)")
if not soldTerse:find("npc:900=25c to 30c for 5", 1, true) then problem("item 159's Sold by (EG Link), its price at the standing: %s", soldTerse) end
-- each seller's read its own row, how many players' (item 99999, sold by two reads of two builds: each
-- seller's read its own row, never the first's as the item's)
local _, src99999 = rowsOf("known:99999", "Source")
local vname = C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor"
if not (src99999:find("ci:read:900=3+ players", 1, true) and src99999:find("ci:read:8=4+ players", 1, true)) then
	problem("item 99999's Source: %s", src99999)
end
-- no build numbers or file counts anywhere a player reads, a source named plainly and short (R16 brd-1:
-- a quest page's also-done line said "2 characters, 2 members, build 1.60.1.71139"): every word of the
-- pages of what other players' records name, and of their How we know
do
	local function talk(words)
		local w = tostring(words or ""):lower()
		return w:find("%d+%.%d+%.%d+") or w:find("%f[%a]build%f[%A]") or w:find("%f[%a]files?%f[%A]") or w:find("%f[%a]members%f[%A]")
	end
	for _, key in ipairs({ "item:159", "item:99999", "known:159", "known:99999", "npc:900", "npcknown:900", "npc:8", "npcknown:8",
		"quest:777", "questknown:777", "quest:778" }) do
		for _, sec in ipairs(SECTIONS_MADE(key)) do
			if talk(sec.label) or talk(sec.right) then problem("%s's section %q says %q", key, tostring(sec.label), tostring(sec.right)) end
			for _, r in ipairs(sec.rows) do
				for _, words in ipairs({ r.name or "", r.right or "", r.note or "", r.cols and table.concat(r.cols, " ") or "" }) do
					if talk(words) then problem("%s's %s says %q", key, sec.label, words) end
				end
			end
		end
	end
	local also = section("quest:777", "These characters had also done")
	if not (also and also.rows[1].note == "EG Link, 2+ players") then
		problem("quest 777's also done names its source %q", tostring(also and also.rows[1].note))
	end
	local origFacts = C.BookRecipeModel.itemFacts
	C.BookRecipeModel.itemFacts = function() return { loaded = true, lines = { "Recorded in loot (EG Link Forever 1.60.1.71139 dataset) 2026-12-01" } } end
	local fact
	for _, r in ipairs(C.BookItemModel.howSections(159)[1].rows) do if r.key == "how:1" then fact = r.note end end
	C.BookRecipeModel.itemFacts = origFacts
	if not fact or talk(fact) then problem("an item's evidence says %q", tostring(fact)) end
end
-- the page drawn at the window's three sizes: no row's words cut (the player's photo: a seller's name
-- cut to "J...", a price's standing cut off the row's left edge). Each text's own words measured
-- against its room: a row of one line holds its name and the words at its right side by side; a row
-- too narrow for both is two runs of lines, the name wrapped over the row and the words wrapped under
-- it, its height theirs; nothing cut to a width or a line count. And the preview frames the page's
-- first placed thing, never only the player's own map
local function wide(text) return #(tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[\128-\191]", "")) * 6 end
local function sized(w, h)
	BOOKPAGE.w, BOOKPAGE.h = w, h
	UI.page.host.head.w, UI.chipBar.w, UI.body.w, UI.body.h, UI.shift.w, UI.shift.h = w, w, w, h - 48, w, h - 48
	UI.lay()
	frames(1)
end
-- a row of values in columns: each column as wide as its widest value and never cut, every value drawn
-- (beside the name, on a line under it, or Where under it, wrapped); the name's room never less than
-- its longest word (unless one word is wider than the whole row), wrapped when it must; the row as high
-- as its lines
local function checkCols(b, s, where)
	local it = b.entry
	local room = WowCompanionCompendium.BookList.contentFrame():GetWidth() - 40 - 28
	local floor = 0
	for word in tostring(it.name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("%S+") do floor = math.max(floor, wide(word)) end
	local colsW, below, drawn = 0, false, {}
	for j, w in ipairs(s.group.w) do
		local fs = b.colFs[j]
		if fs and fs.shown and (fs.text or "") ~= "" then
			colsW = colsW + w + 12
			drawn[fs.text] = true
			if (fs.w or 0) > 0 or wide(fs.text) > w then problem("%s: row %s's column %d cut: %s in %d", where, tostring(it.key), j, tostring(fs.text), w) end
			if (fs.ry or 0) < -(8 + 12) then below = true end
		end
	end
	local under = b.right.text or ""
	drawn[under] = true
	for _, v in ipairs(it.cols or {}) do
		if v ~= "" and not drawn[v] then problem("%s: row %s draws no %s", where, tostring(it.key), v) end
	end
	local nameRoom = room - (below and 0 or colsW)
	if nameRoom < floor and not (below and floor > room) then
		problem("%s: row %s's name has %d beside its columns, under its longest word's %d", where, tostring(it.key), nameRoom, floor)
	end
	local nameW = wide(b.name.text)
	if nameW + 1 > nameRoom and (b.name.wraps == false or (b.name.maxLines or 0) > 0) then problem("%s: row %s's name cut", where, tostring(it.key)) end
	if under ~= "" and (b.right.wraps == false or (b.right.maxLines or 0) > 0 or (b.right.w or 0) > 0) then problem("%s: row %s's Where cut", where, tostring(it.key)) end
	local underRoom = below and room or nameRoom
	local lines = math.ceil(math.max(nameW, 1) / math.max(1, nameRoom)) + (below and 1 or 0) + (under ~= "" and math.ceil(wide(under) / math.max(1, underRoom)) or 0)
	if not s or s.h < lines * 12 then problem("%s: row %s %s high for %d lines", where, tostring(it.key), tostring(s and s.h), lines) end
end
for _, size in ipairs({ { 740, 400 }, { 530, 254 }, { 950, 600 } }) do
	sized(size[1], size[2])
	for _, key in ipairs({ "item:159", "item:99999", "npc:900", "npc:901", "npcknown:901" }) do
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
		UI.push(C.BookPlaces.thing(key))
		frames(2)
		local where = ("%s at %dx%d"):format(key, size[1], size[2])
		-- every row of the page, scrolled through
		local seen, checked, colRows = {}, 0, 0
		for _ = 1, 200 do
			for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do
				local it = b.entry
				if b:IsShown() and it and not it.tile and it.kind~="field" and not seen[it] then
					seen[it] = true
					checked = checked + 1
					local s
					for _, slot in ipairs(WowCompanionCompendium.BookList.slots()) do if WowCompanionCompendium.BookList.items()[slot.item] == it then s = slot break end end
					local room = WowCompanionCompendium.BookList.contentFrame():GetWidth() - WowCompanionCompendium.BookList.rowLead(it) - WowCompanionCompendium.BookList.rowTail(it)
					local nameW, rightW = wide(b.name.text), wide(b.right.text)
					if (b.name.text or "") == "" then problem("%s: row %s has no name: %s", where, tostring(it.key), tostring(b.right.text)) end
					-- the long tooltip lines (Use:, Equip:, a set's, the flavour) wrap at every size
					if it.key and it.key:find("^it:tip:%d+$") and tonumber(it.key:match("%d+")) >= 8 and b.form ~= "two" then
						problem("%s: the long tooltip line %s laid on one line", where, it.key)
					end
					if b.form == "cols" then
						colRows = colRows + 1
						checkCols(b, s, where)
					elseif b.form == "two" or b.form == "factTwo" or b.form == "factKVTwo" then
						local lines = math.ceil(nameW / room) + math.ceil(rightW / room)
						if b.name.wraps == false or b.right.wraps == false or (b.name.maxLines or 0) > 0 or (b.right.maxLines or 0) > 0 or (b.name.w or 0) > 0 or (b.right.w or 0) > 0 then
							problem("%s: two-line row %s cut to a width or a line count", where, tostring(it.key))
						end
						if not s or s.h < lines * 12 then problem("%s: two-line row %s %s high for %d lines", where, tostring(it.key), tostring(s and s.h), lines) end
					elseif nameW + (rightW > 0 and rightW + 8 or 0) + 1 > room then -- a pixel to spare
						problem("%s: row %s cut, its name (%d) and the words at its right (%d) past its room %d: %s | %s", where, tostring(it.key),
							nameW, rightW, room, tostring(b.name.text), tostring(b.right.text))
					end
				end
			end
			if WowCompanionCompendium.BookList.scroll() >= WowCompanionCompendium.BookList.most() then break end
			WowCompanionCompendium.BookList.setScroll(WowCompanionCompendium.BookList.scroll() + WowCompanionCompendium.BookList.viewH())
		end
		if checked == 0 then problem("%s painted no rows", where) end
		if key == "npcknown:901" and colRows == 0 then problem("%s painted no row of values in columns", where) end
	end
end
-- a long creature name and a long zone at the smallest size: Where goes under the name, or the
-- columns on a line of their own, never a name squeezed past its longest word
sized(530, 254)
do
	WowCompanionCompendium.BookList.layRows({ { heading = "Dropped by (EG Link)", key = "head:long", cols = { "Looted", "A kill", "Each", "Where" } },
		{ key = "long:1", name = "Thunderhead Hippogryph", cols = { "12 of 120", "33%", "2.5", "The Southern Barrens of the Farthest East" } },
		{ key = "long:2", name = "Supercalifragilisticexpialidocious Brute", cols = { "1 of 2", "50%", "", "Durotar" } } })
	local n = 0
	for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do
		if b:IsShown() and b.entry and b.entry.cols then
			n = n + 1
			local slot
			for _, s in ipairs(WowCompanionCompendium.BookList.slots()) do if WowCompanionCompendium.BookList.items()[s.item] == b.entry then slot = s break end end
			checkCols(b, slot, "a long name and zone at 530x254")
		end
	end
	if n ~= 2 then problem("a long name and zone at 530x254: %d rows of values drawn", n) end
	WowCompanionCompendium.BookRedraw()
end
sized(740, 400)
-- a list longer than the size memo's generation (7,500 rows, each its own words) laid twice: the
-- second lay measures nothing (the memo turns between lays, never within one)
local gauge, measured = WowCompanionCompendium.BookList.gauge, 0
WowCompanionCompendium.BookList.gauge = function(...) measured = measured + 1 return gauge(...) end
local long = {}
for i = 1, 7500 do long[i] = { key = "long:" .. i, name = "Row " .. i, right = i .. " yd" } end
WowCompanionCompendium.BookList.layRows(long)
local first = measured
measured = 0
WowCompanionCompendium.BookList.layRows(long)
if first == 0 or measured > 0 then problem("a 7,500-row list laid twice measured %d then %d", first, measured) end
WowCompanionCompendium.BookList.gauge = gauge
WowCompanionCompendium.BookRedraw()
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
UI.push(C.BookPlaces.thing("item:159"))
frames(2)
SECTIONS_MADE("item:159")
SETTLE(0.6, 600) -- (its ways made again for the draws that asked: each a slice at a time)
-- its name, the page's title, in its quality's colour
WowCompanionCompendium.BookRedraw()
local title
for _, b in ipairs(UI.header.trail.buttons) do if b:IsShown() then title = b.text.text end end
if not (title or ""):find("^|cff1eff00") then problem("item 159's title not in its quality's colour: %s", tostring(title)) end
-- a draw of the page asks the game what the item is once (Core's block is the one read of it), and an
-- item the game has not sent is asked for once (the page read it and asked, then the block did)
do
	local info, load, asks, loads = C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID, 0, 0
	C_Item.GetItemInfo = function(id, ...)
		if id == 159 or id == "item:159" then asks = asks + 1 end
		if UNSENT then return nil end
		return info(id, ...)
	end
	C_Item.RequestLoadItemDataByID = function(id, ...)
		if id == 159 or id == "item:159" then loads = loads + 1 end
		return load(id, ...)
	end
	WowCompanionCompendium.BookRedraw()
	frames(1)
	if asks ~= 1 then problem("a draw of item 159's page asked the game what it is %d times", asks) end
	-- Resolve any earlier shared index request before simulating a cache miss.
	for _, f in ipairs(FRAMES) do
		if f.events and f.events.ITEM_DATA_LOAD_RESULT then f.scripts.OnEvent(f, "ITEM_DATA_LOAD_RESULT", 159, true) end
	end
	SETTLE(0.6, 120)
	asks, UNSENT = 0, true
	WowCompanionCompendium.BookRedraw()
	frames(1)
	if not (asks == 1 and loads == 1) then problem("a draw of an item the game has not sent: asked what it is %d times, asked for it %d times", asks, loads) end
	-- (its ways made again for that draw, a slice at a time, and the page drawn with them)
	SETTLE(0.6, 600)
	-- the game's answer ends the wait: one it cannot send (ITEM_DATA_LOAD_RESULT, false) draws nothing
	-- and asks nothing again (drawn, it was asked for and answered again, every 0.2 s); one that came
	-- draws the page once
	local function answer(success)
		for _, f in ipairs(FRAMES) do
			local on = f.scripts and f.scripts.OnEvent
			if on and f.events and f.events.ITEM_DATA_LOAD_RESULT then on(f, "ITEM_DATA_LOAD_RESULT", 159, success) end
		end
		SETTLE(0.6, 120)
	end
	asks, loads = 0, 0
	answer(false)
	if asks ~= 0 or loads ~= 0 then problem("an item the game cannot send: its answer drew the page and asked again (%d reads, %d asks)", asks, loads) end
	-- Reopening during the shared cooldown must not send another request.
	WowCompanionCompendium.BookRedraw()
	frames(1)
	UI.pop()
	UI.push(C.BookPlaces.thing("item:159"))
	frames(2)
	if loads ~= 0 then problem("an item the game cannot send was asked for %d times more as its page was drawn and opened again", loads) end
	-- Failed answers must not create a request loop in the index either.
	do
		local FX = C.BookIndex
		local waiting, any = nil, 0
		for id in pairs(FX.waitItem) do waiting = waiting or id any = any + 1 end
		if not waiting then
			problem("no index entry waits on an item's name: the failed load's test reads nothing")
		else
			local asked = 0
			local was = C_Item.RequestLoadItemDataByID
			C_Item.RequestLoadItemDataByID = function(id, ...) if id == waiting then asked = asked + 1 end return was(id, ...) end
			for round = 1, 3 do
				for _, f in ipairs(FRAMES) do
					local on = f.scripts and f.scripts.OnEvent
					if on and f.events and f.events.ITEM_DATA_LOAD_RESULT then on(f, "ITEM_DATA_LOAD_RESULT", waiting, false) end
				end
				for _, e in pairs(FX.waitItem[waiting] or {}) do FX.mark(e) end
				SETTLE(0.6, 120)
			end
			C_Item.RequestLoadItemDataByID = was
			if asked ~= 0 then problem("an item the game cannot send was asked for %d times more by the index", asked) end
		end
	end
	CLOCK = CLOCK + 11000
	WowCompanionCompendium.BookRedraw()
	frames(1)
	if loads ~= 1 then problem("item retry after cooldown made %d requests", loads) end
	asks, loads = 0, 0
	UNSENT = nil
	answer(true)
	-- One read by ItemNames validates the arriving data, one paints its page.
	if asks ~= 2 then problem("expected validation and repaint after item arrival, got %d reads", asks) end
	UNSENT = nil
	C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID = info, load
	WowCompanionCompendium.BookRedraw()
	frames(1)
end
-- The selected recipe survives an input change. Selecting its seller frames that seller.
do
	-- its first recipe (Used in, below Get it), chosen as the pad would
	for i, at in ipairs(WowCompanionCompendium.BookList.stops()) do
		local x = WowCompanionCompendium.BookList.items()[at]
		if x and x.dest and x.dest.place.key == "recipe:6499" then WowCompanionCompendium.BookList.choose(i) break end
	end
	local cur = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[WowCompanionCompendium.BookList.selected()] or 0]
	if not (cur and cur.dest and cur.dest.place.key == "recipe:6499" and not WowCompanionCompendium.BookMap.frame():IsShown() and WowCompanionCompendium.BookPreview.peekSpell() == 6499 and WowCompanionCompendium.BookPreview.peekLines()[1]:GetText() == cur.name) then
		problem("item 159: the first recipe has no recipe preview")
	end
	MOUSE = true
	WowCompanionCompendium.BookRedraw()
	assert(WowCompanionCompendium.BookPreview.peekSpell() == 6499, "changing input lost the selected recipe")
	for i, index in ipairs(WowCompanionCompendium.BookList.stops()) do
		local row = WowCompanionCompendium.BookList.items()[index]
		if row.e and row.e.npc == 900 then WowCompanionCompendium.BookList.choose(i); break end
	end
	local sub = WowCompanionCompendium.BookMap.E.sub
	if not (WowCompanionCompendium.BookMap.frame():IsVisible() and sub and sub.e and sub.e.npc == 900 and sub.map == MAP and sub.placed and #sub.placed.spots > 0) then
		problem("item 159: its map preview did not frame the planted seller")
	end
	MOUSE = false
	WowCompanionCompendium.BookRedraw()
end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
-- A profession's page, a catalog (player/research/profession-catalog-design-2026-12-08.md): the search
-- box first, then Blizzard's groups as plain headings (the first titling the Skill column), rows by the
-- skill they need; Season of Discovery's copies the last run, under All recipes alone; a material's
-- name finds the recipes that use it ("uses X"); words only All recipes answers: one row that switches
-- the chip; circle clears the words. The preview: captions and lines, prices still arriving said so
-- (never "not known"), nothing important cut at the narrowest width (about 190)
do
	local LW = 165
	local lwName = C.Game.SkillLineName(LW) or ("Skill " .. LW)
	local profs = C.BookListModel.of({ place = C.BookPlaces.list("recipes", nil, "Professions") }).items
	local lwRow
	for _, it in ipairs(profs) do if it.key == "line:" .. LW then lwRow = it end end
	if not (lwRow and lwRow.right:find("^%d+ recipes?$") and lwRow.icon) then problem("Professions: Leatherworking's row says %s", tostring(lwRow and lwRow.right)) end
	UI.push(C.BookPlaces.list("recipes", LW, lwName))
	frames(2)
	local ent = WowCompanionCompendium.BookNav:Top()
	local function runs()
		local heads, bad, last = {}, nil, nil
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
			if it.heading then heads[#heads + 1] = it.heading last = -1
			elseif it.key and it.key:find("^recipe:") then
				local n = C.BookRecipeModel.recipeSkill(tonumber(it.key:match("%d+"))) or math.huge
				if last and n < last then bad = it.name end
				last = n
				if not (it.icon and it.cols and it.cols[1] and it.right == "") then bad = (bad or "") .. " (row " .. it.name .. ")" end
			end
		end
		return heads, bad
	end
	-- one row layout whatever the words' length (the player's photo, 2026-12-09: a name wrapped beside
	-- "uses Large Glowing Shard" in one run, the words under the name in the next): every recipe row of
	-- every run in one table, its columns beside the name, its words under it in the name's room
	local function oneLayout(why)
		local W, g, room = WowCompanionCompendium.BookList.contentFrame():GetWidth(), nil, nil
		WowCompanionCompendium.BookList.layAll()
		for i, it in ipairs(WowCompanionCompendium.BookList.items()) do
			if it.key and it.key:find("^recipe:") then
				local lay = WowCompanionCompendium.BookList.slots()[i].columns
				g, room = g or WowCompanionCompendium.BookList.slots()[i].group, room or lay.nameRoom
				if WowCompanionCompendium.BookList.slots()[i].group ~= g or lay.numsBelow or lay.nameRoom ~= room or (it.under and lay.under ~= it.under) then
					problem("%s: %s lays out apart from the rows above it (mode %s, name's room %s of %s)", why, it.name,
						tostring(WowCompanionCompendium.BookList.slots()[i].group and WowCompanionCompendium.BookList.slots()[i].group.mode), tostring(lay.nameRoom), tostring(room))
				end
			end
		end
	end
	oneLayout("Made or taught")
	local first, second = WowCompanionCompendium.BookList.items()[1], WowCompanionCompendium.BookList.items()[2]
	if not (first and first.kind=="field" and first.key == "recipes:find" and first.name == "Search " .. lwName) then problem("the catalog's first row is no search box: %s", tostring(first and first.name)) end
	if not (second and second.heading and second.cols and second.cols[1] == "Skill") then problem("the catalog's first run titles no Skill column") end
	local heads, bad = runs()
	if #heads < 2 or bad or table.concat(heads, "|"):find("Season of Discovery", 1, true) then
		problem("Made or taught's runs: %s (out of order: %s)", table.concat(heads, ","), tostring(bad))
	end
	UI.setFilter("catalog")
	frames(1)
	heads, bad = runs()
	if heads[#heads] ~= "Season of Discovery" or bad then problem("All recipes' runs: %s (out of order: %s)", table.concat(heads, ","), tostring(bad)) end
	oneLayout("All recipes")
	local turtle
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "recipe:10511" then turtle = it end end
	if not (turtle and turtle.cols[1] == "185" and turtle.name == "Turtle Scale Breastplate") then problem("Turtle Scale Breastplate's row: %s", tostring(turtle and turtle.cols[1])) end
	-- a material's name: Wicked Leather Gauntlets found by it, saying so
	local mat = CompendiumProfessions.Recipes[19049][3][1]
	local mname = C.Claims.ItemName(mat) or C.Game.ItemName(mat)
	if not mname then problem("Wicked Leather Gauntlets' first material has no name here")
	else
		ent.find = mname
		WowCompanionCompendium.BookRedraw()
		frames(1)
		local wicked
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do if it.key == "recipe:19049" then wicked = it end end
		if not (wicked and wicked.under == "uses " .. mname and wicked.cols[1] == C.BookRecipeModel.skillWords(19049)) then
			problem("searching %q: Wicked Leather Gauntlets says %s under %s", mname, tostring(wicked and wicked.under), tostring(wicked and wicked.cols[1]))
		end
		oneLayout("searching " .. mname)
		if not (UI.model.clear and WowCompanionCompendium.BookList.items()[1].asked and WowCompanionCompendium.BookList.items()[1].name == mname) then problem("the catalog's words asked: no clear for circle") end
	end
	-- words only All recipes answers, under Made or taught: one row that switches the chip
	local only
	for _, spell in ipairs(CompendiumProfessions.LineRecipes[LW]) do
		if not C.BookIndex.recipeWitness(spell) then
			local q, other = CompendiumProfessions.Recipes[spell][1]:lower(), false
			for _, s2 in ipairs(CompendiumProfessions.LineRecipes[LW]) do if C.BookIndex.recipeWitness(s2) and C.BookItemModel.recipeMatch(s2, q) then other = true break end end
			if not other then only = CompendiumProfessions.Recipes[spell][1] break end
		end
	end
	UI.setFilter("all")
	ent.find = only or ""
	WowCompanionCompendium.BookRedraw()
	frames(1)
	local more = WowCompanionCompendium.BookList.items()[#WowCompanionCompendium.BookList.items()]
	if not (only and more and more.key == "recipes:more" and more.name:find("^%d+ more in All recipes$") and more.setFilter == "catalog") then
		problem("searching %q under Made or taught: no row to All recipes (%s)", tostring(only), tostring(more and more.name))
	else
		UI.cross.Plain(more)
		frames(1)
		if WowCompanionCompendium.BookNav:Top().filter ~= "catalog" then problem("the row to All recipes did not switch the chip") end
	end
	UI.editor.clear()
	frames(1)
	if (ent.find or "") ~= "" or UI.model.clear then problem("circle did not clear the catalog's words") end
	-- prices still arriving: said so, never "not known"
	local ready = C.Ready
	C.Ready = function() return false end
	local peek = C.BookItemModel.recipePeek(19049)
	local mk = C.BookRecipeModel.makeItSection(19049)
	C.Ready = ready
	local said = {}
	for _, r in ipairs(mk.rows) do said[#said + 1] = r.note or r.right end
	local arriving = peek.total and peek.total.checking
	for _, m in ipairs(peek.materials) do arriving = arriving and (m.cost or m.checking) end
	if not arriving or table.concat(said, "|"):find("not known", 1, true) or not mk.rows[#mk.rows].note:find("Checking merchants", 1, true) then
		problem("prices still arriving read as unknown: %s / %s", tostring(peek.total and peek.total.checking), table.concat(said, "|"))
	end
	-- The preview in columns (the player, 2026-12-09: "loose label-over-value lines"): every word on one
	-- of four left edges (the head's words, the labels, the values, the materials' names), every sum on
	-- one right edge, each material one line in rows of one pitch, whatever its words' length; at the
	-- narrowest the head, Makes, Learn and the materials all there, and no words sending to Open (the
	-- legend's). A hand-made preview with words too long for any column first, then the recipe's own.
	local pw, ph = WowCompanionCompendium.BookPreview.frame():GetWidth(), WowCompanionCompendium.BookPreview.frame():GetHeight()
	local long = "Thoroughly Overlong Elementium Reinforced Sharpening Compound of the Ages"
	local made = { icon = 1, name = "Dense Sharpening Stone", sub = "Weapon Stones · skill 225",
		facts = { { label = "Makes", text = "Weapon stone, twenty to a stack, bound to whoever picks it up first" }, { text = "Other · level 35", quiet = true },
			{ label = "Learn", text = "Brikk Keencraft, Stranglethorn Vale", cost = WC.Style.Money(9000) }, { text = "and 2 more trainers", quiet = true } },
		materials = { { icon = 1, name = long, count = 12, cost = 4800 }, { icon = 1, name = "Dense Stone", count = 1, cost = 780 },
			{ icon = 1, name = "Coal", count = 2, checking = true } },
		total = { copper = 5580, missing = 2 } }
	local function laid(peek, why)
		WowCompanionCompendium.BookPreview.drawPeek(peek, -4)
		local lefts, rights, texts, at = {}, {}, {}, {}
		for _, f in ipairs(WowCompanionCompendium.BookPreview.peekLines()) do
			if f.shown ~= false and f:IsShown() then
				texts[#texts + 1] = f:GetText()
				at[f:GetText()] = at[f:GetText()] or {}
				table.insert(at[f:GetText()], f)
				local p = f.pts or {}
				if p.TOPRIGHT then rights[p.TOPRIGHT[1]] = true elseif p.TOPLEFT then lefts[p.TOPLEFT[1]] = true end
			end
		end
		local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
		if count(lefts) > 4 or count(rights) > 2 then problem("%s: words on %d left edges and %d right ones (the counts' and the sums')", why, count(lefts), count(rights)) end
		local pitch, last
		for _, m in ipairs(peek.materials) do
			local f = at[m.name] and table.remove(at[m.name], 1)
			if f then
				if not (f.wraps == false and f.maxLines == 1) then problem("%s: the material %q may wrap", why, m.name) end
				local y = f.pts.TOPLEFT[2]
				if last and pitch and math.abs((last - y) - pitch) > 0.01 then problem("%s: the materials' rows are not one pitch (%s at %s, %s under the last)", why, m.name, tostring(y), tostring(pitch)) end
				if last then pitch = last - y end
				last = y
			end
		end
		return table.concat(texts, "|")
	end
	for _, size in ipairs({ { 198, 320 }, { pw, ph } }) do
		WowCompanionCompendium.BookPreview.frame():SetSize(size[1], size[2])
		laid(made, ("a long preview at %d"):format(size[1]))
		local all = laid(C.BookItemModel.recipePeek(19049), ("Wicked Leather Gauntlets at %d"):format(size[1]))
		for _, want in ipairs({ "Wicked Leather Gauntlets", "Makes", "Learn", "MATERIALS", C.BookItemModel.recipePeek(19049).materials[1].name }) do
			if not all:find(want, 1, true) then problem("the preview at %d cut %q: %s", size[1], want, all) end
		end
		if all:find("Open", 1, true) then problem("the preview sends to Open in words: %s", all) end
	end
	WowCompanionCompendium.BookPreview.frame():SetSize(pw, ph)
	-- Each column's content stands Style.PANEL_PAD in from every edge of its well, at the window's
	-- border as at the divider, at its top as at its foot (the player, 2026-12-10: Home's list stood
	-- further from its right edge than its left)
	local function pt(f, point) for _, q in ipairs(f.pts and { f.pts[point] } or {}) do return q[1], q[2] end end
	local P = WC.Style.PANEL_PAD
	UI.lay()
	local LW = pt(UI.dark, "BOTTOMRIGHT")
	local sl, st = pt(WowCompanionCompendium.BookList.scrollFrame(), "TOPLEFT")
	local sr, sb = pt(WowCompanionCompendium.BookList.scrollFrame(), "BOTTOMRIGHT")
	if sl ~= P or st ~= -P or LW - sr ~= P or sb ~= P or WowCompanionCompendium.BookList.contentFrame():GetWidth() ~= LW - 2 * P then
		problem("the list's content in from its well's sides %s and %s, its top and foot %s and %s", sl, LW - sr, -st, sb)
	end
	local pl, ptop = pt(WowCompanionCompendium.BookPreview.frame(), "TOPLEFT")
	local pr, pb = pt(WowCompanionCompendium.BookPreview.frame(), "BOTTOMRIGHT")
	if pl - (LW + WC.Style.SEAM) ~= P or pr ~= -P or pb ~= P or ptop > -P then
		problem("the preview in from its well's sides %s and %s, its top and foot %s and %s", pl - (LW + WC.Style.SEAM), -pr, -ptop, pb)
	end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
end
-- our own flight map read: the master's page says where it flies (the master there, else the point by
-- the game's name), each with its cost and the stops on the way, and how many it cannot reach; the
-- zone's list holds what its map showed of itself (flight points with their side and whether known,
-- points of interest with the map each leads into, graveyards, dungeon entrances), each a place
local P = C.BookPlaces
-- (the live session's header first, as Harvest writes one at each login: its records are this character's)
HARVEST_ON({ kind = "session", character = HarvestCharacterDB.id, start = "reload", schema = 25, time = 100 })
HARVEST_ON({ kind = "flight", src = "npc", id = 950, node = 11, map = MAP, x = 300, y = 300, rows = {
	{ node = 11, reach = 0 }, { node = 12, reach = 1, cost = 99, hops = "12" }, { node = 13, reach = 1, cost = 1611, hops = "12+13" }, { node = 14, reach = 2 } } })
HARVEST_ON({ kind = "taxi", map = MAP, rows = { { node = 11, x = 300, y = 300, faction = 1, known = true },
	{ node = 12, x = 400, y = 500, faction = 1, known = true }, { node = 13, x = 600, y = 100, faction = 2, known = false }, { node = 40 } } })
HARVEST_ON({ kind = "poi", map = MAP, rows = { { poi = 1209, x = 447, y = 456, texture = 13 }, { poi = 1682, x = 500, y = 500, texture = 8, link = 1429 },
	{ poi = 1999, x = 10, y = 10 } } })
HARVEST_ON({ kind = "graveyard", map = MAP, rows = { { graveyard = 5, poi = 1300, x = 200, y = 200, selectable = true } } })
local _, flew = rowsOf("npc:950", "Flies to")
if flew ~= "fl:12=99c|0,fl:13=1611c|1,fl:cannot=1" then problem("the flight master's Flies to: %s", flew) end
if table.concat((section("npc:950", "Flies to") or {}).cols or {}, "|") ~= "Cost|Stops" then problem("the flight master's Flies to columns") end
-- another character's read alone says so, never as this one's
B.Add(book, { kind = "flight", src = "npc", id = 951, node = 12, map = MAP, x = 400, y = 500, rows = { { node = 11, reach = 1, cost = 50, hops = "11" } } }, 5, "c2")
local _, theirFlights = rowsOf("npc:951", "Flies to (another character)")
if not (theirFlights or ""):find("^fl:11=50c|0") then problem("another character's flight map: %s", theirFlights) end
do
	local charts = {}
	for _,f in ipairs(PROVIDED.nav.flightCharts()) do charts[f.node]=true end
	if not charts[11] or charts[12] then problem("nav flight charts missing own or granting alt's") end
end
-- the zone's own lists: flight points (whether known the game's, for the character playing, where it
-- answers), points of interest, graveyards, and the client's own dungeon entrances on the zone (the
-- other continent's not); a list another character read says so
local function zoneSaid(map)
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	UI.push(P.list("zone", map or MAP, "Zone"))
	frames(3)
	local said = {}
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it.heading then said[#said + 1] = "#" .. it.heading
		elseif it.key and it.key:find("^map:") then
			it = C.BookListModel.resolve(it)
			said[#said + 1] = it.key .. "=" .. it.name .. "|" .. table.concat(it.cols or {}, "|") .. (it.placed and "|placed" or "") .. (it.dest and "|go" or "")
		end
	end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	return table.concat(said, ",")
end
-- the continent: 1000 by 800 yd, its top left at world (2000, 1500); MAP on it at x 0.2 to 0.4, y 0.25
-- to 0.45; CHILD (a city under the zone) on MAP at 0.6 to 0.8 both ways, where the game puts it. Deep
-- Hall is at the continent's (0.3, 0.35), MAP's (500, 500); City Hall at MAP's (700, 700), CHILD's
-- (500, 500): a place with its axes swapped, or a zone's rectangle read the wrong way, is elsewhere
local size, origin, rect, at = C_Map.GetMapWorldSize, C_Map.GetWorldPosFromMapPos, C_Map.GetMapRectOnMap, C_Map.GetMapInfoAtPosition
C_Map.GetMapWorldSize = function(map) if map == PARENT then return 1000, 800 end return size(map) end
C_Map.GetWorldPosFromMapPos = function(map, pos) if map == PARENT then return 0, { x = 2000, y = 1500 } end return origin(map, pos) end
C_Map.GetMapRectOnMap = function(map, on)
	if map == MAP and on == PARENT then return 0.2, 0.4, 0.25, 0.45 end
	if map == CHILD and on == MAP then return 0.6, 0.8, 0.6, 0.8 end
	return rect(map, on)
end
C_Map.GetMapInfoAtPosition = function(map, x, y)
	if map == MAP and x > 0.6 and x < 0.8 and y > 0.6 and y < 0.8 then return C_Map.GetMapInfo(CHILD) end
	return at(map, x, y)
end
C.BookZoneModel.entranceMemo = {}
-- (the travel tables load as the page's background work, the list waiting on them)
WC.Travel = nil -- (as at a login: unloaded until a page waits on it)
if not C.Sources.TravelWaits() then problem("WowCompanion_Travel not waited on unloaded") end
local zone = zoneSaid()
if C.Sources.TravelWaits() then problem("a zone's list never loaded WowCompanion_Travel") end
for _, want in ipairs({ "#Flight points,map:fl:12=Crossroads, The Barrens|Horde|Yes|placed|go,map:fl:13=Far Point|Alliance|Yes|placed,map:fl:11=Home Roost|Horde|Yes|placed|go",
	"#Points of interest,map:poi:1999=A place the game has not named||placed,map:poi:1209=Point 1209||placed,map:poi:1682=Point 1682|Unknown place|placed|go",
	"#Graveyards,map:gy:5=Point 1300|Yes|placed", "#Dungeon entrances,map:door:229=City Hall||placed,map:door:227=Deep Hall||placed" }) do
	if not zone:find(want, 1, true) then problem("the zone's own lists lack %s: %s", want, zone) end
end
if zone:find("map:fl:40", 1, true) or zone:find("Far Hall", 1, true) then problem("a point not on this zone listed on it: %s", zone) end
if zone:find("another character", 1, true) then problem("this character's flight points said as another's: %s", zone) end
local function doors(map)
	local out = {}
	for _, d in ipairs(C.BookZoneModel.entrancesOn(map)) do out[#out + 1] = ("%d@%d,%d"):format(d.id, math.floor(d.x + 0.5), math.floor(d.y + 0.5)) end
	table.sort(out)
	return table.concat(out, " ")
end
if doors(MAP) ~= "227@500,500 229@700,700" then problem("the entrances' places on the zone: %s", doors(MAP)) end
-- a city under a zone: its parents walked up to the continent, the entrance the game puts in it on it
if doors(CHILD) ~= "229@500,500" then problem("the entrances' places in the city: %s", doors(CHILD)) end
if not zoneSaid(CHILD):find("#Dungeon entrances,map:door:229=City Hall||placed", 1, true) then problem("the city's list lacks its entrance") end
-- only another character's read of the map's flight points: theirs whether known, where the game does not
-- answer, the section saying so
book.taxis[MAP] = nil
B.Add(book, { kind = "taxi", map = MAP, rows = { { node = 12, x = 400, y = 500, faction = 1, known = false } } }, 5, "c2")
zone = zoneSaid()
if not zone:find("#Flight points (another character),map:fl:12=Crossroads, The Barrens|Horde|No|placed|go", 1, true) then
	problem("another character's flight points: %s", zone)
end
C_Map.GetMapWorldSize, C_Map.GetWorldPosFromMapPos, C_Map.GetMapRectOnMap, C_Map.GetMapInfoAtPosition = size, origin, rect, at
C.BookZoneModel.entranceMemo = {}
-- messages while targeting an object, a boss's encounters, what crafting
-- made and the recipes crafted for it (where, the ranks, the colour last), the variants looted, a
-- lesson already learned by the character who read the list, each read's own build and players
do
-- Replay the Desert Recipe failure and a legacy number equal to a real local ID.
Harvest.ErrorText = function(id) return ({ "Out of range", "You are moving" })[id] end
C.Records.Read("0 session schema=30 time=100\n1 balk o903 ERR_USE_LOCKED_WITH_SPELL_S 1 1451 300 300\n2 balk o903 ERR_SPELL_FAILED_S - 1451 300 300", function(rec, t)
	if rec.kind == "balk" then B.Add(book, rec, t, "c1") end
end)
for _, id in ipairs({ 1, 2, 1 }) do
	HARVEST_ON({ kind = "balk", src = "object", id = 903, error = "ERR_SPELL_FAILED_S", messageID = id, map = MAP, x = 300, y = 300 })
end
if section("object:903", "Errors here") or section("object:903", "Errors while targeted") then problem("object blamed for a UI error") end
local errs = {}
for _, r in ipairs((section("objectknown:903", "Errors while targeted") or { rows = {} }).rows) do errs[#errs + 1] = r.note end
if table.concat(errs, ",") ~= "Out of range ×2,You are moving,Spell failed (reason not recorded),Locked (requirement not recorded) · Recorded number: 1" then problem("the object's errors: %s", table.concat(errs, ",")) end
HARVEST_ON({ kind = "encounter", id = 1084, difficulty = 1, size = 5, won = true, creatures = { 901 } })
HARVEST_ON({ kind = "encounter", id = 1084, difficulty = 99, size = 5, won = false, creatures = { 901 } })
local _, fought = rowsOf("npc:901", "Onyxia")
if fought ~= "enc:fought=2,enc:won=1,enc:difficulty=Normal,enc:size=5" then problem("the boss's encounters: %s", fought) end
-- a recipe the client's tables say makes item 159, its pack entries put back after
local pack = CompendiumProfessions
local making159, recipe3001 = pack.RecipesMaking[159], pack.Recipes[3001]
pack.RecipesMaking[159], pack.Recipes[3001] = { 3001 }, { "Weave Claimed Cloth", { 159, 1 }, {} }
HARVEST_ON({ kind = "craft", spell = 3001, color = 2, line = 165, rank = 120, map = MAP, x = 300, y = 300 })
HARVEST_ON({ kind = "craft", spell = 3001, color = 3, line = 165, rank = 140, map = MAP, x = 310, y = 300 })
HARVEST_ON({ kind = "made", item = 159, quantity = 2 })
HARVEST_ON({ kind = "variant", window = "kill", src = "npc", id = 901, item = 159, suffix = 77, bonus = "5,6" })
B.Add(book, { kind = "craft", spell = 3001, color = 0, line = 165, rank = 90, map = MAP, x = 300, y = 300 }, 5, "c2")
B.Add(book, { kind = "made", item = 159, quantity = 5 }, 5, "c2")
local _, madeWords = rowsOf("item:159", "Made")
if madeWords ~= "made:n=1,made:units=2" then problem("item 159 made: %s", madeWords) end
local _, crafted = rowsOf("item:159", "Crafted")
if crafted ~= "craft:3001=Leatherworking|2|120-140|Trivial" then problem("item 159 crafted: %s", crafted) end
local _, theirCrafts = rowsOf("item:159", "Crafted (another character)")
if theirCrafts ~= "craft:o:3001=Leatherworking|1|90" then problem("item 159 crafted by another character: %s", theirCrafts) end
local _, theirMade = rowsOf("item:159", "Made (another character)")
if theirMade ~= "made:o:n=1,made:o:units=5" then problem("item 159 made by another character: %s", theirMade) end
-- both characters crafted on MAP: one place, every character's points in it
local where = section("item:159", "Where crafted")
local points = 0
for _, spot in ipairs(where and #where.rows == 1 and where.rows[1].placed and where.rows[1].placed.spots or {}) do points = points + spot.support end
if points ~= 3 then problem("item 159's Where crafted: %d rows, %d points (want one row, 3 points)", where and #where.rows or 0, points) end
pack.RecipesMaking[159], pack.Recipes[3001] = making159, recipe3001
-- one Used in, each recipe saying how many it takes (Boiled Clams: one water)
local usedIn = 0
for _, sec in ipairs(SECTIONS_MADE("item:159")) do if sec.label == "Used in" then usedIn = usedIn + 1 end end
local _, usedWords = rowsOf("item:159", "Used in")
if usedIn ~= 1 or not usedWords:find("recipe:6499=x1", 1, true) then problem("item 159's Used in (%d sections): %s", usedIn, usedWords) end
local variants = section("item:159", "Variants seen")
if not (variants and variants.rows[1].name == "Claimed Cloth of the Bear" and variants.rows[1].cols[1] == "1") then
	problem("item 159's variants: %s", variants and variants.rows[1].name or "none")
end
B.Add(book, { kind = "trainer", npc = 13, map = MAP, x = 300, y = 300, rows = { { spell = 133, cost = 10, state = "used" }, { spell = 116, cost = 10, state = "available" },
	{ spell = 7731, cost = 10 } } }, 9e9, "c2")
local taught = section("npc:13", "Teaches")
local learned = {}
for _, r in ipairs(taught and taught.rows or {}) do learned[#learned + 1] = r.key .. "=" .. table.concat(r.cols or {}, "|") end
-- (whether the character playing knows each, the game's answer: never the reader's state, "used" here; a
-- profession's spell, 7731, no value, the game's answer for one not measured true)
local said = table.concat(learned, ",")
if not (taught and said:find("spell:133=10c|No", 1, true) and said:find("spell:116=10c|Yes", 1, true) and (said .. ","):find("spell:7731=10c|,", 1, true)) then
	problem("the lessons known: %s", table.concat(learned, ","))
end
-- a zone's catches by the areas the game named where the line was cast
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
UI.push(P.list("zone", MAP, "Zone"))
frames(2)
local fished = {}
for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
	if it.key == "head:fisharea" then fished[#fished + 1] = "#" .. it.heading .. "|" .. table.concat(it.cols or {}, "|")
	elseif it.key and it.key:find("^fisharea:") then fished[#fished + 1] = it.key .. "=" .. it.name .. "|" .. table.concat(it.cols or {}, "|") end
end
while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
if table.concat(fished, ",") ~= "#Fished at|Catches,fisharea:99=An area the game has not named|1,fisharea:14=Durotar|3" then
	problem("the zone's catches by area: %s", table.concat(fished, ","))
end
end
-- a flight master: where they flew from its node, the master at the other end named
local flies, flown = rowsOf("npc:900", "Flies to")
if not (flies and #flies.rows == 1 and flown:find("cflight:6", 1, true) and flown:find("1:35", 1, true)) then problem("the claimed vendor's Flies to: %s", flown) end
-- a seen thing: where other players saw it, hints beside its own places
if #C.BookStore.othersAt(s8, MAP) ~= 1 then problem("the seen vendor's others' places: %d, want 1", #C.BookStore.othersAt(s8, MAP)) end
-- Drop Tables' counts: their own sections beside EG Link's, the beta's share said, never summed
-- Keep observed windows, quantities and corpse coverage separate.
local function sec(key, label) local s = section(key, label) return s and table.concat(s.cols or {}, "|") or "none" end
local _, theirDrops = rowsOf("npcknown:901", "Drops (EG Link)")
for _, want in ipairs({ "ckills:npc:901=9 of 11", "cunknown:npc:901=1", "item:159=2 of 5|3" }) do
	if not theirDrops:find(want, 1, true) then problem("the wolf's Drops (others) lack %s: %s", want, theirDrops) end
end
if sec("npcknown:901", "Drops (EG Link)") ~= "Looted|Each" then problem("the wolf's Drops (others) columns: %s", sec("npcknown:901", "Drops (EG Link)")) end
local _, groupDrops = rowsOf("npcknown:901", "Drops, in groups (EG Link)")
for _, want in ipairs({ "ckills:npc:901|group=3", "item:159=1 of 3" }) do
	if groupDrops:find("%%") or not groupDrops:find(want, 1, true) then problem("the wolf's Drops, in groups (others) lack %s: %s", want, groupDrops) end
end
local _, onQuest = rowsOf("npcknown:901", "Drops, on its quest (EG Link)")
if onQuest:find("item:159", 1, true) or not onQuest:find("item:2934=5 of 20", 1, true) then
	problem("the wolf's Drops, on its quest (others): its quest item by the key's mixed counts, or its other drop missing: %s", onQuest)
end
local forQuest
for _, s in ipairs(SECTIONS_MADE("npcknown:901")) do
	if s.label:find("^Drops, on its quest, for ") then
		for _, r in ipairs(s.rows) do if r.key == "item:159" then forQuest = table.concat(r.cols, "|") end end
	end
end
if forQuest ~= "3 of 4" then problem("the wolf's quest item by its quest's own counts: %s", tostring(forQuest)) end
local _, byWords2 = rowsOf("getdrop:159", "Dropped by (EG Link)")
if not byWords2:find("ci:npc:901=2 of 5|3|", 1, true) then problem("item 159's Dropped by (EG Link): %s", byWords2) end
local qBy
for _, s in ipairs(SECTIONS_MADE("getdrop:159")) do
	if s.label:find("^Dropped by, on its quest, for ") then qBy = select(2, rowsOf("getdrop:159", s.label)) end
end
if not (qBy and qBy:find("ci:npc:901|quest|q777=3 of 4", 1, true)) then problem("item 159's Dropped by its quest: %s", tostring(qBy)) end
local _, fromWords = rowsOf("getopen:159", "Comes from (EG Link)")
if fromWords:find("%%") or not fromWords:find("ci:object:904=3 of 3|2|", 1, true) then
	problem("item 159's Comes from (EG Link), no kills there, a shared slot's units uncounted: %s", fromWords)
end
-- Drop Tables' solo kills throughout (with loot, coin, looted, a kill), its groups' apart with no share
local _, dtDrops = rowsOf("npcknown:901", "Drops (Drop Tables)")
for _, want in ipairs({ "cdt:kills=6 of 7", "cdt:coin=7c", "cdt:withcoin=5 of 6", "item:159=2 of 6|2" }) do
	if not dtDrops:find(want, 1, true) then problem("the wolf's Drops (Drop Tables) lack %s: %s", want, dtDrops) end
end
local _, dtGroups = rowsOf("npcknown:901", "Drops, in groups (Drop Tables)")
if not (dtGroups:find("cdt:groups=3", 1, true) and (dtGroups .. ","):find("item:159=1 of 2|2,", 1, true)) then
	problem("the wolf's Drops, in groups (Drop Tables): %s", dtGroups)
end
local _, dtBy2 = rowsOf("getdrop:159", "Dropped by (Drop Tables)")
if not dtBy2:find("cdt:opened:901=2 of 6|2|", 1, true) then problem("item 159's Dropped by (Drop Tables): %s", dtBy2) end
local _, dtByGroups = rowsOf("getdrop:159", "Dropped by, in groups (Drop Tables)")
if not dtByGroups:find("cdt:groups:901=1 of 2|2|", 1, true) then problem("item 159's Dropped by, in groups (Drop Tables): %s", dtByGroups) end
-- An unidentified quest's eligible window count is unknown.
local flagged
for _, r in ipairs((section("npcknown:901", "Drops, on its quest (EG Link)") or { rows = {} }).rows) do
	if r.key == "item:3000" then flagged = r.cols end
end
if not (flagged and flagged[1] == "2 quest drops" and (flagged[2] or "") == "") then problem("the quest-flagged item 3000: %s", flagged and table.concat(flagged, "|") or "none") end
-- values, never phrases (others', Drop Tables' and our own counts)
for _, key in ipairs({ "npc:901", "item:159", "npcknown:901", "npcloot:901" }) do
	for _, s in ipairs(SECTIONS_MADE(key)) do
		for _, r in ipairs(s.rows) do
			local words = (r.right or "") .. " " .. table.concat(r.cols or {}, " ")
			for _, phrase in ipairs({ "not said", "died", " a kill", "opened", " each", "looted", "with loot" }) do
				if words:find(phrase, 1, true) then problem("%s's %s row %s says %q: %s", key, s.label, tostring(r.key), phrase, words) end
			end
		end
	end
end
if not dtDrops:find("=2 of 6", 1, true) then problem("the wolf's Drops (Drop Tables): %s", dtDrops) end
local wolfSaid = {}
for _, r in ipairs(SECTIONS_MADE("npcknown:901")[1].rows) do wolfSaid[#wolfSaid + 1] = r.note or "" end
wolfSaid = table.concat(wolfSaid, " / ")
if not wolfSaid:find("counted 10 corpses, levels 10-12, 2 of them on the beta.", 1, true) then problem("the wolf's How we know of Drop Tables: %s", wolfSaid) end
-- the wolf's page: what it drops by name while few, else one door row to their list a level down
-- (every way's items, most often first, no rates); never a rate on the page
local wolfDrops = section("npc:901", "Drops")
local listed = SECTIONS_MADE("npcloot:901")
local many = listed[1] and listed[1].label == "Drops" and #listed[1].rows or 0
if not wolfDrops then problem("the wolf's page has no Drops")
elseif many > C.BookEntityModel.FEW then
	local door = wolfDrops.rows[1]
	if not (door.name == ("%d items"):format(many) and door.dest and door.dest.place.key == "npcloot:901" and (door.right or ""):find("…", 1, true)) then
		problem("the wolf's %d drops: %s %s", many, tostring(door.name), tostring(door.right))
	end
elseif #wolfDrops.rows < many then problem("the wolf's %d drops shown as %d rows", many, #wolfDrops.rows) end
for _, s in ipairs(SECTIONS_MADE("npc:901")) do
	for _, r in ipairs(s.rows) do if (r.right or ""):find("%", 1, true) then problem("the wolf's %s row %s gives a rate: %s", s.label, tostring(r.key), r.right) end end
end
if C.BookPlaces.thingName("npcloot:901") ~= C.BookPlaces.thingName("npc:901") .. ": what it gives" then problem("the wolf's drops' level is called %s", C.BookPlaces.thingName("npcloot:901")) end
local only = C.BookStore.catalogue.npcs[902]
if not (only and only.unseen and B.KindOf(only) == "creature") then problem("Drop Tables' creature 902: unseen %s", tostring(only and only.unseen)) end
local oit = only and C.BookPlaces.thingRow(only, MAP, true, 500, 500)
if not (oit and oit.placed and oit.placed.claimed and #oit.placed.areas == 1) then problem("Drop Tables' creature 902's place: %s", tostring(oit and oit.placed)) end
local _, dtBy = rowsOf("getdrop:159", "Dropped by (Drop Tables)")
if not (dtBy:find("1 of 4|", 1, true) and dtBy:find("2 of 6|", 1, true)) then problem("item 159's Dropped by (Drop Tables): %s", dtBy) end
local _, dtSkin = rowsOf("getskin:2934", "Skinned from (Drop Tables)")
if not dtSkin:find("2 of 2|", 1, true) then problem("item 2934's Skinned from (Drop Tables): %s", dtSkin) end
local dtCredit = false
for _, sec in ipairs(SECTIONS_MADE("credits:1")) do
	if sec.label:find("Forever Drop Tables", 1, true) and sec.right == "CC BY-SA 4.0" then dtCredit = true end
end
if not dtCredit then problem("the Credits page lists no Forever Drop Tables under CC BY-SA 4.0") end
-- the capabilities the Compendium provides (Provide.lua): who sells and drops an item, where a
-- thing stands, a search by name
local SRC, NAV = PROVIDED.itemSource, PROVIDED.nav
local ways = {}
for _, s in ipairs(SRC.sources(159) or {}) do ways[#ways + 1] = s.type .. ":" .. tostring(s.npc) end
local said = table.concat(ways, ",")
for _, want in ipairs({ "vendor:900", "drop:901", "drop:902" }) do
	if not said:find(want, 1, true) then problem("itemSource.sources(159) lacks %s: %s", want, said) end
end
local rec = SRC.npc(900)
if not (rec and rec.spawns[1] and rec.spawns[1].map == MAP and math.abs(rec.spawns[1].x - 55) < 1) then
	problem("itemSource.npc(900): %s", rec and tostring(rec.spawns[1] and rec.spawns[1].x) or "nil")
end
if SRC.npcName(900) ~= (C.NpcNamed(900) and C.NpcName(900) or "Claimed Vendor") then problem("itemSource.npcName(900): %s", tostring(SRC.npcName(900))) end
local found = NAV.find({ name = "claimed vendor", any = true })
if not (found[1] and found[1].id == 900 and found[1].map == MAP) then problem("nav.find: %s", tostring(found[1] and found[1].id)) end
local near = NAV.nearest("vendor")
if not (near and (near.npc == 900 or near.npc == 8)) then problem("nav.nearest('vendor'): %s", tostring(near and near.npc)) end
-- the Market's Yours by where each is (R.ItemHeld, the item page's own): a run of the bags and one of
-- the bank, its age said once the bank was opened and while it is shut; nothing equipped listed (a
-- bag in a bag slot, the player's photo)
do
	local function market()
		local oldItems, read = WC.Market.Items, C_Item.GetItemCount
		WC.Market.Items = function() error("Yours enumerated the auction catalogue") end
		C_Item.GetItemCount = function(id, bank)
			assert(id == 101, "requested an item not present in inventory")
			return read(id, bank)
		end
		UI.push(C.BookPlaces.list("market", nil, "Market"))
		frames(3)
		local got = {}
		for _, it in ipairs(WowCompanionCompendium.BookList.items()) do got[it.key] = it end
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
		WC.Market.Items, C_Item.GetItemCount = oldItems, read
		return got
	end
	book.banked = nil
	local got = market()
	local bags, bank = got["bags:item:101"], got["bank:item:101"]
	if not (got["head:bags"] and bags and bags.name:find("x11$") and got["head:bank"] and bank and bank.name:find("x3$")) then
		local keys = {}
		for k, it in pairs(got) do keys[#keys + 1] = k .. "=" .. tostring(it.name) end
		problem("the Market's Yours by place: %s", table.concat(keys, ", "))
	end
	for k in pairs(got) do if k:find("item:104$") then problem("the Market's Yours lists an equipped bag: %s", k) end end
	if got["head:bank"] and got["head:bank"].right ~= "1" then problem("the bank's run never opened in our records says %s", tostring(got["head:bank"].right)) end
	B.Add(book, { kind = "dialog", what = "banker", src = "npc", id = 4000, map = MAP, x = 500, y = 500 }, NOW - 7200, HarvestCharacterDB.id)
	got = market()
	local right = got["head:bank"] and got["head:bank"].right or ""
	if not (right:find("^1   ") and right ~= "1   ") then problem("the bank's run, opened two hours ago, says %s", right) end
	-- open now: read as it is, no age
	local types = Enum.PlayerInteractionType
	Enum.PlayerInteractionType = types or { Banker = 8 }
	C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function(t) return t == Enum.PlayerInteractionType.Banker end }
	got = market()
	if not (got["head:bank"] and got["head:bank"].right == "1") then problem("the bank's run with the bank open says %s", tostring(got["head:bank"] and got["head:bank"].right)) end
	C_PlayerInteractionManager, Enum.PlayerInteractionType = nil, types
end
-- a seen creature with no spot of Harvest's on a map keeps the point others opened its window at
-- there, said as theirs, and the guide goes to it (the player's word, 2026-12-06)
do
	HARVEST_ON({ kind = "unit", via = "plate", npc = 907, level = 30, reaction = 5, map = MAP, x = 100, y = 100 })
	local m = C.Map(MAP)
	local ours = C.Places.Places(C.Facts(), MAP, m, 907)
	if ours and #ours.spots > 0 then problem("the glimpsed vendor: Harvest's place has spots, the case untested") end
	local e = C.BookStore.catalogue.npcs[907]
	if not (e and not e.unseen and e.claims) then problem("the glimpsed vendor: not seen, or no claim") else
		local GD = WowCompanionCompendium.BookGuide
		for _ = 1, 60 do
			GD.start({ e = e, map = MAP, name = "Glimpsed" })
			if GD.cur then break end
			frames(1)
		end
		local t = GD.cur and GD.cur.places[1]
		if not (t and #GD.cur.places == 1 and math.abs(t.x - 0.6 * m.w) < 0.01 and math.abs(t.y - 0.6 * m.h) < 0.01) then
			problem("the guide to the glimpsed vendor: %s", t and ("%d places, the first at %.1f,%.1f"):format(#GD.cur.places, t.x, t.y) or "none")
		end
		if not (GD.cur and GD.cur.placed and GD.cur.placed.claimed) then problem("the glimpsed vendor's place not said as others'") end
		if GD.cur then GD.stop() end
	end
end
-- Target and mark (the player's ask): on a creature's page in its Actions section (never buried in
-- passive Creature facts), the player's press: cross clicks the page's secure button, its macro the
-- creature's name as the game's client gives it, the target cleared first and the skull kept; none
-- for a creature only a player's record names; the button's macro never set in a fight
do
	local want = "/cleartarget\n/targetexact Creature 900\n/tm [@target,exists] !8"
	local own
	for _, sec in ipairs(SECTIONS_MADE("npc:900")) do if sec.label == "Actions" then own = sec end end
	local r = own and own.rows[1]
	if not (r and r.key == "target" and r.kind == "command" and r.name == "Target and mark" and r.action.macro == want) then
		problem("npc 900's first Actions row: %s %s", tostring(r and r.key), tostring(r and r.action and r.action.macro))
	end
	CompendiumEGLink.npc[906] = "Claimed Ghost\t\tH\t30\t30\t0\tHumanoid\t\t" .. MAP .. ",550,560\t\t\t1\t2\t1\t3\t\tH5"
	if C.NpcName(906) ~= "Claimed Ghost" or C.BookEntityModel.targetMacro(906) ~= nil then
		problem("a creature only EG Link names: %s, its macro %s", C.NpcName(906), tostring(C.BookEntityModel.targetMacro(906)))
	end
	UI.push(C.BookPlaces.thing("npc:900"))
	frames(2)
	WowCompanionCompendium.BookList.layAll()
	for i, idx in ipairs(WowCompanionCompendium.BookList.stops()) do if WowCompanionCompendium.BookList.items()[idx].key == "target" then WowCompanionCompendium.BookList.choose(i) end end
	do
		local armed, up = BOOKPAGE.pad.crossDown(), BOOKPAGE.pad.crossUp()
		if armed ~= "armed" or not up or up.macro ~= want then
			problem("cross on Target and mark armed=%s, its macro %s", tostring(armed), tostring(up and up.macro))
		end
	end
	local said
	for _, p in ipairs(BOOKPAGE.pad.prompts()) do if p[1] == "PAD1" then said = p[2] end end
	if said ~= "Target and mark" then problem("the legend's cross on Target and mark says %s", tostring(said)) end
	-- Controller binding and direct mouse hardware action are distinct; neither uses a footer proxy.
	MOUSE = true
	WowCompanionCompendium.BookRedraw()
	local target
	for _, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.entry.key == "target" then target = b end end
	local press = target and target.surface
	if not (press and press:IsShown() and target.entry.action.macro == want and press:GetParent() ~= target) then problem("mouse action not attached off-row to the named row") end
	if #BOOKPAGE.pad.prompts() ~= 0 then problem("mouse command still offered in the footer") end
	MOUSE = false
	WowCompanionCompendium.BookRedraw()
	for i, idx in ipairs(WowCompanionCompendium.BookList.stops()) do if WowCompanionCompendium.BookList.items()[idx].key == "target" then WowCompanionCompendium.BookList.choose(i) end end
	InCombatLockdown = function() return true end
	if BOOKPAGE.pad.crossDown() ~= nil or BOOKPAGE.pad.crossUp() ~= nil then problem("the press's macro armed in a fight") end
	InCombatLockdown = function() return false end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	-- Header service indicators on Compendium: left end, same place & size as every other tab,
	-- count restored to -HEAD_END at right, and no overlap at all 3 window widths (Home and deep crumbs)
	(function()
		local ahOn, mailOn, mailNew = false, false, true
		WC.Style.HeadIndicator({ key = "house", order = 1, icon = [[Interface\Icons\INV_Hammer_15]], state = function() return ahOn end })
		WC.Style.HeadIndicator({ key = "mail", order = 2, icon = [[Interface\Icons\INV_Letter_15]], state = function() return mailOn, mailNew end })
		local ind = UI.header.indicators
		if not (ind and #ind.items == 2) then
			problem("Compendium header missing service indicators")
		else
			local ah, mail = ind.items[1], ind.items[2]
			local expectAh = WC.Style.HEAD_PAD + WC.Style.HEAD_IND_SIZE / 2
			local expectMail = WC.Style.HEAD_PAD + WC.Style.HEAD_IND_SIZE + WC.Style.HEAD_IND_GAP + WC.Style.HEAD_IND_SIZE / 2
			local ahPt = ah.tex.pts and ah.tex.pts.CENTER
			local mailPt = mail.tex.pts and mail.tex.pts.CENTER
			if ah.offset ~= expectAh or mail.offset ~= expectMail
				or ah.size ~= WC.Style.HEAD_IND_SIZE or mail.size ~= WC.Style.HEAD_IND_SIZE
				or not (ahPt and ahPt[1] == expectAh) or not (mailPt and mailPt[1] == expectMail) then
				problem("Compendium header indicator geometry differs from shared left Style spec")
			end
			if ah.on or mail.on or not mail.marked then
				problem("Compendium header indicator initial state wrong: ah=%s mail=%s mark=%s", tostring(ah.on), tostring(mail.on), tostring(mail.marked))
			end
			ahOn, mailOn, mailNew = true, true, false
			WC.Style.RedrawHeadIndicators()
			if not (ind.items[1].on and ind.items[2].on and not ind.items[2].marked) then
				problem("Compendium header indicators did not update on redraw")
			end
			local indMarkRight = mail.offset + mail.size / 2 + 3.5
			local wasW = UI.page.host.head.w
			local function checkHeader(label, bandW)
				local cntPt = UI.header.state.pts and UI.header.state.pts.RIGHT
				local cntDx = cntPt and cntPt[1] or 0
				if not (cntPt and cntDx == -WC.Style.HEAD_END) then
					problem("Compendium %s at %d: count right end not restored to -HEAD_END", label, bandW)
				end
				local cntRight = bandW + cntDx
				local cntLeft = (UI.header.state.text or "") ~= "" and (cntRight - UI.header.state:GetStringWidth()) or cntRight
				local firstLeft = indMarkRight
				if UI.header.back:IsShown() then
					local bp = UI.header.back.pts and UI.header.back.pts.LEFT
					local bx = bp and bp[1] or 0
					if bx < indMarkRight then
						problem("Compendium %s at %d: back chevron overlaps indicators (%g < %g)", label, bandW, bx, indMarkRight)
					end
					firstLeft = bx + UI.header.back:GetWidth()
				end
				local prevEnd = firstLeft
				local lastEnd = firstLeft
				for _, b in ipairs(UI.header.trail.buttons) do
					if b:IsShown() then
						local pt = b.pts and b.pts.LEFT
						local bx = pt and pt[1] or 0
						if bx < prevEnd then
							problem("Compendium %s at %d: crumb %q overlaps previous (%g < %g)", label, bandW, tostring(b.text.text), bx, prevEnd)
						end
						lastEnd = bx + b:GetWidth()
						prevEnd = lastEnd
					end
				end
				if lastEnd > cntLeft then
					problem("Compendium %s at %d: crumbs overlap count (%g > %g)", label, bandW, lastEnd, cntLeft)
				end
			end
			for _, winW in ipairs({ 560, 760, 980 }) do
				local bandW = winW - 6 - (6 + 6 + 14)
				UI.page.host.head.w = bandW
				-- Home (depth 1) with count at right
				while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
				WowCompanionCompendium.BookRedraw()
				checkHeader("Home", bandW)
				-- Deepest breadcrumb stack with long names + list count at right
				WowCompanionCompendium.BookNav:Push({ id = "test:zones", kind = "list", title = "Zones" })
				WowCompanionCompendium.BookNav:Push({ id = "test:zone", kind = "list", title = "Eastern Plaguelands" })
				WowCompanionCompendium.BookNav:Push({ id = "test:npc", kind = "list", title = "Quartermaster Miranda Breechlock" })
				WowCompanionCompendium.BookNav:Push({ id = "test:all", kind = "list", title = "All 42 wares of the Argent Dawn" })
				UI.model = { count = 1234, right = "1,234 items" }
				UI.header.back:Show()
				WowCompanionCompendium.BookRedraw()
				checkHeader("deep", bandW)
				while WowCompanionCompendium.BookNav:Depth() > 1 do WowCompanionCompendium.BookNav:Pop() end
			end
			UI.page.host.head.w = wasW
			UI.header.back:Hide()
			WowCompanionCompendium.BookRedraw()
		end
	end)()
end
-- one thing in two places of a list (an item a creature drops and is skinned for: the Chat tab's
-- panel lit both, the player's screenshot of 2026-12-10): two rows, one lit, the cursor walking from
-- one to the other; on the second, it stays there as a row comes above them, and through a level
-- in and back out
do
	local of, place = C.BookListModel.of, C.BookPlaces.thing("npcloot:901")
	local function row(key, name, way) return { key = key, name = name, way = way, dest = WC.Row.Place(C.BookPlaces.thing(key)) } end
	local items = { { heading = "Drops" }, row("item:159", "Claimed Cloth", "drop"), row("item:101", "Priced", "drop"),
		{ heading = "Skinned" }, row("item:159", "Claimed Cloth", "skin") }
	C.BookListModel.of = function(ent) if ent.place.id == place.id then return { items = items } end return of(ent) end
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	UI.push(place)
	frames(2)
	local function under() return WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[WowCompanionCompendium.BookList.selected()] or 0] end
	local function lit()
		local n = 0
		for _, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.isLit then n = n + 1 end end
		return n
	end
	local pad = BOOKPAGE.pad
	while WowCompanionCompendium.BookList.selected() > 1 do pad.move(0, -1) end
	if not (under() and under().way == "drop" and lit() == 1) then problem("twice: the cursor not on the drop row alone (%d lit)", lit()) end
	pad.move(0, 1)
	pad.move(0, 1)
	if not (under() and under().way == "skin" and lit() == 1) then problem("twice: the cursor not on the skinned row alone (%d lit)", lit()) end
	items = { { heading = "Drops" }, row("item:150", "Come since", "drop"), row("item:159", "Claimed Cloth", "drop"),
		row("item:101", "Priced", "drop"), { heading = "Skinned" }, row("item:159", "Claimed Cloth", "skin") }
	WowCompanionCompendium.BookRedraw()
	if not (under() and under().way == "skin" and lit() == 1) then
		problem("twice: a row come above moved the cursor off the skinned row onto %s's %s row", tostring(under() and under().key), tostring(under() and under().way))
	end
	pad.crossDown()
	frames(2)
	if WowCompanionCompendium.BookNav:Top().place.id == place.id then problem("twice: cross on the skinned row went nowhere") end
	UI.pop()
	frames(2)
	if not (under() and under().way == "skin" and lit() == 1) then problem("twice: back from the item, the cursor not on the skinned row") end
	C.BookListModel.of = of
	while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
end
return problems
