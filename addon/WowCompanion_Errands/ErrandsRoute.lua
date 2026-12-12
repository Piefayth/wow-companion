-- dev-load: never (the mounted route owns a tool page, event listeners and a map)
-- The Errands tab (player/research/window-information-design-2026-12-04.md, section 4): a route.
-- Errands are used with the window closed: the arrow carries the stop and its next step. The tab is
-- where a plan is read before setting out and checked off: an itinerary. Its front is the plans
-- (FOLLOWING, the one the arrow follows; WAITING, the other plans; STANDING, errands with no plan),
-- each saying its stops done of all and where the next one is; Guide me follows the next stop. A plan is its
-- stops down a vine, a joint and a number at each (ticked when done, the stop headed to lit), its
-- steps under each (a tick when done, an open ring while not), always open; beside them the route:
-- the stops on the chosen stop's map, a joint at each, the legs between them, the player's arrow. Every
-- errand is a state row (Style.StateRow) saying WC.Errands.State, the one state every view says: its
-- name and progress, its state's words in their tone and its distance, in fixed columns. An errand is
-- always a stop and never dim, done or waiting too (the player, 2026-12-09: "you always want to be able
-- to select it to manage it"): only its verb greys (cross, the press, with its one word why not), while
-- square (Guide me, WC.Errands.Aim) and its menu stay live. Selecting an errand is what reads the
-- house for it (WC.Errands.Select). Places on the tab's stack (WC.ToolPage): the trail says where and
-- circle says where it goes.
-- The route's map uses Core's WC.MapView (via the mapArt capability).
-- Tested by `python -I tools/guard.py tools/test_errands_route.py`.
local E = WC.Errands
local S = WC.Style
local tool
local SPINE = 34 -- the rows' indent: room for the vine and its joints

-- an errand's distance, wherever it is said (its row's fixed column, a stop's label, the panel's Away
-- line, laid whether it is known yet or not: it came with the first measure and moved what was under
-- it, 2026-12-09): its yards; "…" until it is first measured; blank where it cannot be (no place,
-- another continent, an instance). Every view of an errand says it so (E.Away), the panel's too.
function E.Away(e)
	if not E.Where(e) then return "" end
	if WC.Aim and WC.Aim.Arrived("errands", e.id) then return "Arrived" end
	local m = E.Measured(e.id)
	if not m then return "…" end
	return m.yards and S.Yards(m.yards) or ""
end
local away = E.Away
-- Solved steps carry the solver's destination identity. An unresolved
-- request names its source. Anonymous pins belong to their own step.
local function placeKey(e, w)
	if w and w.stop then return w.stop end
	local p = e.place or {}
	if not w then return "step:" .. e.id end
	if w.surfaces or w.z or w.p or not (w.map and w.x and w.y) then return w.key or "step:" .. e.id end
	local owner = p.npc and "npc:" .. p.npc or p.object and "object:" .. p.object
		or p.sells and "sells:" .. p.sells or p.nearest
	if not owner then return w.key or "step:" .. e.id end
	return table.concat({owner, p.line or "", w.service or p.service or "", w.npc or "", w.object or "",
		w.map, ("%.17g"):format(w.x), ("%.17g"):format(w.y)}, ":")
end
-- a plan's stops: { { n, key, name, steps = { e, ... }, done (every step done), where } } in step order
-- (E.Stops, the panel's pages' too)
function E.Stops(plan)
	local stops = {}
	for _, e in ipairs(E.Plan(plan)) do
		local w = E.Where(e)
		local key = placeKey(e, w)
		local last = stops[#stops]
		if not (last and last.key == key) then
			last = { n = #stops + 1, key = key, name = w and w.name or e.text, where = w, steps = {}, done = true }
			stops[#stops + 1] = last
		end
		last.steps[#last.steps + 1] = e
		if not e.doneAt then last.done, last.open = false, last.open or e end
	end
	return stops
end
local stopsOf = E.Stops
-- the stop headed to: the one holding the plan's current step, else its first not done
function E.HeadedTo(stops, plan)
	local cur = plan and (E.CurrentStep(plan, true) or E.CurrentStep(plan))
	if cur then
		for _, s in ipairs(stops) do
			for _, e in ipairs(s.steps) do if e == cur then return s end end
		end
	end
	for _, s in ipairs(stops) do if not s.done then return s end end
end
local headedTo = E.HeadedTo
-- A plan is not an errand: only an individual row offers removal. The tracker is the page's (its
-- header button with the mouse, the page's verbs; in the controller's menu of every row).
local function trackerVerb()
	local hidden = E.TrackerHidden()
	return { label = hidden and "Show tracker" or "Hide tracker", run = function() E.SetTracker(hidden) end }
end
local function menu(e)
	if e and not e.doneAt then
		return { { "Remove errand", function()
			if E.Get(e.id) == e and not e.doneAt then E.Remove(e.id) end
		end, hold = WC.HOLD } }
	end
end

-- a step's words: the errand's own text (an agent's words, never an ID of ours)
local function stepName(e)
	return ((e.text or "A step"):gsub("(%d+) ([hms])%f[%A]", "%1%2"))
end

local function selectErrand(row) E.Select(row and row.e) end

-- An errand's row, one shape wherever it stands (a plan's step, a standing errand: the player,
-- 2026-12-09, "standing errands aren't laid out the same as the other errands"): a thing, always a
-- stop, unboxed, a tick when done and an open ring while not, both in the joints' bronze, its state as
-- WC.Errands.State says it (distance: its fixed column's words). Cross is its verb, greyed with its word
-- when it cannot act; square guides there.
-- key: "step:" on a plan's page, "errand:" a standing errand on the front. E.Row: every view that lists
-- an errand as the Errands tab does draws this row (the agent's panel, WC.Pages' errand pages), its
-- address (to) where a view opens an errand's own page.
local function errandRow(e, distance, key)
	local row = WC.Row.Thing { key = key .. e.id, name = stepName(e), e = e, select = selectErrand, menu = menu(e),
		icon = { atlas = e.doneAt and "common-icon-checkmark" or "talents-node-circle-gray", size = 14,
		tint = e.doneAt and S.BRONZE_LIT or { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.6 } } }
	local st = E.State(e)
	row.widget = { type = "state", words = st.words, tone = st.tone, count = st.count, away = distance }
	if st.press or st.cant or st.wait then
		row.action = setmetatable({ wait = st.wait, cant = st.cant, words = st.press and st.press.words or st.verb }, { __index = st.press or {} })
	end
	row.spot = E.Where(e)
	if not e.doneAt and row.spot then row.secondary = { words = "Guide me", fn = function() E.Aim(e) end } end
	return row
end
-- PanelBuild and the address providers still consume the public address field.
function E.Row(e, distance, key)
	local row = errandRow(e, distance, key)
	local icon = row.icon
	row.icon, row.atlas, row.iconSize, row.tint = icon.atlas, true, icon.size, icon.tint
	row.state, row.widget = row.widget, nil
	row.to = "errand:" .. e.id
	return row
end
-- Beside an errand or a plan, one panel (its route's map over it): the place (a stop's name, a standing
-- errand's place) as its title, then the errand's state in its tone, and one label and value a fact in
-- the same order every time, each laid whether its value is known yet or not (the player, 2026-12-09:
-- the panels "misalign when the data differs"): Progress, Away, To do (a stop's steps left), then its
-- order's terms (WC.Errands.State's facts, which differ by kind), the note.
-- e: the errand (nil: a plan's next stop alone); place: its name; first: the stop's first step (its
-- distance); open: the stop's steps not done (nil: no stop)
local function panelLines(e, place, first, open)
	local lines = { { text = place or "No place", kind = "title" } }
	local st = e and E.State(e)
	local quest = e and e.done and e.done.quest
	if quest and not e.doneAt and quest.state == "turnedin" and WC.QuestState(quest.id) == "complete" then
		lines[#lines + 1] = { text = "Objectives complete. Turn in the quest." }
	end
	if st then
		lines[#lines + 1] = { text = S.StateRow.Coloured(st.words, st.tone), wrap = false }
		lines[#lines + 1] = { text = "Progress", value = st.count or "" }
	end
	lines[#lines + 1] = { text = "Away", value = first and away(first) or "" }
	if open then lines[#lines + 1] = open == 0 and { text = "Done" } or { text = "To do", value = tostring(open) } end
	-- its order's terms after the facts every errand has, so those stand still from one errand to the next
	for _, f in ipairs(st and st.facts or {}) do lines[#lines + 1] = { text = f.text, value = f.value } end
	if e and e.note then lines[#lines + 1] = { text = e.note, wrap = true } end
	return lines
end
local function openSteps(s)
	local open = 0
	for _, e in ipairs(s.steps) do if not e.doneAt then open = open + 1 end end
	return open
end

-- A stop's joint, on the vine and on the route alike: Style.lua's (S.Joint), the stop headed to lit
local JOINT = S.JOINT
-- lit: the stop headed to (on the vine); chosen: the cursor's stop on the route's map, lit whatever
-- its state (a done stop under the cursor shows its number lit, never only its tick)
local function setJoint(j, parent, x, y, s, lit, size, chosen)
	j:Set(parent, x, y, s.n, chosen and "next" or s.done and "done" or lit and "next" or nil, size)
end

-- The route beside a plan: Core's WC.MapView, a joint at each stop, legs between them, player arrow.
local route = {}
local function routeFrame()
	if route.frame then return route.frame end
	local frame = WC.ChildFrame("Frame", tool.detail, true)
	frame:SetPoint("TOPLEFT")
	frame:SetPoint("TOPRIGHT")
	route.view = WC.MapView(frame)
	route.view.frame:SetPoint("TOPLEFT")
	route.view.frame:SetPoint("TOPRIGHT")
	route.empty = S.Font(frame, S.FONT.row)
	route.empty:SetPoint("CENTER")
	route.empty:SetText("No map position")
	route.frame = frame
	return frame
end
-- A return to the same map after a crossing starts another stage.
local function drawRoute(stops, chosen)
	local frame = routeFrame()
	local map = chosen and chosen.where and chosen.where.map
	local height = math.max(1, math.floor(tool.body:GetHeight() * 0.44))
	frame:SetHeight(height)
	frame:Show()
	route.empty:SetShown(not map)
	tool.linesTop = -(height + 12)
	if not map then return route.view:Hide() end
	local pts, selected = {}, false
	for _, s in ipairs(stops) do
		local p = s.where
		if p and p.map == map then
			selected = selected or s == chosen
			pts[#pts + 1] = { n = s.n, x = p.x, y = p.y, done = s.done, chosen = s == chosen, key = s.key }
		elseif p then
			if selected then break end
			pts = {}
		end
	end
	route.view:Draw({ map = map, stops = pts }, tool.detailWidth, height)
end
local function stopsDone(stops)
	local done = 0
	for _, s in ipairs(stops) do if s.done then done = done + 1 end end
	return ("%d of %d stops"):format(done, #stops)
end

-- A plan --------------------------------------------------------------------------------------------
local spine = { joints = {}, runs = {} }
local function planPlace(plan)
	local place = { id = "plan:" .. plan, title = plan, planName = plan, indent = SPINE, empty = "All done" }
	-- going in: the controller's cursor on the step headed to (done steps are stops too)
	function place.cursor()
		local cur = E.CurrentStep(plan, true) or E.CurrentStep(plan)
		return cur and "step:" .. cur.id or nil
	end
	function place.verbs() return { trackerVerb() } end
	function place.head() return stopsDone(stopsOf(plan)) end
	function place.items()
		local stops = stopsOf(plan)
		local to = headedTo(stops, plan)
		local out = {}
		for _, s in ipairs(stops) do
			for i, e in ipairs(s.steps) do
				local row = errandRow(e, "", "step:")
				row.stop = s
				if i == 1 then
					-- the stop: in the title face, larger than its steps, its distance at its line's end
					-- (its first step's: they stand at one place); its steps' rows leave theirs blank
					row.label = { text = s.name or "A stop", right = away(s.open or s.steps[1]), big = true }
				end
				out[#out + 1] = row
			end
		end
		place.stops, place.to = stops, to
		return out
	end
	-- the vine down the rows: a joint at each stop's label, the vine running between them
	function place.decorate(t)
		local content = t.page.content
		local list = t.list
		local at = {}
		for i, it in ipairs(t.items) do
			local lt = list.labelTops[i]
			if lt and it.stop then at[#at + 1] = { y = lt.y - lt.h + 14, s = it.stop } end -- the stop name's middle
		end
		local x = 16
		for k, a in ipairs(at) do
			spine.joints[k] = spine.joints[k] or S.Joint(content)
			setJoint(spine.joints[k], content, x, a.y, a.s, a.s == place.to)
			-- the vine from under this joint to the next one's; from the last, down past its last step
			local nxt = at[k + 1]
			local last = list.tops[#t.items]
			local foot = nxt and (nxt.y + JOINT / 2 + 1) or (last and (last.y - last.h) or a.y - JOINT)
			local run = spine.runs[k]
			if not run then
				-- 2 px in the joints' bronze: wire has weight, never a hairline (visual critique r3)
				run = content:CreateTexture(nil, "ARTWORK")
				run:SetWidth(2)
				run:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 1)
				spine.runs[k] = run
			end
			run:ClearAllPoints()
			run:SetPoint("TOP", content, "TOPLEFT", x, a.y - JOINT / 2 - 1)
			run:SetPoint("BOTTOM", content, "TOPLEFT", x, math.min(foot, a.y - JOINT / 2 - 8))
			run:Show()
		end
		for k = #at + 1, #spine.joints do spine.joints[k]:Hide() end
		for k = #at + 1, #spine.runs do spine.runs[k]:Hide() end
	end
	function place.undecorate()
		for _, j in ipairs(spine.joints) do j:Hide() end
		for _, r in ipairs(spine.runs) do r:Hide() end
		if route.frame then route.frame:Hide() end
	end
	function place.panel(t, item)
		local stops = place.stops or stopsOf(plan)
		local s = item and item.stop or place.to
		drawRoute(stops, s)
		selectErrand(item)
		t:Lines(panelLines(item and item.e, s and (s.name or "A stop"), s and (s.open or s.steps[1]), s and openSteps(s)))
	end
	return place
end

-- The plans: rows across the page, each its stops done of all and where the next is; what the row is
-- written under the rows ------------------------------------------------------------------------------
local front = { id = "plans", title = "Plans", empty = "No plans",
	icon = function() return "Waypoint-MapPin-Untracked", true end }
function front.verbs() return { trackerVerb() } end
-- the plans in the errands' order (E.Plans)
function E.Plans()
	local order, seen = {}, {}
	for _, e in ipairs(E.List()) do
		if e.plan and not seen[e.plan] then
			seen[e.plan] = true
			order[#order + 1] = e.plan
		end
	end
	return order
end

function front.items()
	local out = {}
	local fol = E.Following()
	local first = { following = true, waiting = true, standing = true }
	-- a plan: a slab (Style.lua's), its route small along its foot and what comes next
	local function planRow(plan)
		local stops = stopsOf(plan)
		local to = headedTo(stops, plan)
		local states, done = {}, 0
		for i, s in ipairs(stops) do
			states[i] = s.done and "done" or s == to and "next" or false
			if s.done then done = done + 1 end
		end
		return WC.Row.Thing { key = "plan:" .. plan, name = plan, right = ("%d of %d"):format(done, #stops), plan = plan,
			widget = { type = "slab", stops = states, next = to and (to.name or "A stop") or "Done", away = to and away(to.open) or "" },
			dest = { place = planPlace(plan) }, secondary = E.CurrentStep(plan, true) and { words = "Guide me", fn = function()
				local e = E.CurrentStep(plan, true)
				if e then E.Aim(e) end
			end } or nil }
	end
	for _, plan in ipairs(E.Plans()) do
		local row = planRow(plan)
		if plan == fol then
			row.label = "FOLLOWING"
			table.insert(out, 1, row)
		else
			if first.waiting then row.label, first.waiting = "WAITING", false end
			out[#out + 1] = row
		end
	end
	-- WAITING's label belongs to the first waiting plan, under the one followed
	for _, e in ipairs(E.List()) do
		if not e.plan then
			local row = errandRow(e, away(e), "errand:")
			if first.standing then row.label, first.standing = "STANDING", false end
			out[#out + 1] = row
		end
	end
	return out
end
-- beside the plans: the route of the plan under the cursor on its next stop's map, and that stop;
-- a standing errand, where it is; no plans, the map of where the player stands
function front.panel(t, item)
	selectErrand(item)
	if item and item.plan then
		local stops = stopsOf(item.plan)
		local to = headedTo(stops, item.plan)
		drawRoute(stops, to)
		return t:Lines(to and panelLines(nil, to.name or "A stop", to.open, openSteps(to)) or {})
	end
	local e = item and item.e
	local w = e and E.Where(e)
	local map = w and w.map or not e and C_Map.GetBestMapForUnit("player")
	drawRoute(w and { { where = w, n = 1, done = e.doneAt ~= nil } } or {}, { where = { map = map } })
	t:Lines(e and panelLines(e, w and w.name, e) or {})
end

WC.Companion.AddTab("Errands", function(p)
	-- the errands changed or were measured again, the house read: the place shown drawn again (the house
	-- and the mailbox opening and closing change which steps can be pressed; the player's listings come
	-- and a cancel goes out and is answered; an item's key come, "Loading")
	tool = WC.ToolPage(p, front, "Errands", { "INPUT_MODE", "ERRANDS_CHANGED", "ERRANDS_MEASURED", "AH_BUY", "AH_LOOK", "AH_CANCEL", "AUCTION_POST", "AUCTION_POST_ENDED", "MAIL_TAKE", "MAIL_SEND", "MAIL_COMMAND" },
		{ "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "OWNED_AUCTIONS_UPDATED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
			"ITEM_KEY_ITEM_INFO_RECEIVED", "MAIL_INBOX_UPDATE", "MAIL_SEND_INFO_UPDATE", "CURSOR_CHANGED" })
	routeFrame()
	route.frame:Hide()
	if WC.Companion.Opens then
		WC.Companion.Opens("errands", function(parsed, came)
			local kind = type(parsed) == "table" and parsed.kind or nil
			local arg = type(parsed) == "table" and parsed.arg or parsed
			if kind == "plan" and type(arg) == "string" and arg ~= "" then
				tool:Linked(came, planPlace(arg))
			elseif kind == "errand" and tonumber(arg) then
				local e = E.Get(tonumber(arg))
				if e and e.plan then
					tool:Linked(came, planPlace(e.plan))
					tool.chosen = "step:" .. e.id
				else
					tool:Linked(came)
					tool.chosen = "errand:" .. tostring(arg)
				end
				tool:Draw()
			else
				tool:Linked(came)
			end
			WC.Companion.ShowTab("Errands")
		end)
	end
end, { combat = true })
