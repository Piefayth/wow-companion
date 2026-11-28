-- The buttons, with no game API (tested by tools/test_simplecontroller.py): a bar's
-- eight, and which bar the buttons held pick (the shoulders and triggers, and any other
-- a bar's chord has), in the order they were pressed (docs/proposals/ordered-chords.md).
local _, SC = ...

-- The eight buttons of a controller bar, Blizzard's order: d-pad left, up, right, down,
-- then square, triangle, circle, cross; and the buttons a bar is picked by.
SC.KEYS = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }
SC.CHORD_KEYS = { "PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER" }
-- what kind of press each is to Step below: "s" a shoulder, "t" a trigger (any other "o")
SC.KIND = { PADLSHOULDER = "s", PADRSHOULDER = "s", PADLTRIGGER = "t", PADRTRIGGER = "t" }
local KIND = SC.KIND

-- The buttons `bars` are told apart by: the shoulders and triggers, then any other
-- button a bar's chord has (a paddle), in the order first met.
function SC.ChordKeys(bars)
	local keys, seen = {}, {}
	for _, key in ipairs(SC.CHORD_KEYS) do
		keys[#keys + 1], seen[key] = key, true
	end
	for _, bar in ipairs(bars) do
		for _, key in ipairs(bar.keys) do
			if not seen[key] then keys[#keys + 1], seen[key] = key, true end
		end
	end
	return keys
end

-- A bar's `order`: "any" (or none), its buttons in any order; "only", in the order of
-- its `keys`; "together", in that order or with some pressed at once.
--
-- What was pressed is a sequence: a letter per button (its place among the buttons told
-- apart), in the order they went down, ">" between; letters with none between went
-- down at once ("AB"), or in an order nothing told ("?AB"). Secure code can make no
-- tables or functions, so the rules are snippets on strings: the bars' secure buttons
-- run them, and so, loaded below, do the editor and the bars shown.
SC.LETTERS = "ABCDEFGHIJKLMNOP"

-- Step(seq, held, kinds, mode): the sequence after a reading of the buttons `held` ("1"
-- or "0" each). Those let go leave it; those new join it at its end. A press is heard
-- when it changes something secure code is told of, so a reading is made at each heard
-- press; one that is silent (by `kinds`, "s" shoulder, "t" trigger, "o" other, and
-- `mode`) joins at the next reading, before the heard ones there:
--   "c" (Blizzard's Compact): a shoulder pressed while a trigger is held is silent;
--   "q" (neither Compact nor its button prompts): every trigger is silent;
--   "a": none is (every press heard, or the buttons read every frame).
-- Silent(kind, trigger, mode) is that rule in plain Lua (`trigger`: one is held).
function SC.Silent(kind, trigger, mode)
	return (mode == "c" and kind == "s" and trigger) or (mode == "q" and kind == "t") or false
end
SC.STEP = [[
	local seq, held, kinds, mode = ...
	local LETTERS = "ABCDEFGHIJKLMNOP"
	local kept, group, unknown, trigger = "", "", false, false
	seq = (seq or "") .. ">"
	for i = 1, strlen(seq) do
		local c = strsub(seq, i, i)
		if c == ">" then
			if group ~= "" then
				kept = kept .. (kept ~= "" and ">" or "") .. ((unknown and strlen(group) > 1) and "?" or "") .. group
			end
			group, unknown = "", false
		elseif c == "?" then
			unknown = true
		else
			local k = strfind(LETTERS, c, 1, true)
			if strsub(held, k, k) == "1" then
				group = group .. c
				if strsub(kinds, k, k) == "t" then trigger = true end
			end
		end
	end
	local silent, heard = "", ""
	for k = 1, strlen(held) do
		local c = strsub(LETTERS, k, k)
		if strsub(held, k, k) == "1" and not strfind(kept, c, 1, true) then
			local kind = strsub(kinds, k, k)
			if (mode == "c" and kind == "s" and trigger) or (mode == "q" and kind == "t") then
				silent = silent .. c
			else
				heard = heard .. c
			end
		end
	end
	if silent ~= "" then kept = kept .. (kept ~= "" and ">" or "") .. (strlen(silent) > 1 and "?" or "") .. silent end
	if heard ~= "" then kept = kept .. (kept ~= "" and ">" or "") .. heard end
	return kept
]]

-- Pick(seq, held): the first bar (n) whose buttons are exactly those held (cb-want<n>,
-- a held pattern) and, ordered (cb-order<n>, its letters in order), whose order the
-- sequence is: each group its next letters, more than one only with cb-together<n>, an
-- untold one never. Run with the bars' attributes on self (cb-count, ...).
SC.PICK = [[
	local seq, held = ...
	for n = 1, self:GetAttribute("cb-count") or 0 do
		if self:GetAttribute("cb-want" .. n) == held then
			local order = self:GetAttribute("cb-order" .. n)
			if not order then return n end
			local together, pos, fits, group = self:GetAttribute("cb-together" .. n), 1, true, ""
			local s = seq .. ">"
			for i = 1, strlen(s) do
				local c = strsub(s, i, i)
				if c == ">" then
					local size = strlen(group)
					if size > 1 and not together then fits = false end
					local slice = strsub(order, pos, pos + size - 1)
					for j = 1, size do
						if not strfind(slice, strsub(group, j, j), 1, true) then fits = false end
					end
					pos, group = pos + size, ""
				elseif c == "?" then
					fits = false
				else
					group = group .. c
				end
			end
			if fits and pos == strlen(order) + 1 then return n end
		end
	end
]]

local function load(body) return loadstring("return function(self, ...) " .. body .. "\nend")() end
local step, pick = load(SC.STEP), load(SC.PICK)

-- What the rules need of `bars`, in that order (the first that fits is picked): the
-- buttons told apart, their kinds, and the bars' attributes for Pick (secure code is
-- given the same).
function SC.Order(bars)
	local keys = SC.ChordKeys(bars)
	local letter, kinds = {}, {}
	for k, key in ipairs(keys) do
		letter[key] = SC.LETTERS:sub(k, k)
		kinds[k] = KIND[key] or "o"
	end
	local attrs = { ["cb-count"] = #bars }
	for n, bar in ipairs(bars) do
		local want, order = {}, {}
		for k, key in ipairs(keys) do want[k] = tContains(bar.keys, key) and "1" or "0" end
		attrs["cb-want" .. n] = table.concat(want)
		if bar.order == "only" or bar.order == "together" then
			for i, key in ipairs(bar.keys) do order[i] = letter[key] end
			attrs["cb-order" .. n] = table.concat(order)
			attrs["cb-together" .. n] = bar.order == "together"
		end
	end
	local self = { GetAttribute = function(_, name) return attrs[name] end }
	return { bars = bars, keys = keys, letter = letter, kinds = table.concat(kinds), attrs = attrs, self = self }
end

-- The buttons of `order` held now, as Step reads them.
function SC.Held(order, isDown)
	local held = {}
	for k, key in ipairs(order.keys) do held[k] = isDown(key) and "1" or "0" end
	return table.concat(held)
end

function SC.Step(seq, held, kinds, mode) return step(nil, seq, held, kinds, mode) end

-- The bar of `order` the buttons held pick, after `seq` (what was pressed before), read
-- by `mode`; and the sequence now.
function SC.Pressed(order, seq, isDown, mode)
	local held = SC.Held(order, isDown)
	seq = step(nil, seq, held, order.kinds, mode)
	local n = pick(order.self, seq, held)
	return n and order.bars[n], seq
end

-- Which of bar n's buttons (by place in its keys) the sequence has pressed in a way it
-- may go on to: an ordered bar's first ones in its order; any other's those held, while
-- all held are its.
function SC.Begun(order, n, seq)
	local bar, lit = order.bars[n], {}
	if bar.order == "only" or bar.order == "together" then
		local pos = 1
		for group in seq:gmatch("[^>]+") do
			if group:sub(1, 1) == "?" or (#group > 1 and bar.order ~= "together") then return lit end
			local slice = order.attrs["cb-order" .. n]:sub(pos, pos + #group - 1)
			for c in group:gmatch(".") do
				if not slice:find(c, 1, true) then return lit end
			end
			for i = pos, pos + #group - 1 do lit[i] = true end
			pos = pos + #group
		end
		return lit
	end
	for c in seq:gmatch("[A-P]") do
		local key = order.keys[SC.LETTERS:find(c, 1, true)]
		local at
		for i, each in ipairs(bar.keys) do
			if each == key then at = i end
		end
		if not at then return {} end
		lit[at] = true
	end
	return lit
end
