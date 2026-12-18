TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local said
local lines = t.Lines
t.Lines = function(self, list)
	local k = {}
	for i, l in ipairs(list) do k[i] = l.kind == "title" and "<place>" or (i == 2 and "<state>") or l.text end
	said = table.concat(k, "|")
	return lines(self, list)
end
local function rowOf(key) for _, it in ipairs(t.items) do if it.key == key then return it end end end
local function shape(it) return ("%s %s %s"):format(tostring(it.icon), tostring(it.iconSize), tostring(it.state ~= nil)) end
local out = {}
t.chosen = "errand:9" t:Draw()
out.standing_row, out.standing_panel = shape(rowOf("errand:9")), said
t.chosen = "plan:Town run" t:Draw() t:Press() t.chosen = "step:3" t:Draw()
out.step_row, out.step_panel = shape(rowOf("step:3")), said
local s=out
want("a standing errand's row is a step's: its ring, its size, its state", s.standing_row, s.step_row)
want("a standing errand's panel: the place, its state, then each fact in order", s.standing_panel, "<place>|<state>|Progress|Away")
want("a step's panel: the same lines, its stop's steps left after them", s.step_panel, "<place>|<state>|Progress|Away|To do")
