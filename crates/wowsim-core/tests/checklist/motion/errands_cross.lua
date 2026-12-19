WC.Mouse = function() return false end
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 3) WINDOW.pages = { [3] = PAGE }
TAB(PAGE)
TOOL.page.scroll:SetHeight(600)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local returns = 0
local from = {key="panel", trail={"Chat"}, back=function() returns=returns+1 end}
local place = {id="linked", title="Linked", items=function() return {} end}
TOOL:Linked(from, place); TOOL:Home()
assert(returns == 0, "reset invoked the foreign Back callback")
TOOL:Linked(from, place); TOOL:Pop(); assert(returns == 1)
CROSS_WALK(TOOL, PAGE, "Errands", MISSES)
do
	local back = 0
	local from = { tab = "Chat", back = function() back = back + 1 end }
	OPENS.errands({kind="errand", arg=9}, from)
	assert(TOOL.nav:Depth() == 1, "linked root must be drawable")
	assert(PAGE.pad.circle, "linked root has no Circle action")
	PAGE.pad.circle()
	assert(back == 1, "Back from the linked root lost its caller")
end
return table.concat(MISSES, "\n")
