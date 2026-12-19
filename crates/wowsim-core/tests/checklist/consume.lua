local C = HarvestChecklist
local Cl, UI = C.Claims, WowCompanionCompendium.BookUI
local problems = {}
local function frames(n)
	for _ = 1, n do TICK(0.1) end
end
Cl.Ids = function(kind) return IDS[kind] or {} end
C.Read()
BOOKPAGE:Show()
for _ = 1, 4000 do
	frames(1)
	if C.BookStore.claimsReady() and C.Ready() then break end
end
if not C.BookStore.claimsReady() then problems[#problems + 1] = "the claims were never folded" end
local book = C.BookStore.catalogue
local SRC, NAV = PROVIDED.itemSource, PROVIDED.nav
-- a thing's page and every page of it a level down (its drops' list, How we know): a door's page reads
-- what the thing's own page only points at
local function drawn(key, seen)
	if seen[key] then return end
	seen[key] = true
	for _, sec in ipairs(C.BookListModel.sectionsOf(key) or {}) do
		for _, row in ipairs(sec.rows or {}) do
			local go = row.dest and row.dest.place
			if go and go.kind == "thing" and C.BookPlaces.LEVEL_SIDE[go.key:match("^(%a+):") or ""] or go and go.kind == "thing" and go.key:match("^questknown:") then
				drawn(go.key, seen)
			end
		end
	end
end
for _, key in ipairs(SHOW) do
	local ok, err = pcall(function()
		drawn(key, {})
		local side, id = key:match("^(%a+):(%d+)$")
		id = tonumber(id)
		local e = side == "npc" and book.npcs[id] or side == "object" and book.objects[id]
		if e then C.BookPlaces.thingRow(e, MAP, true, 500, 500) end
		if SRC and side == "item" then SRC.sources(id) end
		if SRC and side == "npc" then SRC.npc(id) SRC.npcName(id) PROVIDED.compendium.thing("npc", id) end
		if SRC and side == "object" and SRC.object then SRC.object(id) end
		UI.push(C.BookPlaces.thing(key))
		frames(2)
		if side == "item" then drawn(key, {}) end
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	end)
	if not ok then problems[#problems + 1] = key .. ": " .. tostring(err) end
end
-- the lists: what there is to do, what is near, the zones and their things, the needs
local P = C.BookPlaces
local places = { P.home(), P.list("todo"), P.list("nearby"), P.list("zones"), P.list("zone", MAP), P.list("zone", "none") }
for _, need in ipairs(C.BookIndex.PICKS) do places[#places + 1] = P.list("pick", need.key) end
-- the zones a data addon's index puts quests on, their lists and their quests' lists
for _, m in ipairs(ZONES or {}) do
	places[#places + 1] = P.list("zone", m)
	places[#places + 1] = P.list("zonequests", m)
end
-- the zones whose own lists the journal holds (their flight points, points of interest, graveyards,
-- dungeon entrances: a zone's list shows them)
for _, field in ipairs({ "taxis", "pois", "graveyards", "entrances" }) do
	for m in C.Checkpoint.Each(C.BookStore.book[field] or {}) do places[#places + 1] = P.list("zone", m) end
end
for _, place in ipairs(places) do
	local ok, err = pcall(function()
		UI.push(place)
		frames(2)
		while WowCompanionCompendium.BookNav:Depth() > 1 do UI.pop() end
	end)
	if not ok then problems[#problems + 1] = tostring(place.id) .. ": " .. tostring(err) end
end
if NAV then
	for _, need in ipairs({ "repair", "vendor", "trainer", "flight", "innkeeper", "mailbox", "bank", "auction", "stable" }) do
		pcall(NAV.nearest, need)
	end
end
-- a service other players' records name is a service only with a name a page can say (BookTab's
-- SERVICE): a window word the Services list takes and no row shows is data read and never shown
local said = {}
for _, side in ipairs({ "npcs", "objects" }) do
	for _, e in pairs(book[side]) do
		if e.claims then
			for _, w in ipairs(C.Book.Services(e)) do
				if not C.BookFormat.SERVICE[w] and not said[w] then
					said[w] = true
					problems[#problems + 1] = ("other players' window %q is a service no page names (BookTab's SERVICE)"):format(w)
				end
			end
		end
	end
end
return problems
