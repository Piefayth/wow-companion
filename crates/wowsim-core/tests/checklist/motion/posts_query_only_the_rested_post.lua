NOLOOKS, ANSWERED = true, {}
LISTINGS = { { auction=1, id=4234, units=10, each=180, total=1800, status="active", left=7000 },
	{ auction=2, id=3820, units=5, each=40, total=200, status="active", left=7000 },
	{ auction=3, id=2318, units=4, each=30, total=120, status="active", left=7000 } }
local timed = {}
C_Timer.After = function(_, fn) timed[#timed+1] = fn end
-- every pause ends, those started meanwhile too, and every search sent is answered
local function rest()
	for _ = 1, 10 do
		local due = timed
		timed = {}
		for _, fn in ipairs(due) do fn() end
		if LOOK_ANSWER then LOOK_ANSWER() end
		WC.AuctionBuying.Tool():Draw()
	end
end
TAB(PAGE)
for _, fn in ipairs(PAGE.hooks.OnShow or {}) do fn(PAGE) end
local t = WC.AuctionBuying.Tool()
rest()
assert(#ASKED_LOOKS == 0, "opening the Counter searched")

local function preview()
	local real, said = t.Lines, nil
	t.Lines = function(self, lines) said = lines return real(self, lines) end
	t.chosen = "yours"
	t:Draw()
	t.Lines = real
	local cheaper = {}
	for _, l in ipairs(said) do if l.cells then cheaper[#cheaper+1] = l.cells[2] end end
	return table.concat(cheaper, ",")
end
local function page()
	local cheaper = {}
	for _, it in ipairs(WC.Pages.Resolve("counter:posts", {}).items) do cheaper[#cheaper+1] = it.detail:match("Cheaper: (.+)$") end
	return table.concat(cheaper, ",")
end
assert(preview() == "Unchecked,Unchecked,Unchecked", preview())
rest()
assert(#ASKED_LOOKS == 0, "resting on the Posts door searched")
assert(page() == "Unchecked,Unchecked,Unchecked", page())
rest()
assert(#ASKED_LOOKS == 0, "building counter:posts searched")

t:Push(t.list:RowOf("yours").entry.dest.place)
assert(t.chosen == "auction:1" and #ASKED_LOOKS == 0, "a post was searched before the cursor rested")
-- passed over within the pause: only the post rested on is asked for
t.chosen = "auction:2"
t:Draw()
rest()
assert(table.concat(ASKED_LOOKS, ",") == "3820", "searched " .. table.concat(ASKED_LOOKS, ","))

-- what that search found is shown by both, still asking nothing
t:Home()
assert(preview() == "Unchecked,0,Unchecked", preview())
assert(page() == "Unchecked,0,Unchecked", page())
rest()
assert(#ASKED_LOOKS == 1, "a known post was searched again")
