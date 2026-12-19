TAB(PAGE)
TOOL.page.scroll:SetHeight(600)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local n = MOUSE_WALK(TOOL, "Errands", MISSES)
return table.concat(MISSES, "\n"), n
