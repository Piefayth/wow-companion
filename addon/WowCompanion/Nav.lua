-- The window's places as a stack: the Compendium's, Auction's and Errands' (the window's grammar,
-- player/research/compendium-navigation-design-2026-12-04.md and window-information-design-2026-12-04.md,
-- section 2: the player, 2026-12-04, "there is no notion of depth in these nested menus. if you are
-- in an inner menu there's no back really, there's no visual cue it's inner"). Pure: no game call,
-- tested by tools/test_nav.py. The bottom is Home; cross pushes the place a row names, circle pops
-- one; nothing else changes depth. The stack is the one truth the page draws from: the trail at the
-- top is the stack's names, the back prompt names the entry under the top, and each entry keeps its
-- own focus memory (its filter, the thing its cursor was on by identity, the row it was at, its
-- scroll), so a pop puts the page back exactly as it was left.
--
-- N.New(home) -> nav, home a place { id, ... } (a place is the caller's table; id says which place
-- it is: two places with one id are the same place). nav:Top() the top entry, nav:Depth() (1 at
-- Home), nav:Entry(i), nav:Under() the entry under the top (nil at Home).
-- nav:Push(place) -> the top entry: a place already on the stack pops back to it (the stack never
-- holds a place twice, so it is never longer than the places visited), else a new entry starting at
-- its top. nav:Pop() -> the new top (nil at Home: nothing popped). nav:PopTo(i) -> the new top.
-- nav:Reset() back to Home alone, Home's memory kept.
-- An entry: { place, filter, cursor (the key of the thing the cursor is on), row (its row then),
-- scroll }: the page writes them as the player moves; the model only keeps them.
-- N.Fold(names, fits) -> crumbs: the trail's crumbs { text, at } (at: the stack index a crumb pops
-- to; nil for the fold), all of them when fits(texts) says they fit, else the first, the parent and
-- the current kept and the middle folded into one crumb saying how many it holds ("2 more": never
-- an ellipsis, which reads as words cut off, the player, 2026-12-02; Blizzard's NavBar folds its
-- overflow the same way), and when even that does not fit, the parent folded too.
local N = {}
WC.Nav = N

local Nav = {}
Nav.__index = Nav

local function entry(place) return { place = place, row = 1, scroll = 0 } end

function N.New(home)
	return setmetatable({ stack = { entry(home) } }, Nav)
end

function Nav:Top() return self.stack[#self.stack] end
function Nav:Depth() return #self.stack end
function Nav:Entry(i) return self.stack[i] end
function Nav:Under() return self.stack[#self.stack - 1] end

function Nav:PopTo(i)
	i = math.max(1, math.min(i, #self.stack))
	for j = #self.stack, i + 1, -1 do self.stack[j] = nil end
	return self.stack[i]
end

function Nav:Push(place)
	for i, e in ipairs(self.stack) do
		if e.place.id == place.id then return self:PopTo(i) end
	end
	local e = entry(place)
	self.stack[#self.stack + 1] = e
	return e
end

function Nav:Pop()
	if #self.stack <= 1 then return nil end
	self.stack[#self.stack] = nil
	return self.stack[#self.stack]
end

function Nav:Reset() return self:PopTo(1) end

function N.Fold(names, fits)
	local n = #names
	local function texts(crumbs)
		local out = {}
		for i, c in ipairs(crumbs) do out[i] = c.text end
		return out
	end
	local all = {}
	for i, name in ipairs(names) do all[i] = { text = name, at = i } end
	if n <= 2 or fits(texts(all)) then return all end
	local function fold(k) return { text = ("%d more"):format(k), fold = k } end
	-- the first, the fold, the parent and the current
	local folded = { all[1], fold(n - 3), all[n - 1], all[n] }
	if n == 3 then folded = all end
	if fits(texts(folded)) then return folded end
	-- the parent folded too: the first, the fold, the current
	return { all[1], fold(n - 2), all[n] }
end

return N
