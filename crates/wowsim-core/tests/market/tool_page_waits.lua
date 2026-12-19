local out = {}
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local P = CreateFrame("Frame")
P.host = { head = CreateFrame("Frame", nil, P) }
-- a wait in three stages; the last begun and ended inside one draw
local stage, done = 1, 0
local home = { id = "home", title = "Home", items = function() return stage > 3 and { { key = "a", name = "A" } } or {} end,
	progress = function() if stage > 3 then return nil end return done, 10, nil, stage, 3 end,
	head = function() return "", "just now" end }
local tool = WC.ToolPage(P, home, "Waits")
-- the bar's fill as the game's StatusBar keeps it: its value of its most
local fill = tool.header.progress.fill
fill.SetMinMaxValues = function(s, lo, hi) s.most = hi end
fill.SetValue = function(s, v) s.value = v / (s.most or 1) end
for _, h in ipairs(P.hooks.OnShow or {}) do h(P) end
frame()
local seen, full, ageWithBar = {}, false, false
local function watch()
	local bar = tool.header.progress
	if bar.shown and (bar.alpha or 1) > 0 then
		local v = bar.fill.value or 0
		seen[#seen + 1] = v
		if v >= 1 then full = true end
		local age
		for _, r in ipairs(REGIONS) do if r.kind == "FontString" and r.text == "just now" and r.shown then age = true end end
		if age then ageWithBar = true end
	end
end
for s = 1, 2 do
	stage = s
	for d = 0, 10, 5 do done = d tool:Later() frame() watch() end
end
-- the third stage: begun and ended in one draw
stage = 4
tool:Later()
frame() watch()
local gone
for _ = 1, 120 do
	frame() watch()
	if not tool.header.progress.shown then gone = true break end
end
out.end_seen = full
out.end_gone = gone or false
out.age_with_bar = ageWithBar
frame()
local age
for _, r in ipairs(REGIONS) do if r.kind == "FontString" and r.text == "just now" and r.shown then age = true end end
out.age_after = age or false
-- a place left mid-wait: its bar gone with it, never shown full
local other = { id = "other", title = "Other", items = function() return { { key = "b", name = "B" } } end }
local waiting = { id = "wait", title = "Wait", items = function() return {} end, progress = function() return 3, 10 end }
tool:Push(waiting)
frame()
local was = tool.header.progress.shown
tool:Pop()
frame()
out.left_mid_wait = ("%s, then %s"):format(was and "bar" or "no bar", tool.header.progress.shown and ("bar at " .. tostring(tool.header.progress.fill.value)) or "no bar")

-- a long list on a page shown afresh: laid over frames, nothing laid ever moves
WRAPS = true
local clock = 0
debugprofilestop = function() clock = clock + 1 return clock end
local Q = CreateFrame("Frame")
Q.host = { head = CreateFrame("Frame", nil, Q) }
local many = {}
for i = 1, 600 do many[i] = { key = "r" .. i, name = ("Row %d "):format(i) .. ("word "):rep(9 + i % 7), detail = ("detail "):rep(6 + i % 5) } end
local long = { id = "long", title = "Long", layout = "full", items = function() return many end }
-- from a short place, whose rows leave the scroll bar hidden
local short = { id = "short", title = "Short", layout = "full", items = function() return { { key = "s", name = "S" } } end }
local t2 = WC.ToolPage(Q, short, "Long")
-- every string wraps in its width (the rows' probes too)
for _, r in ipairs(REGIONS) do if r.kind == "FontString" then r.wraps = true end end
for _, h in ipairs(Q.hooks.OnShow or {}) do h(Q) end
frame()
t2:Push(long)
local moved, widths, lastW, firstLaid = 0, 0, nil, nil
local was = {}
for f = 1, 400 do
	frame()
	local list = t2.list
	local w = t2.page.content:GetWidth()
	if w ~= lastW then widths, lastW = widths + 1, w end
	firstLaid = firstLaid or list.laid
	for i = 1, list.laid do
		local t = list.tops[i]
		local k = t.y .. ":" .. t.h
		if was[i] and was[i] ~= k then moved = moved + 1 end
		was[i] = k
	end
	if list.laid >= #many then break end
end
local view = t2.page.scroll:GetHeight()
local firstBottom = firstLaid and t2.list.tops[firstLaid] and -(t2.list.tops[firstLaid].y - t2.list.tops[firstLaid].h)
out.list = ("%d rows moved, width set %d times, %s"):format(moved, widths,
	(firstBottom and firstBottom >= view) and "the view laid at once" or ("the first draw laid %s px of a %s px view"):format(tostring(firstBottom), tostring(view)))
out.list_done = t2.list.laid == #many

want("a wait's bar is seen full before it goes", out.end_seen, true)
want("the ended bar goes", out.end_gone, true)
want("the age is never shown beside the bar", out.age_with_bar, false)
want("the age comes back once the bar has gone", out.age_after, true)
want("a place left mid-wait takes its bar, never shown full", out.left_mid_wait, "bar, then no bar")
want("a long list laid over frames", out.list, "0 rows moved, width set 1 times, the view laid at once")
want("the long list is laid to its end", out.list_done, true)
