TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local relays = 0
local relay = t.list.Relay
t.list.Relay = function(...) relays = relays + 1 return relay(...) end
local yards = 98
WC.Errands.Measured = function() return { yards = yards } end
local out = {}
local function heights()
	local h = {}
	-- each row's place and height, and the room its name wraps in (the distance took it: 2026-12-09)
	for i = 1, #t.items do
		local row = t.list.painted[i]
		h[i] = (t.list.tops[i] and (t.list.tops[i].y .. ":" .. t.list.tops[i].h) or "-") .. ":" .. tostring(row and row.text:GetWidth())
	end
	return table.concat(h, ",")
end
for _, where in ipairs({ "plans", "plan" }) do
	if where == "plan" then t.chosen = "plan:Town run" t:Draw() t:Press() end
	yards = 98
	WC.Send("ERRANDS_MEASURED") frame()
	-- a measure that changes nothing lays the list as every draw does (its rows are made anew): the
	-- distance changing lays it no more than that, and no row stands anywhere else
	local before, n, said = heights(), relays, {}
	WC.Send("ERRANDS_MEASURED") frame()
	local same = relays - n
	for _, row in pairs(t.list.painted) do if row.distance then said[#said + 1] = row.distance:GetText() end end
	n = relays
	yards = 1204
	WC.Send("ERRANDS_MEASURED") frame()
	for _, row in pairs(t.list.painted) do if row.distance then said[#said + 1] = row.distance:GetText() end end
	out[where] = (before == heights() and "same heights" or (before .. " then " .. heights())) .. "|" .. (relays - n - same) .. " more relays"
	out[where .. "_said"] = table.concat(said, ",")
end
local d=out
want("the plans: a distance from 98 yd to 1,204 yd moves no row and lays nothing anew", d.plans, "same heights|0 more relays")
want("a plan: a distance from 98 yd to 1,204 yd moves no row and lays nothing anew", d.plan, "same heights|0 more relays")
assert(contains(d.plans_said,"1,204 yd") or contains(d.plans_said,"1204 yd"))
