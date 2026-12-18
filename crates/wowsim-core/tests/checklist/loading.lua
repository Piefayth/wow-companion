local C = HarvestChecklist
local UI, nav = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav
-- the market: more items than a view holds, each leaving the listings daily, so its read takes frames
local ids = {}
for i = 1, 240 do ids[i] = 5000 + i end
WC.Market.Items = function() return ids end
WC.Market.Evidence = function(h, id) return { perDay = id % 7 + 1 } end
local function frames(n)
	for _ = 1, n do TICK(0.02) end
end
local problems = {}
local function problem(...) problems[#problems + 1] = string.format(...) end
-- the readers held back: the journal by its chunks' reader (a fight would hold every one: they are
-- one background), the rest by their slices
local held = { journal = true, search = true, places = true, market = true }
local reader = C.Records.Reader
C.Records.Reader = function(text)
	local read, at = reader(text)
	return function(fn, stop) if held.journal then return false end return read(fn, stop) end, at
end
local solve, index = C.BookStore.solve, C.BookIndex.work
C.BookStore.solve = function(...) if not held.places then return solve(...) end end
C.BookIndex.work = function(...) if not held.search then return index(...) end end
local NAMES = { ["Reading the market"] = "market" }
for _, r in ipairs(C.BookStore.loading.R) do
	local name, work = NAMES[r.words], r.work
	if name and work then r.work = function(ent) if held[name] then return false end return work(ent) end end
end
local MK = C.BookMarket
-- an item's price facts are the preview's own rows, made in one place: a Market row carries none of
-- them (it carried them too and the preview said every fact twice), each fact has one row, and laid
-- twice the preview shows them once
do
	local f = { cheapest = 1900, up = 10, usualLo = 1985, usualHi = 5100, perDay = 4, read = time() - 2500, house = "Horde" }
	local row = C.BookListModel.marketRow(5001, f)
	row = C.BookListModel.resolve(row)
	if row.whyLines then problem("a Market row carries %d lines of its own beside the preview's facts", #row.whyLines) end
	local rows, seen = MK.priceRows(f), {}
	for _, r in ipairs(rows) do
		if seen[r[1]] then problem("the price facts say %s twice", r[1]) end
		seen[r[1]] = true
	end
	if not (seen["Last scan"] and seen.Usual and seen.Leaves and seen.Read) then problem("the price facts lack a row") end
	local sm = WowCompanionCompendium.BookPreview.factSummary()
	sm:Set(rows, 0, 0, WowCompanionCompendium.BookPreview.frame():GetWidth())
	sm:Set(rows, 0, 0, WowCompanionCompendium.BookPreview.frame():GetWidth())
	local shown = 0
	for _, z in ipairs(sm.items) do if z.label:IsShown() then shown = shown + 1 end end
	if shown ~= #rows then problem("laid twice, the preview shows %d fact rows for %d facts", shown, #rows) end
	sm:Hide()
end
local done = {
	journal = function() return C.Ready() end,
	-- (the search's index and the places are made from the journal: let go before it is read, each
	-- waits on it, and finishes once it is)
	search = function() return C.BookIndex.built or not C.Ready() end,
	places = function()
		for _, r in ipairs(C.BookStore.loading.R) do
			if r.words == "Finding where things stand" then return not r.pending(nav:Top(), WowCompanionCompendium.BookReader()) end
		end
	end,
	market = function() return MK.made ~= nil and MK.made.gone ~= nil end,
}
-- the places turned through: Home, the Market's Most left, Nearby
local turn = {}
for i, m in ipairs(WowCompanionCompendium.BookModes) do
	if m.home or (m.set == "market" and m.filter == "gone") or (m.set == "nearby" and m.filter == "all") then turn[#turn + 1] = i end
end
local everRows, at = {}, 0
local bars = {} -- place -> { lead, share, full }: its status as last seen (each place its own wait)
local homeLaid -- Home's rows and their tops as first drawn
local function look(where)
	local model, words, share = UI.model, WowCompanionCompendium.BookReader().state()
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it.note and (it.note:find("^Still") or it.note:find("[Rr]eading") or it.note:find("[Ff]inding") or it.note:find("[Bb]uilding")) then
			problem("%s: a row says a status (%s)", where, it.note)
		end
	end
	if words and words:find(",") then problem("%s: one status names more than one wait: %s", where, words) end
	if model.waiting and not UI.header.progress.shown then problem("%s: a list held for what it waits on says nothing", where) end
	if words and not UI.header.progress.shown then problem("%s: waiting on %s, no status shown", where, words) end
	local _, _, writing = C.ReadProgress()
	local saving = writing and not writing.ended and not writing.error
	if not words and not saving and UI.header.progress.shown and not UI.header.progress.ending then problem("%s: a status shown with nothing arriving", where) end
	if UI.header.progress.shown and UI.header.state.shown and (UI.header.state.text or "") ~= "" then problem("%s: the status and a count both in the band", where) end
	local key = tostring(nav:Top().place.set or nav:Top().place.kind) .. ":" .. tostring(nav:Top().filter)
	-- Home holds still while its values arrive: the same rows, each where it was
	if nav:Top().place.kind == "home" and not C.BookIndex.asked() then
		local laid = {}
		for i = 1, #WowCompanionCompendium.BookList.stops() do
			local it, slot = WowCompanionCompendium.BookList.items()[WowCompanionCompendium.BookList.stops()[i]], WowCompanionCompendium.BookList.slotOf()[i]
			laid[i] = tostring(it and it.key) .. "@" .. tostring(slot and slot.top)
		end
		laid = table.concat(laid, " ")
		if homeLaid and laid ~= homeLaid then problem("%s: Home's rows moved while its values arrived: %s / %s", where, homeLaid, laid) end
		homeLaid = homeLaid or laid
	end
	-- the bar: never back while the same reader leads in one wait (a place shown anew is a wait of its
	-- own), never full for long while it still waits
	local b = bars[key] or { full = 0 }
	bars[key] = b
	local wait = WowCompanionCompendium.BookReader().place
	if words and words == b.lead and wait == b.wait and share < b.share then problem("%s: %s's bar went back (%d to %d)", where, words, b.share, share) end
	b.wait = wait
	if words and share >= 1000 then b.full = b.full + 1 else b.full = 0 end
	if b.full > 2 then problem("%s: %s's bar full and still waiting", where, words) end
	-- and it moves with the work it waits on: a place it asked for found, the bar on (the player,
	-- 2026-12-05: "progress bars freeze")
	local found, asked, places = 0, 0, C.BookStore.places
	for k in pairs(WowCompanionCompendium.BookReader().awaited) do
		asked = asked + 1
		if places[k] ~= nil then found = found + 1 end
	end
	if words == "Finding where things stand" and b.lead == words and asked == b.asked and found > (b.found or 0) and share <= b.share and share < 1000 then
		problem("%s: a place it waits on found, the bar held at %d", where, share)
	end
	b.lead, b.share, b.found, b.asked = words, share or 0, found, asked
	local stops = #WowCompanionCompendium.BookList.stops()
	if everRows[key] and stops == 0 then problem("%s: %s showed rows, now none", where, key) end
	-- Rows stay in order within each phase; Nearby re-groups once when places settle (preserving every row).
	local now, pos, allKeys = {}, {}, {}
	local settled = not (nav:Top().order and nav:Top().order.settled == false)
	for _, it in ipairs(WowCompanionCompendium.BookList.items()) do
		if it and it.key and not it.heading then allKeys[it.key] = true end
	end
	for i, s in ipairs(WowCompanionCompendium.BookList.stops()) do
		local it = WowCompanionCompendium.BookList.items()[s]
		now[i] = it and it.key
		if it and it.key then pos[it.key] = i end
	end
	local was = everRows[key]
	if was then
		if not was.settled and settled then
			for _, k in ipairs(was) do
				if not allKeys[k] then problem("%s: %s's row %s went on settle", where, key, k) break end
			end
		else
			local last = 0
			for _, k in ipairs(was) do
				local p = pos[k]
				if not p then problem("%s: %s's row %s went", where, key, k) break end
				if p < last then problem("%s: %s's rows moved (%s)", where, key, k) break end
				last = p
			end
		end
	end
	if stops > 0 then now.settled = settled; everRows[key] = now end
	-- a list's frames are what its view holds, never one a row (the Market's 7,597 made 7,597)
	local shownRows = 0
	for _, b in ipairs(WowCompanionCompendium.BookList.pool()) do if b.shown then shownRows = shownRows + 1 end end
	local bound = math.ceil(3 * WowCompanionCompendium.BookList.viewH() / 20 + 2) * math.max(1, math.floor((WowCompanionCompendium.BookList.contentFrame():GetWidth() - 8) / 76))
	if shownRows > bound then problem("%s: %d row frames for %d rows, a view %d high", where, shownRows, stops, WowCompanionCompendium.BookList.viewH()) end
end
WINDOW = CreateFrame("Frame")
BOOKPAGE:Show()
local steps = 0
local function step(where)
	at = at % #turn + 1
	WowCompanionCompendium.BookMode(turn[at])
	frames(1)
	look(where)
	-- and now and then a few frames on the place, one wait, its bar on
	steps = steps + 1
	if steps % 7 == 0 then
		for _ = 1, 4 do
			frames(1)
			look(where .. ", held")
		end
	end
end
-- the bar follows the work (the player, 2026-12-05: "progress bars freeze"): while the places are
-- let go and the journal is read, every place solved moves the bar, and a hidden page's wait ends
-- (reopened, the bar is never held at the share of the wait before)
for k, name in ipairs(ORDER) do
	held[name] = false
	local n = 0
	while not done[name]() and n < 4000 do
		local solves = C.BookStore.solves
		step(("%s let go (%d of %d)"):format(name, k, #ORDER))
		local words, now = WowCompanionCompendium.BookReader().state()
		if name == "places" and n == 3 and C.Ready() and words then
			BOOKPAGE:Hide()
			BOOKPAGE:Show()
			local _, after = WowCompanionCompendium.BookReader().state()
			if after and now and after > now and C.BookStore.solves == solves then
				problem("reopened: the bar at %d of 1000, held from before (%d) with nothing solved", after, now)
			end
		end
		n = n + 1
	end
	if not done[name]() then problem("%s let go: not done in 4000 frames", name) end
end
-- everything let go: each place settles with rows and no status
for _, i in ipairs(turn) do
	WowCompanionCompendium.BookMode(i)
	for _ = 1, 400 do
		if not C.BookStore.finding() then break end
		frames(1)
	end
	frames(1)
	look("all let go")
	if #WowCompanionCompendium.BookList.stops() == 0 then problem("all let go: %s shows no rows", nav:Top().place.set) end
	if WowCompanionCompendium.BookReader().state() then problem("all let go: %s still says %s", nav:Top().place.set, WowCompanionCompendium.BookReader().state()) end
end
C.Records.Reader = reader
return problems
