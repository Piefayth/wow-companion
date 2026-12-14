-- Rows describe input independently of their paint. A thing remains selectable while
-- its primary action waits. Only the action carries the terms of that refusal.
WC.Row = WC.Row or {}
local R = WC.Row
for _, kind in ipairs({ "Door", "Thing", "Field", "Command", "Fact", "Block" }) do
	local tag = kind:lower()
	R[kind] = function(spec)
		local row = {}
		for k, v in pairs(spec) do row[k] = v end
		row.kind = tag
		return row
	end
end

function R.Place(place)
	if place then return { place = place } end
end

function R.To(address)
	if address then return { to = address } end
end

function R.Address(row)
	local d = row and row.dest
	return d and (d.to or WC.Pages.FromPlace(d.place))
end

function R.Kind(row, here)
	if row.heading or row.note then return "block" end
	local dest = row.dest
	local place = dest and dest.place
	if here and place and place.id == here then return "fact" end
	return row.kind or place and place.record and "thing" or dest and "door" or "fact"
end

function R.Fight(action)
	return action and WC.InCombat() and (action.noCombat or action.secure or action.macro) and "Fight" or nil
end

function R.Cant(row)
	local a = row.action
	if a and a.cant then return a.cant end
	local widget = row.kind == "field" and row.widget and row.widget.type
	if (widget == "field" or widget == "search" or widget == "area") and WC.InCombat() then return "Fight" end
	return R.Fight(a)
end

function R.Action(row)
	local a = row.action
	if a and not a.wait and not R.Cant(row) then return a end
end

-- Capture the values the player agreed to. Keep revision, expectation and macro
-- separate so neither delimiters nor false/nil can make two offers equivalent.
function R.Terms(it, press, ident)
	return { ident = ident or it.ident, label = press.words, token = it.mouseToken,
		expect = press.expect, macro = press.macro, hold = press.hold, confirm = press.confirm,
		secure = press.secure, noCombat = press.noCombat }
end

function R.Same(a, b)
	return a and b and a.ident == b.ident and a.label == b.label and a.token == b.token
		and a.expect == b.expect and a.macro == b.macro and a.hold == b.hold
		and a.secure == b.secure and a.noCombat == b.noCombat and a.confirm == b.confirm
		and a.confirmed == b.confirmed and a.disabled == b.disabled
end

function R.IsDim(row)
	if row.kind == "thing" then return false end
	return row.disabled or R.Cant(row) ~= nil or (row.kind == "command" and not R.Action(row)) or false
end

function R.IsStop(row)
	return row and row.kind and row.kind ~= "fact" and row.kind ~= "block" and not R.IsDim(row) or false
end

function R.PointerLit(row)
	return row and (row.kind == "door" or row.kind == "command") or false
end

-- Display fields belong to one position in a snapshot. Look up its identity lazily,
-- even when a caller reuses the same source at several positions.
local function displayValue(row, key)
	if key == "ident" then return WC.Style.Ident(row.entries, row.index) end
	local spec = row.source
	if key == "icon" then
		local icon = spec.icon
		if type(icon) == "table" then return icon.file or icon.atlas end
		return icon
	end
	return spec[key]
end
local display = { __index = displayValue }
function R.Display(spec, entries, index, here)
	local row = setmetatable({source = spec, entries = entries, index = index, kind = R.Kind(spec, here)}, display)
	local icon = rawget(spec, "icon")
	if type(icon) == "table" then
		row.icon, row.atlas = icon.file or icon.atlas, icon.atlas ~= nil
		row.iconSize, row.tint, row.iconAlpha = icon.size, icon.tint, icon.alpha
	end
	local w = spec.widget
	if w then
		row.choices = w.choices
		if w.type == "area" then row.area, row.field = true, true
		elseif w.type == "search" then row.field = "search"
		else row[w.type] = w end
	end
	return row
end

-- A list with lazy layout needs writable positions for its displays. A
-- catalogue can prepare that shallow copy under its publication deadline.
local staged = setmetatable({}, { __mode = "k" })
function R.Slots(specs, pace)
	local rows = staged[specs]
	if rows then staged[specs] = nil return rows end
	rows = {}
	for i = 1, #specs do
		rows[i] = specs[i]
		if pace and i % 400 == 0 then pace() end
	end
	if pace then staged[specs] = rows end
	return rows
end

-- Materialize a display list once per published snapshot. Large catalogues prepare
-- it within their existing background budget before publishing the snapshot.
local lists = setmetatable({}, { __mode = "k" })
local function fill(rows, specs, deadline)
	for i = #rows + 1, #specs do
		if deadline and debugprofilestop() >= deadline then return end
		local row = R.Display(specs[i], rows, i)
		rows[i] = row
		if row.kind == "door" and not row.slab then rows.chevrons = true end
		if row.kind == "thing" and (rows.verbRows or 0) < 2 then
			local n = (row.dest and 1 or 0) + (row.action and 1 or 0) + (row.secondary and 1 or 0)
			for _, m in ipairs(row.menu or {}) do if not m.form then n = n + 1 end end
			rows.verbRows = math.max(rows.verbRows or 0, n, row.verbRows or 0)
		end
	end
	return rows
end

function R.Prepare(specs, deadline)
	local rows = lists[specs]
	if not rows then rows = {}; lists[specs] = rows end
	return fill(rows, specs, deadline)
end

-- Ordinary pages can reuse and reorder their input arrays. A prepared catalogue
-- already knows its column geometry when it publishes the complete snapshot.
function R.Displays(specs)
	return lists[specs] or fill({}, specs)
end

-- The controller's cross on a page of rows (a tool page, the agent's panel): one decision for what cross
-- does on the row it acts on and what the legend says for it, and the press it arms, holds and runs.
-- Cross is the row's press (its words; a hold for a press that spends or undoes), else its way in, else
-- why its verb cannot act, greyed. A macro or a secure act is armed on the down edge and run on the up
-- edge through the window's secure cross button (WindowKeys.lua: its macro, or the act inside the
-- player's press), its terms read again there; a hold acts on its release once it has lasted, on the row
-- it began on with the same terms. on: the table the hold and the armed tap are kept on (on.hold,
-- on.armedTap: what its rows draw). host: row() the row cross acts on, active() whether the pad has
-- the page, open(it) -> { words, fn } the row's way in (nil: none), draw() at once, later() after a
-- press has acted, rowOf(ident) the row painted for it.
function WC.RowCross(on, host)
	local S = WC.Style
	local c = {}
	-- what cross does on it: { words, press } | { words, fn } (its way in) | { words, dim, cant } | nil
	function c.Of(it)
		if not it then return nil end
		local press = R.Action(it)
		if press and (press.fn or press.macro) then return { words = press.words, press = press } end
		local h = on.hold
		if it.action and it.action.wait and not it.action.landed and h and h.ident == it.ident and h.done and h.label then return { words = h.label, dim = true } end
		local cant = R.Cant(it)
		-- Never combine a hold action and a tap-to-navigate destination on the same row.
		local open = not (it.action and it.action.hold) and not R.Fight(it.action) and host.open(it)
		if open then return open end
		if cant then return { words = cant, dim = true, cant = true } end
	end
	-- the legend's cross for it, said from the same decision (a hold held its time: Release, lit; let go,
	-- its word again, dim, until the page's answer comes)
	function c.Prompt(it)
		local d = c.Of(it)
		if not (d and d.words) then return nil end
		local press = d.press
		if press then
			local h = on.hold
			local full = press.hold and h and h.ident == it.ident and not h.upAt and S.Held(h, GetTime())
			return { "PAD1", full and S.RELEASE or d.words, press.hold and true or nil, lit = full or nil, rest = full and d.words or nil }
		end
		return { "PAD1", d.words, dim = d.dim, cant = d.cant }
	end
	function c.ShowHold()
		local h = on.hold
		local row = h and host.rowOf(h.ident)
		if row then row:SetHold(h, row.entry.action and row.entry.action.wait, nil) end
	end
	-- the hold let go on it: true when it had lasted there, once (a release with no press, or a second
	-- one, is nothing)
	function c.LetGo(it)
		local h = on.hold
		if not h or h.upAt then return false end
		h.upAt = GetTime()
		local p = it and R.Action(it)
		h.done = p ~= nil and R.Same(h, R.Terms(it, p)) and S.Held(h, h.upAt)
		WC.Send("LEGEND_HOLD", nil)
		c.ShowHold()
		return h.done
	end
	function c.Cancel()
		c.LetGo(nil)
		on.armedTap = nil
	end
	-- the row's act that needs no secure button: a press's own, else its way in
	function c.Plain(it)
		local d = c.Of(it)
		if not d or not R.IsStop(it) then return end
		local press = d.press
		if press then
			if press.secure or press.macro or press.hold or not press.fn then return end
			press.fn(it)
			host.later()
		elseif d.fn then
			d.fn()
		end
	end
	-- the press run at its release: its macro, its secure act inside the player's press, or its own act
	local function release(it, press)
		if press.macro or press.secure then
			if WC.InCombat() or InCombatLockdown() then return nil end
			if press.macro then return { macro = press.macro } end
			if not press.fn then return nil end
			return { label = press.words or "a row's press", press = function()
				press.fn(it)
				host.later()
			end }
		end
		if not press.fn or WC.InCombat() and press.noCombat then return nil end
		press.fn(it)
		host.later()
		return nil
	end
	function c.Down()
		if not host.active() then return c.Cancel() end
		local it = host.row()
		if not R.IsStop(it) then return nil end
		local d = c.Of(it)
		if not d or d.cant or d.dim then return nil end
		local press = d.press
		if press and press.hold then
			if WC.InCombat() and (press.secure or press.macro or press.noCombat) then return nil end
			on.armedTap = nil
			local h = R.Terms(it, press)
			h.at, h.need, h.ready = GetTime(), press.hold, press.ready
			on.hold = h
			WC.Send("LEGEND_HOLD", press.hold)
			c.ShowHold()
			return "armed"
		end
		if press and (press.macro or press.secure) then
			if WC.InCombat() or InCombatLockdown() then return nil end
			c.LetGo(nil)
			on.armedTap = R.Terms(it, press)
			return "armed"
		end
		c.Plain(it)
		return "plain"
	end
	function c.Up()
		if not host.active() then return c.Cancel() end
		-- a hold being held (one let go stays on, upAt, for its row to show its answer: it never takes
		-- the release of a tap after it)
		if on.hold and not on.hold.upAt then
			host.draw()
			local it = host.row()
			local press = it and R.Action(it)
			if not (c.LetGo(it) and press and R.IsStop(it)) then return nil end
			return release(it, press)
		end
		local armed = on.armedTap
		on.armedTap = nil
		if not armed then return nil end
		host.draw()
		local it = host.row()
		local press = it and R.Action(it)
		if not (press and R.IsStop(it) and R.Same(armed, R.Terms(it, press))) then return nil end
		return release(it, press)
	end
	return c
end
-- seconds cross is held for a press that spends or undoes at the house: a buy, an errand's buy, a
-- cancel (the player: the cancel 2026-12-05, every buy 2026-12-06: never a tap)
WC.HOLD = 0.8
