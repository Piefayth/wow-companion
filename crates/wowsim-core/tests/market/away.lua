TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local said
local lines = t.Lines
t.Lines = function(self, list)
	local k = {}
	for i, l in ipairs(list) do k[i] = l.text end
	said = table.concat(k, "|")
	return lines(self, list)
end
local measured = WC.Errands.Measured
local out = {}
for _, where in ipairs({ "front", "plan" }) do
	WC.Errands.Measured = function() return nil end
	if where == "plan" then t.chosen = "plan:Town run" t:Draw() t:Press() t.chosen = "step:3" end
	t:Draw()
	local before = said
	WC.Errands.Measured = measured
	WC.Send("ERRANDS_MEASURED")
	frame()
	out[where] = before == said and "the same lines" or (before .. " then " .. said)
end
local a=out
want("the plans' panel: a distance measured late moves no line", a.front, "the same lines")
want("a plan's panel: a distance measured late moves no line", a.plan, "the same lines")
