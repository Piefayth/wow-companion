-- The Compendium's search (no game calls; property-tested: python -I tools/guard.py tools/test_book.py): an
-- inverted index of the words of every entry's fields, kept as entries change, and the exact rules
-- a query is matched and ranked by (docs/proposals/compendium.md, section 3; the player,
-- 2026-12-04: "a user would want full fancy text search", and on typos: "exact").
--
-- An entry is indexed by fields, each a list of texts (BookTab.lua gives them, from what the game
-- names: names, titles, wares, lessons, drops, quests, zones): name, title, service, ware, lesson,
-- drop, gave, quest, zone. A text's words are its runs of letters, digits and apostrophes (any byte
-- of a UTF-8 letter included), lowercased: "Mok'Nathal Grunt" is "mok'nathal" and "grunt".
--
-- Matching, an exact rule: an entry matches a query when every word of the query is a prefix of
-- some word of one of its fields ("lin clo" matches "Linen Cloth"). No typo forgiveness, no score.
-- F.Match gives a query's matching keys and F.Score one key's hit, so a caller scores them a slice
-- at a time (the Compendium a slice a frame).
--
-- Ranking, an exact order (F.Before):
--   1. the best field any query word matched in: name, title, service, then ware, lesson, drop and
--      gave alike, quest, zone
--   2. the count of query words equal to a whole word of the entry's (whole before prefix)
--   3. the text that says why it matched (the best field's text matching the most query words)
--      being exactly the query's words, nothing left over: an entry named "Grunt" before "Grunt
--      Commander" for "grunt" (so a search for a thing's name finds those of that name first)
--   4. distance from the player (things with no place on the player's map after, by their zone's
--      name; no place on record last)
--   5. name, then the entry's key (equal rows never swap)
--
-- The index: words[w] = { [key] = how many of the entry's texts hold w }, sorted = every word in
-- byte order (a binary search to the first word with a prefix, a walk while it holds: never Lua's
-- `<` on strings, which follows the C library's collation), entries[key] = { texts = { { field,
-- text, words }, ... }, has = { [w] = n } }. F.Set replaces an entry's words with exactly its new
-- ones, so an index kept by F.Set and F.Remove equals one built anew from the same entries.
local F = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Find = F

F.FIELDS = { "name", "title", "service", "ware", "lesson", "drop", "gave", "quest", "zone" }
F.RANK = { name = 1, title = 2, service = 3, ware = 4, lesson = 4, drop = 4, gave = 4, quest = 5, zone = 6 }

-- A text's words, lowercased (colour codes and texture codes left out). Only A to Z are lowered:
-- string.lower follows the C library's locale, which on this PC turned a UTF-8 letter's first byte
-- into another (0xC3 to 0xE3), breaking the letter.
local LOWER = {}
for c = 65, 90 do LOWER[string.char(c)] = string.char(c + 32) end
function F.Lower(text) return (text:gsub("[A-Z]", LOWER)) end
function F.Words(text)
	local out = {}
	if type(text) ~= "string" then return out end
	text = F.Lower(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", " "))
	for w in text:gmatch("[0-9a-z\128-\255']+") do out[#out + 1] = w end
	return out
end

-- a before b, byte by byte
local function less(a, b)
	if a == b then return false end
	local n = math.min(#a, #b)
	for i = 1, n do
		local x, y = a:byte(i), b:byte(i)
		if x ~= y then return x < y end
	end
	return #a < #b
end

-- the first index of sorted whose word is not before w (#sorted + 1 when none)
local function first(sorted, w)
	local lo, hi = 1, #sorted + 1
	while lo < hi do
		local mid = math.floor((lo + hi) / 2)
		if less(sorted[mid], w) then lo = mid + 1 else hi = mid end
	end
	return lo
end

local watchers = setmetatable({}, {__mode="k"})
function F.Subscribe(ix,fn) watchers[ix] = fn end
function F.New() return { words = {}, sorted = {}, entries = {} } end

local function addWord(ix, w, key)
	local keys = ix.words[w]
	if not keys then
		keys = {}
		ix.words[w] = keys
		table.insert(ix.sorted, first(ix.sorted, w), w)
	end
	keys[key] = true
end
local function dropWord(ix, w, key)
	local keys = ix.words[w]
	keys[key] = nil
	if next(keys) then return end
	ix.words[w] = nil
	table.remove(ix.sorted, first(ix.sorted, w))
end

local function remove(ix, key)
	local e = ix.entries[key]
	if not e then return end
	for w in pairs(e.has) do
		dropWord(ix, w, key)
	end
	ix.entries[key] = nil
	return true
end
function F.Remove(ix, key)
	if remove(ix,key) and watchers[ix] then watchers[ix](key) end
end

-- entry key's fields now: { [field] = { text, ... } }, each field one of F.FIELDS
local noTexts = {}
function F.Entry(fields)
	local e = { texts = {}, has = {} }
	for _, field in ipairs(F.FIELDS) do
		for _, text in ipairs(fields[field] or noTexts) do
			local words = fields.postings and fields.postings[text] or F.Words(text)
			if #words > 0 then
				e.texts[#e.texts + 1] = { field = field, text = text, words = words }
				for _, w in ipairs(words) do
					if not e.has[w] then
						e.has[w] = true
					end
				end
			end
		end
	end
	return e
end
function F.Set(ix,key,fields)
	local e = F.Entry(fields)
	local old = ix.entries[key]
	if old and #old.texts == #e.texts then
		local same = true
		for i,t in ipairs(e.texts) do
			if old.texts[i].text ~= t.text or old.texts[i].field ~= t.field then same = false break end
		end
		if same then return end
	end
	remove(ix,key)
	for w in pairs(e.has) do addWord(ix,w,key) end
	ix.entries[key] = e
	if watchers[ix] then watchers[ix](key,e) end
end

-- A witnessed item missing from the name pack can still have a live name.
function F.Catalogue(ids, recipes, names, pace, witnessed, ix, onStep, liveName)
	ix = ix or F.New()
	local function put(key, name)
		F.Set(ix, key, {name={name}})
	end
	for spell in pairs(witnessed or {}) do
		local r = recipes[spell]
		if r then
			put("recipe:"..spell,r[1])
			if HarvestChecklist.Spells.Has(spell) then
				put("spell:"..spell,HarvestChecklist.Spells.Name(spell))
			end
		end
		if onStep then onStep() end
		if pace then pace() end
	end
	if witnessed then
		HarvestChecklist.Spells.ObservedNames(function(id,name)
			put("spell:"..id,name)
			if pace then pace() end
		end)
	end
	for id,name in names do
		local n=tonumber(id)
		if ids[n] then
			put("item:"..id,name); ids[n]=nil
			if onStep then onStep() end
		end
		if pace then pace() end
	end
	for id,source in pairs(ids) do
		if source=="witnessed" then
			put("item:"..id, liveName and liveName(id) or "Item "..id)
		end
		if onStep then onStep() end
		if pace then pace() end
	end
	return ix
end

-- Initial lookup and subsequent updates use the same all-words predicate.
function F.Matches(e, qs)
	for _,q in ipairs(qs) do
		local found = false
		for w in pairs(e.has) do
			if w:sub(1,#q) == q then found = true break end
		end
		if not found then return false end
	end
	return true
end
function F.Match(ix, query, pace, indexes, zones)
	local qs = F.Words(query)
	if #qs == 0 then return end
	local p = qs[1]
	for _,q in ipairs(qs) do if #q > #p then p = q end end
	local i, seen, list = first(ix.sorted,p), {}, {}
	while ix.sorted[i] and ix.sorted[i]:sub(1,#p) == p do
		for key in pairs(ix.words[ix.sorted[i]]) do
			if not seen[key] and F.Matches(ix.entries[key],qs) then
				seen[key],list[#list+1] = true,key
			end
			if pace then pace() end
		end
		i = i+1
	end
	-- Shipped rows are candidates. Recheck all words against the current
	-- fields when scoring so a client label can supersede a packed name.
	local function append(kind,id)
		local key = kind..":"..id
		if not seen[key] then seen[key],list[#list+1]=true,key end
	end
	for _,index in ipairs(indexes or {}) do
		local rows = index.tokens
		local n = first(rows,p)
		while rows[n] and rows[n]:sub(1,#p)==p do
			HarvestChecklist.Claims.Postings(rows[n]:match("\t(.+)$"),append,pace)
			n=n+1
		end
	end
	if zones then zones(p,append,pace) end
	return {qs=qs, keys=list, joined=table.concat(qs," ")}
end

-- key's hit for match m (F.Match's): { key, best (F.RANK's), field, why (the text that says why),
-- whole (query words equal to a whole word), exact (why's words are the query's) }
function F.Score(ix, m, key, entry)
	local qs, e = m.qs, entry or ix.entries[key]
	local best, whole, why, field, most = nil, 0, nil, nil, -1
	local wholes = {}
	for _, t in ipairs(e.texts) do
		local n = 0
		for qi, q in ipairs(qs) do
			local hit = false
			for _, w in ipairs(t.words) do
				if w:sub(1, #q) == q then
					hit = true
					if w == q then wholes[qi] = true end
				end
			end
			if hit then n = n + 1 end
		end
		if n > 0 then
			local r = F.RANK[t.field]
			-- the best field's text that matched the most query words, the first of those
			if not best or r < best or (r == best and n > most) then best, why, field, most = r, t, t.field, n end
		end
	end
	if not why then return nil end
	for _ in pairs(wholes) do whole = whole + 1 end
	return { key = key, best = best, field = field, why = why.text, whole = whole,
		exact = table.concat(why.words, " ") == m.joined }
end

-- What the query matches: every F.Score hit of F.Match's keys, in no order; none for a query of no words.
function F.Query(ix, query)
	local m = F.Match(ix, query)
	local out = {}
	for _, key in ipairs(m and m.keys or {}) do out[#out + 1] = F.Score(ix, m, key) end
	return out
end

-- a ranked before b (F.Query's hits with, from the caller: dist, the yards from the player, nil with
-- no place on the player's map; away, the name of the zone it is in elsewhere, nil with no place on
-- record; name)
function F.Before(a, b)
	if a.best ~= b.best then return a.best < b.best end
	if a.whole ~= b.whole then return a.whole > b.whole end
	if a.exact ~= b.exact then return a.exact end
	local ra = a.dist and 1 or a.away and 2 or 3
	local rb = b.dist and 1 or b.away and 2 or 3
	if ra ~= rb then return ra < rb end
	if ra == 1 and a.dist ~= b.dist then return a.dist < b.dist end
	if ra == 2 and a.away ~= b.away then return less(a.away, b.away) end
	if a.name ~= b.name then return less(a.name or "", b.name or "") end
	return less(a.key, b.key)
end

-- how big the index is: its words and entries
function F.Size(ix)
	local n = 0
	for _ in pairs(ix.entries) do n = n + 1 end
	return #ix.sorted, n
end

return F
