"""A selected thing that leaves the list (python -I tools/guard.py tools/test_selection_leaves.py; needs lupa).

On the real tool page (Core's Style.lua, ToolPage.lua...) with a page of three things, each with a
named verb under the pane:
  - with the mouse, the selected thing leaving (an auction cancelled, a post made) clears the
    selection: no thing is lit and its verb's button is not offered for a neighbour, so a second
    quick click on the same spot acts on nothing (cancelling auction A left B selected with its
    Cancel in the same spot, 2026-12-09);
  - cursor moves change only the old and new rows and the pane. When the selected thing
    leaves, the controller continues in the same slot, including after a move in a form.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim.market import load_errands_route as load  # noqa: E402

WALK = r"""
local out = {}
local P = CreateFrame("Frame")
P.host = { head = CreateFrame("Frame", nil, P) }
local rows, pane = { "a", "b", "c" }
local home = { id = "home", title = "Home", items = function()
	local items = {}
	for _, k in ipairs(rows) do
		items[#items + 1] = { key = k, name = k, kind = "thing",
			action = { words = "Cancel " .. k, fn = function() end } }
	end
	return items
end, panel = function(t, item)
	pane = item and item.ident
	if item then
		t:Form(pane, pane, { WC.Row.Field { key = "price", name = "Price" },
			WC.Row.Field { key = "units", name = "Units" }, WC.Row.Field { key = "length", name = "Length" } })
	end
	t:Lines({})
end }
WC.Mouse = function() return true end
local tool = WC.ToolPage(P, home, "Leaves")
for _, h in ipairs(P.hooks.OnShow or {}) do h(P) end
local function verbs()
	local t = {}
	for _, v in ipairs(tool.verbs or {}) do t[#t + 1] = v.label end
	return table.concat(t, ",")
end
assert(not tool.chosen)
local function move(list, from, to, act)
	local painted = {}
	for i, r in pairs(list.painted) do
		r.originalPaint = r.Paint
		r.Paint = function(self)
			assert(i == from or i == to, "repainted unrelated row " .. i)
			painted[i] = true
			self:originalPaint()
		end
	end
	local function unexpected() error("cursor rebuilt page or layout") end
	local items, head, lay = home.items, home.head, list.Lay
	home.items, home.head, list.Lay = unexpected, unexpected, unexpected
	act()
	home.items, home.head, list.Lay = items, head, lay
	for _, r in pairs(list.painted) do r.Paint = r.originalPaint end
	assert(painted[to] and list.painted[to].chosen)
	if from then assert(painted[from] and not list.painted[from].chosen) end
end
move(tool.list, nil, 1, function()
	local r = tool.list.painted[1]
	r.scripts.OnMouseDown(r, "LeftButton")
	r.scripts.OnClick(r, "LeftButton")
end)
assert(pane == "a")
out.mouse_before = tostring(tool.chosen) .. " [" .. verbs() .. "]"
table.remove(rows, 1)
tool:Draw()
out.mouse_left = tostring(tool.chosen) .. " [" .. verbs() .. "]"
WC.Mouse = function() return false end
rows = { "a", "b", "c" }
tool.chosen = "a"
tool:Draw()
move(tool.list, 1, 2, function() P.pad.move(0, 1) end)
assert(pane == "b" and tool:InputRow().key == "b")
tool:EnterForm()
move(tool.formList, 1, 2, function() P.pad.move(0, 1) end)
assert(tool:InputRow().key == "units")
table.remove(rows, 2)
tool:Draw()
assert(not tool.formFocus and pane == "c" and tool.list.painted[2].chosen)
out.pad_left = tostring(tool.chosen)
return out
"""


def main():
    lua = load()
    out = lua.execute(WALK)
    got = {k: out[k] for k in out}
    want = {"mouse_before": "a [Cancel a]", "mouse_left": "nil []", "pad_left": "c"}
    bad = [f"{k}: {got.get(k)!r}, want {v!r}" for k, v in want.items() if got.get(k) != v]
    if bad:
        print("FAIL a selected thing leaving the list:\n  " + "\n  ".join(bad))
        return 1
    print("selection leaves: with the mouse a thing that leaves clears the selection and its "
          "buttons; the controller's cursor passes to the next row")
    return 0


if __name__ == "__main__":
    sys.exit(main())
