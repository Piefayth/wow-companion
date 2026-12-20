-- The window's places as a stack: the Compendium's, Auction's and Errands' (the window's grammar,
-- player/research/compendium-navigation-design-2026-12-04.md and window-information-design-2026-12-04.md,
-- section 2: the player, 2026-12-04, "there is no notion of depth in these nested menus. if you are
-- in an inner menu there's no back really, there's no visual cue it's inner"). Pure: no game call,
-- tested by crates/wc-nav/tests/nav/navigation/mod.rs. The bottom is Home; cross pushes the place a row names, circle pops
-- one; nothing else changes depth. The stack is the one truth the page draws from: the trail at the
-- top is its run's names (below), the back prompt names the entry under the top, and each entry keeps its
-- own focus memory (its filter, the row its cursor was on by its identity, the row it was at, its
-- scroll), so a pop puts the page back exactly as it was left.
--
-- N.New(home) -> nav, home a place { id, ... } (a place is the caller's table; id says which place
-- it is: two places with one id are the same place). nav:Top() the top entry, nav:Depth() (1 at
-- Home), nav:Entry(i), nav:Under() the entry under the top (nil at Home).
-- nav:Push(place) -> the top entry: a place already on the stack pops back to it (the stack never
-- holds a place twice, so it is never longer than the places visited), else a new entry starting at
-- its top. nav:Pop() -> the new top (nil at Home: nothing popped). nav:PopTo(i) -> the new top.
-- nav:Reset() back to Home alone, Home's memory kept.
-- An entry: { place, filter, cursor (the identity of the row the cursor is on, Style.Ident), row (its
-- row then), scroll }: the page writes them as the player moves; the model only keeps them.
-- Going in or across (player/research/compendium-breadcrumb-audit-2026-12-08.md, option B, the
-- player's pick of 2026-12-08): the stack stays history (circle pops one), but the trail is the run,
-- not the whole stack. nav:Push(place, how): how nil goes in (the trail grows); how = { across =
-- true, path = { ... } } goes across (to a thing that exists on its own: an NPC's zone, another
-- record) and starts a new run at the place's own path, its parents before it (places, or a tool's
-- words). how is kept on the entry; a push popping back to a place on the stack keeps that entry's.
-- N.Run(nav) -> the index of the newest across entry (1: Home's run). N.Crumbs(nav, nameOf) ->
-- the run's crumbs { text, at | place }: its path first (a path place on the stack under the run
-- pops to it, at; one not on it carries the place, opened across when pressed; a path's words pop
-- to the run's entry), then each entry from the run's to the top. N.BackLeaves(nav) -> whether
-- back leaves the run (the top is the run's own entry, under Home): then the back control names
-- the entry under the top, since the trail does not show it.
-- N.Fold(names, fits) -> crumbs: the trail's crumbs { text, at } (at: the stack index a crumb pops
-- to; nil for the fold), all of them when fits(texts) says they fit, else the first, the parent and
-- the current kept and the middle folded into one crumb saying how many it holds ("2 more": never
-- an ellipsis, which reads as words cut off, the player, 2026-12-02; Blizzard's NavBar folds its
-- overflow the same way), and when even that does not fit, the parent folded too. names may be
-- N.Crumbs' crumbs instead of words: each kept as it is (its at or its place).
local N = {}
WC.Nav = N

local Nav = {}
Nav.__index = Nav

local function entry(place, how) return { place = place, how = how, row = 1, scroll = 0 } end

function N.New(home)
	return setmetatable({ stack = { entry(home) } }, Nav)
end

function Nav:Top() return self.stack[#self.stack] end
function Nav:Depth() return #self.stack end
function Nav:Entry(i) return self.stack[i] end
function Nav:Under() return self.stack[#self.stack - 1] end

function Nav:PopTo(i)
	i = math.max(1, math.min(i, #self.stack))
	if self.boundary and i < self.boundary then self:Link(nil) end
	for j = #self.stack, i + 1, -1 do self.stack[j] = nil end
	return self.stack[i]
end

function Nav:Push(place, how)
	for i, e in ipairs(self.stack) do
		if e.place.id == place.id then return self:PopTo(i) end
	end
	local e = entry(place, how)
	self.stack[#self.stack + 1] = e
	return e
end

function Nav:Pop()
	if #self.stack <= 1 then return nil end
	return self:PopTo(#self.stack - 1)
end

function Nav:Link(from)
	self.from, self.boundary = from, from and self:Depth()
end

function Nav:ReturnTo()
	if self:Depth() == self.boundary then return self.from end
end

function Nav:BackName(nameOf)
	local from = self:ReturnTo()
	if from then return from.trail and from.trail[#from.trail] or from.tab end
	local under = self:Under()
	return under and nameOf(under.place)
end

function Nav:Reset()
	self:Link(nil)
	return self:PopTo(1)
end

function N.Run(nav)
	for i = #nav.stack, 2, -1 do
		local how = nav.stack[i].how
		if how and how.across then return i end
	end
	return 1
end

function N.Crumbs(nav, nameOf)
	local stack, run, out = nav.stack, N.Run(nav), {}
	if nav.boundary and nav.boundary >= run then
		run = nav.boundary
		for _, text in ipairs(nav.from.trail or { nav.from.tab }) do
			out[#out + 1] = { text = text, back = true }
		end
	end
	local how = stack[run].how
	for _, p in ipairs(how and how.path or {}) do
		if type(p) == "string" then
			out[#out + 1] = { text = p, at = run }
		else
			local at
			for j = 1, run - 1 do
				if stack[j].place.id == p.id then at = j break end
			end
			out[#out + 1] = at and { text = nameOf(stack[at].place), at = at } or { text = nameOf(p), place = p }
		end
	end
	for i = run, #stack do out[#out + 1] = { text = nameOf(stack[i].place), at = i } end
	return out
end

function N.BackLeaves(nav)
	return #nav.stack > 1 and N.Run(nav) == #nav.stack
end

function N.Fold(names, fits)
	local n = #names
	local function texts(crumbs)
		local out = {}
		for i, c in ipairs(crumbs) do out[i] = c.text end
		return out
	end
	local all = {}
	for i, name in ipairs(names) do all[i] = type(name) == "table" and name or { text = name, at = i } end
	if n <= 2 or fits(texts(all)) then return all end
	local function fold(k) return { text = ("%d more"):format(k), fold = k } end
	-- the first, the fold, the parent and the current
	if n > 3 then
		local folded = { all[1], fold(n - 3), all[n - 1], all[n] }
		if fits(texts(folded)) then return folded end
	end
	-- the parent folded too: the first, the fold, the current
	return { all[1], fold(n - 2), all[n] }
end

return N
