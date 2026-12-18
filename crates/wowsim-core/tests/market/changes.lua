TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
-- the rows drawn: the painted rows' entries in order, and the words on them
local function drawn()
	local k, words = {}, {}
	for i = 1, #t.items do
		local row = t.list.painted[i]
		if row and row.entry then
			k[#k + 1] = row.entry.key
			words[#words + 1] = row.text:GetText()
		end
	end
	return table.concat(k, ","), table.concat(words, "|")
end
local out = {}
frame()
-- an errand added while the plans show
STANDING2 = { id = 10, text = "Repair the axe", place = { nearest = "repair" }, at = { name = "Smith", map = 1454, x = 40, y = 50 }, done = {}, added = 2 }
local list = WC.Errands.List
WC.Errands.List = function() local o = list() o[#o + 1] = STANDING2 return o end
WC.Send("ERRANDS_CHANGED")
frame()
out.added, out.added_words = drawn()
out.added_trail = t:TrailWords()
-- a step removed under the cursor while its plan shows
t.chosen = "plan:Town run"
t:Draw()
PAGE.pad.crossDown()
t.chosen = "step:3"
t:Draw()
table.remove(STEPS, 3)
WC.Send("ERRANDS_CHANGED")
frame()
out.removed = drawn()
out.removed_trail = t:TrailWords()
out.chosen = t.chosen
local lit = {}
for i, row in pairs(t.list.painted) do if i == t.chosenAt then lit[#lit + 1] = row.entry.key end end
out.lit = table.concat(lit, ",")
local c=out
want("an errand added while the plans show is drawn among them", c.added, "plan:Town run,errand:9,errand:10")
want("the plans stay shown as an errand is added", c.added_trail, "Plans")
want("a step removed leaves the plan's drawn rows", c.removed, "step:1,step:2,step:4,step:5,step:6")
want("the plan stays shown as its step is removed", c.removed_trail, "Plans  >  Town run")
want("the cursor on the removed step goes to the row now at its place", c.chosen, "step:4")
want("that row is the one lit", c.lit, "step:4")
assert(contains("|"..c.added_words.."|","|Repair the axe|"))
