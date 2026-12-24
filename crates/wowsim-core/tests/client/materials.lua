-- Wolfshead Helm: 18 Thick Leather, 2 Thick Wolfhide, 8 Wicked Claw, 4 Heavy Silken Thread, 2 Cured
-- Thick Hide. MOUSE picks the input a purchase is made with.
local C, UI, Rows = HarvestChecklist, WowCompanionCompendium.BookUI, WowCompanionCompendium.BookList
local LEATHER, WOLFHIDE, CLAW, THREAD, HIDE = 4304, 8368, 8146, 8343, 8172
local money = WC.Style.Money
local vendors = C.BookStore.vendors
function C.BookStore.vendors(id, visit)
	if id == THREAD then visit(5128, { price = 500, stock = -1, stack = 1 }) end
	return vendors(id, visit)
end
function row(id)
	for i, stop in ipairs(Rows.stops()) do
		local it = Rows.items()[stop]
		if it.key == "item:" .. id then return it, i end
	end
end
function choose(id) Rows.choose(select(2, row(id))) end
function says(id, words)
	local right = row(id).right
	assert(right == words, right .. " | wanted " .. words)
end
function calls(want)
	local got = table.concat(CALLS, ",")
	assert(got == want, got .. " | wanted " .. want)
	CALLS = {}
end
function dock(label)
	for _, b in ipairs(UI.dock.buttons) do if b:IsVisible() and b:GetText() == label then return b end end
end
function legend(key)
	for _, q in ipairs(UI.page.pad.prompts()) do if q[1] == key then return q[2], q.dim or false end end
end
SetMoney(1000000)
AddBagItem(LEATHER, 1)
AddBagItem(HIDE, 2)
STOCK = { [LEATHER] = { { 200, 10 }, { 300, 30 } }, [CLAW] = { { 1500, 5 } }, [THREAD] = { { 9000, 20 } } }
SINGLES[WOLFHIDE] = { { 71, 4000 }, { 72, 5000 } }
