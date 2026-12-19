-- Virtualized scrolling list, state rows, slabs, and row identities on WC.Style.
local Style = WC.Style
local K = WC.Kept("StyleList")

-- A scrolling list's rows, each a name (row.text, up to two lines) over a line of detail (row.detail)
-- or, inline (a page's full-width rows), the detail in a column of its own on the name's line; an icon
-- at the left, a value at the right, a chevron when it opens a place. Rows lie on the page's own stone:
-- a hairline under each; the chosen one lit as the profile asks, "the same structure, only lit": a
-- bronze wash across it, a bronze line at its top and foot, its name in gold, findable at a glance
-- (the visual critique, round 1). A dim row reads as disabled whole-row (the player, 2026-12-06:
-- "dim means can't act now"): its icon desaturated and dimmed, its name, detail, right-hand value,
-- coins and chevron all greyed in WoW's disabled colour (GRAY_FONT_COLOR), its own fill and lines
-- quieter, never a gold or lit look, and inert to the mouse (no hover light, no press); one
-- function (applyRowDim) applies and removes it for every element a row has (a state row, an errand,
-- is never dim: Style.StateRow). A run's label is no
-- band and no stop: its words in small gold capitals
-- on a thin vine across the list, room above it, starting on the rows' icons' line.
-- WC.Style.List(content, onChoose, onOpen, onMenu). A list of any length is whole: list:Lay(entries,
-- y, gap, indent, inline, fill) lays every entry as numbers from y down (each its height from its words
-- at the list's width, list.tops[i] and list.labelTops[i] its row's and its label's { y, h }; indent in
-- from the left: room for a spine; inline: the detail on the name's line, as an entry's own inline
-- does) and returns the y under them; frames are made only for the entries within a view's height of
-- the view, list:View(at, h) (how far down the content is scrolled, the view's height), a pool of rows
-- as many as that holds (the Compendium's lists, UI.slots: a shelf of thousands made a frame a row).
-- fill(row, entry, i) gives a row its content as it is painted: row:SetLines(name, detail),
-- row:SetChosen(on), row:SetDim(on), row:SetHint(on) (a field's words are its hint: nothing typed),
-- row:SetIcon(icon, atlas, size, tint) (tint: { r, g, b, a } the
-- art greyed and coloured, the window's palette over a game's green), row:SetRight(text),
-- row:SetState(state) (a state row, Style.StateRow: an entry's state = { words, tone, count, away }),
-- row:SetChevron(on), row:SetBar(share, colour) a bar behind the row as long as its share of the run
-- (a rung's quantity), row:SetMark(colour) a 2 wide bar down the row's left (bought through, yours),
-- row:SetField(on) a sunk field (a box to type in; on "search": with the magnifier), row:SetArea(on)
-- the field several lines tall (Style.AREA_LINES, its words wrapping), row:SetSlots(slots,
-- chosen) a grid of item slots in place of its words (Style.SlotGrid); row.face for the caller's own
-- marks; row:SetInert(on) a row that does nothing (no light under the pointer, a click ignored);
-- row.noHover, then Style.HoverRefresh(row): a row that responds but takes no hover light (a grid
-- of slots, a field: their own parts light);
-- row:SetHold(hold, wait, landedAt) the hold on it and its answer (Style.Charge);
-- row.entry is passed to callbacks. list.painted[i] and list.paintedLabels[i] are the row
-- and heading currently painted for entry i, with the heading's unshifted anchors.
-- list:RowOf(ident) the painted row of the entry with that identity (Style.Ident: the
-- key, then "key#2"... the same key's next rows). A mouse gesture has one operation: select a thing, open it
-- on double-click, activate a door or command, or open the row menu. Its target and terms
-- must survive from mouse-down to dispatch. An entry's label is a
-- label over it (never a stop, never opened or closed: the player, 2026-12-04, a group is never a row).
local PAD, GAP, INSET = 8, 2, 12 -- the words' inset top and bottom, between the lines, from the left
-- Reserve the full two-line name when the game can deliver it after the row is drawn.
Style.LIST_NAME_H = 2 * (PAD + Style.SIZE.row)
local ICON = 24 -- a row's icon
local CHEVRON = 16
local LABEL_OPEN = 0 -- the room over a label that opens its list: nothing is over it to stand apart from, and
-- it stands level with the top of the panel beside it
local LABEL_ROOM, LABEL_X = 20, 8 -- a label's room above its words (it belongs to the run under it: 20 over, 4 under); its words from the rows' left edge (the icons' line)
local EDGE = 12 -- a row's value from its right edge; a label's own right-hand words too
local RULE_IN = 10 -- a row's hairline in from its container's sides
-- A list's rows may carry columns (the player, 2026-12-11: a compare's rows are its things, one cursor,
-- cross goes in; never a table above a list repeating it): an entry's `cells` (words, one a column)
-- under a label's `cols` (the columns' titles: a title's words, or { text, left = true } for a column
-- of words, which reads from its left; a column of numbers reads from its right), and its `facts`, the
-- same values in words. A run of such rows (from the first with cells, or a label, through the last
-- with cells before the next label) is a grid only while every name in it stands on one line beside
-- the columns: values are then the point and the names short. Each column is its widest title or
-- cell, CELL_GAP apart, ending at the rows' values' edge, the titles over them on the label's line (on
-- a line of their own under the label's words when they do not fit beside them). Where a name would
-- wrap, the run is rows of named things instead: each row's facts on the line under its name (before
-- its own detail), no grid and no titles (the player, 2026-12-11: names wrapping in a narrow table
-- look bad). A cell with no value shows Style.UNKNOWN.
local CELL_GAP = 12
local function faces() return "row", "caption" end
local function fill(owner, layer, sub)
	local t = owner:CreateTexture(nil, layer, nil, sub)
	t:SetColorTexture(1, 1, 1, 1)
	return t
end

local function makeLabel(content)
	local l = WC.ChildFrame("Frame", content, true)
	l:SetHeight(16)
	l.text = l:CreateFontString(nil, "OVERLAY", Style.FONT.caps)
	l.text:SetPoint("LEFT", 0, 0)
	l.text:SetJustifyH("LEFT")
	l.right = l:CreateFontString(nil, "OVERLAY", Style.FONT.caption) -- right-hand words are Small everywhere (money excepted)
	l.right:SetPoint("RIGHT", 0, 0)
	l.right:SetJustifyH("RIGHT")
	l.vine = WC.ChildFrame("Frame", l, true)
	l.vine:SetHeight(16)
	Style.VineLine(l.vine, "Thin", false, true, true)
	return l
end

-- A thing with a state (an errand, the player, 2026-12-09: its distance re-wrapped its name as they
-- walked): a list entry's `state` = { words, tone, count, away } makes its row a state row. Line 1 its
-- name (the row face, up to two lines), a progress column at its right (count, "3/20"; blank when it
-- counts nothing); line 2 one caption line, the state's words at the left in its tone's colour and the
-- distance at the right (away: "1,204 yd", "…" until first measured, blank where none can be). Both
-- columns are fixed widths measured once ("999/999", "99,999 yd"), so the row's height is its name's
-- alone: a state or a distance changing never re-lays the list. A plan's slab keeps its next stop's
-- distance (slab.away) in the same fixed column. Tones: normal (caption parchment), gold (Style.GOLD:
-- what it does now), amber (Style.AMBER: blocked), grey (WoW's disabled colour: waiting on another
-- step, done). A state row is never dim (row:SetDim is the page's: a state row's page never sets it).
Style.StateRow = { TONE = { normal = Style.CAPTION, gold = Style.GOLD, amber = Style.AMBER,
	good = Style.TONE.good, bad = Style.TONE.bad, dim = Style.CAPTION,
	sage = Style.SAGE_TEXT, active = Style.AMBER_TEXT } }
local stateSizes
-- the columns' widths and the caption line's height, measured once
function Style.StateRow.Sizes()
	if stateSizes then return stateSizes end
	K.stateProbe = K.stateProbe or { CreateFrame("Frame") }
	local probe = K.stateProbe
	probe.row = probe.row or probe[1]:CreateFontString(nil, "OVERLAY", Style.FONT.row)
	probe.cap = probe.cap or probe[1]:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
	local row, cap = probe.row, probe.cap
	row:SetText("999/999")
	cap:SetText(Style.YARD_SAMPLE)
	stateSizes = { count = math.ceil(row:GetStringWidth()) + 10, away = math.ceil(cap:GetStringWidth()) + 2,
		line = math.ceil(cap:GetStringHeight()) }
	return stateSizes
end
-- a state's words coloured by its tone (grey: the disabled colour)
function Style.StateRow.Paint(fs, tone, gr, gg, gb)
	local c = Style.StateRow.TONE[tone]
	if c then fs:SetTextColor(c[1], c[2], c[3], c[4] or 1) else fs:SetTextColor(gr, gg, gb, 1) end
end
-- a state's words in its tone, as text (a panel's line, the tracker's)
function Style.StateRow.Coloured(words, tone)
	local c = Style.StateRow.TONE[tone]
	if tone == "normal" or not words or words == "" then return words or "" end
	if not c then return Style.GREY .. words .. "|r" end
	return ("|cff%02x%02x%02x%s|r"):format(math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), words)
end

-- A row as a slab (row:SetSlab, below): a plan on the Errands tab's front. SLAB tall, its name in
-- the title face, its count at the top right, and along its foot its route small: the stops as
-- joints on a bronze wire SLAB_PITCH apart, then what comes next at the right. A route too long for
-- the wire's room keeps the room: its stops draw closer and, under SLAB_BEADS apart, as beads, the
-- stop headed to alone a whole numbered joint.
local SLAB, SLAB_X, SLAB_PITCH, SLAB_BEADS = 76, 16, 44, 30
local SLAB_CLOSE = 7 -- beads at their closest: the least a bead (4) and its gap
Style.SLAB = SLAB

-- inline coin icons in a row's words (Style.Money) dimmed to the disabled colour's strength;
-- restored verbatim when the row is no longer dim
local function dimCoins(text, gr, gg, gb)
	if not text or not text:find("|TInterface\\MoneyFrame\\UI-", 1, true) then return text end
	local r, g, b = math.floor(gr * 255 + 0.5), math.floor(gg * 255 + 0.5), math.floor(gb * 255 + 0.5)
	return (text:gsub("(|TInterface\\MoneyFrame\\UI%-%a+Icon:%d+:%d+:%-?%d+:%-?%d+)|t",
		("%%1:64:64:0:64:0:64:%d:%d:%d|t"):format(r, g, b)))
end
local RULE_ALPHA, RULE_DIM_ALPHA = 0.14, 0.08
local BAR_ALPHA, BAR_DIM_ALPHA = 0.28, 0.12
local function paintWires(art, dim)
	local r, g, b = unpack(Style.BRONZE)
	if dim then r, g, b = Style.DisabledColor() end
	for k = 1, art.wires.used or 0 do art.wires[k]:SetVertexColor(r, g, b, dim and Style.DIM_ALPHA or 0.9) end
end
-- One function applying and removing the whole-row disabled state across every element a Style.List
-- row holds: icon (and its rim/line), name, detail, right-hand value, inline coins, money/number
-- fields, slots, search field, slab, chevron, lamp, hairline, band, bar, mark, and mouse inertness.
local function applyRowDim(row)
	local dim = row.dim and true or false
	local gr, gg, gb = Style.DisabledColor()
	local on = not dim and row.chosen
	local held = not dim and row.held or nil
	local away = held == "spent" or held == "waiting" -- the press sent: the lamp off, the name quiet
	Style.Inert(row, row.wantInert or dim)
	-- a field under the cursor is lit by its own rim (Style.Field), its word bright; a row by the lamp
	local cells = row.number and row.number:IsShown() or row.money and row.money:IsShown() or row.slots and row.slots:IsShown()
	row.lamp:SetShown(on and not row.isField and not cells and not away)
	row.lamp:Wash(held ~= "full")
	-- row fill and lines: hairline, alternating band, share bar, left mark
	if dim then
		row.rule:SetVertexColor(gr, gg, gb, RULE_DIM_ALPHA)
		row.band:SetAlpha(Style.DIM_ALPHA)
		if row.barShare then row.bar:SetVertexColor(gr, gg, gb, BAR_DIM_ALPHA) end
		if row.markColour then row.mark:SetVertexColor(gr, gg, gb, Style.DIM_ALPHA) end
	else
		row.rule:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], RULE_ALPHA)
		row.band:SetAlpha(1)
		if row.barShare then
			local c = row.barColour or Style.VOLUME
			row.bar:SetVertexColor(c[1], c[2], c[3], BAR_ALPHA)
		end
		if row.markColour then
			local c = row.markColour
			row.mark:SetVertexColor(c[1], c[2], c[3], 1)
		end
	end
	-- icon: desaturated and dimmed (with its line or bark rim)
	Style.IconDim(row.icon, dim, row.iconTint)
	-- name, detail, right-hand value, and inline coin icons
	if dim then
		local tName = dimCoins(row.rawName or row.text:GetText() or "", gr, gg, gb)
		local tDetail = dimCoins(row.rawDetail or row.detail:GetText() or "", gr, gg, gb)
		local tRight = dimCoins(row.rawRight or row.right:GetText() or "", gr, gg, gb)
		if tName ~= row.rawName then row.text:SetText(tName) row.coinsDimmed = true end
		if tDetail ~= row.rawDetail then row.detail:SetText(tDetail) row.coinsDimmed = true end
		if tRight ~= row.rawRight then row.right:SetText(tRight) row.coinsDimmed = true end
		row.text:SetTextColor(gr, gg, gb, 1)
		row.detail:SetTextColor(gr, gg, gb, 0.8)
		row.right:SetTextColor(gr, gg, gb, 1)
		row.right:SetAlpha(1)
	else
		if row.coinsDimmed then
			row.coinsDimmed = nil
			if row.rawName ~= nil then row.text:SetText(row.rawName) end
			if row.rawDetail ~= nil then row.detail:SetText(row.rawDetail) end
			if row.rawRight ~= nil then row.right:SetText(row.rawRight) end
		end
		local hasBody = row.body and row.body:IsShown()
		local c = row.isField and ((row.hint and not on) and Style.FIELD_HINT or Style.PARCHMENT)
			or (row.slab and not on) and Style.NAME
			or on and Style.GOLD
			or hasBody and Style.LABEL
			or Style.PARCHMENT
		if held == "full" or held == "landed" then c = Style.CHARGE_WHITE end
		row.text:SetTextColor(c[1], c[2], c[3], away and 0.55 or 1)
		row.detail:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
		row.right:SetTextColor(Style.PARCHMENT[1], Style.PARCHMENT[2], Style.PARCHMENT[3], away and 0.55 or 1)
	end
	-- a state row's columns (Style.StateRow): its count in parchment, its words in their tone, its distance
	if row.state and row.stateWords then
		if dim then
			for _, fs in ipairs({ row.count, row.stateWords, row.distance }) do fs:SetTextColor(gr, gg, gb, 1) end
		else
			row.count:SetTextColor(Style.PARCHMENT[1], Style.PARCHMENT[2], Style.PARCHMENT[3], away and 0.55 or 1)
			Style.StateRow.Paint(row.stateWords, row.state.tone, gr, gg, gb)
			row.distance:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
		end
	end
	if row.spine and not dim then
		local sp = row.spine
		local active = sp.state == "running" or sp.state == "active" or sp.state == "next"
		local hasBody = row.body and row.body:IsShown()
		local tc = (on or active) and Style.GOLD or sp.quality or (hasBody and Style.LABEL) or Style.PARCHMENT
		row.text:SetTextColor(tc[1], tc[2], tc[3], 1)
		local rt = sp.rightTone
		local rc = (rt == "sage" or rt == "good") and Style.SAGE_TEXT
			or (rt == "gold" or rt == "active" or active) and Style.BRONZE_LIT
			or (rt == "bad") and Style.TONE.bad
			or Style.CAPTION
		row.right:SetTextColor(rc[1], rc[2], rc[3], rc[4] or 1)
	end
	if row.body and row.body:IsShown() then
		if dim then
			row.body:SetTextColor(gr, gg, gb, 0.8)
		else
			local quiet = (row.state and row.state.tone == "dim") or (row.spine and row.spine.state == "queued")
			local a = quiet and 0.74 or 0.88
			row.body:SetTextColor(0.92, 0.90, 0.86, a)
		end
	end
	-- chevron
	if dim then
		row.chevron:SetDesaturated(true)
		row.chevron:SetVertexColor(gr, gg, gb, Style.DIM_ALPHA)
	else
		row.chevron:SetDesaturated(false)
		row.chevron:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 1)
	end
	-- field (text / search box)
	if row.field then
		row.field:Lit(on and row.isField)
		row.field:SetDim(dim)
	end
	-- number field
	if row.number then
		Style.Inert(row.number, dim or not (row.number.onClick or row.number.onWheel))
		if dim then
			row.number:SetStepped(false, true)
			row.number.n:SetTextColor(gr, gg, gb, 1)
			row.number.back:SetAlpha(0.5)
			for _, t in ipairs(row.number.rimArt) do
				t:SetDesaturated(true)
				t:SetVertexColor(gr, gg, gb, Style.DIM_ALPHA)
			end
		else
			row.number.back:SetAlpha(1)
			for _, t in ipairs(row.number.rimArt) do t:SetDesaturated(false) end
			row.number:SetStepped(on and row.number:IsShown(), true)
		end
	end
	-- money field (numbers, coin icons, cell fill and rim)
	if row.money then
		for i, cell in ipairs(row.money.cells) do
			Style.Inert(cell, dim or not (row.money.onCell or row.money.onWheel))
			if dim then
				cell:SetStepped(false, false)
				cell.n:SetTextColor(gr, gg, gb, 1)
				cell.back:SetAlpha(0.5)
				if cell.icon then
					cell.icon:SetDesaturated(true)
					cell.icon:SetVertexColor(gr, gg, gb, Style.DIM_ALPHA)
				end
				for _, t in ipairs(cell.rimArt) do
					t:SetDesaturated(true)
					t:SetVertexColor(gr, gg, gb, Style.DIM_ALPHA)
				end
			else
				cell.back:SetAlpha(1)
				if cell.icon then
					cell.icon:SetDesaturated(false)
					cell.icon:SetVertexColor(1, 1, 1, 1)
				end
				for _, t in ipairs(cell.rimArt) do t:SetDesaturated(false) end
				cell:SetStepped(i == row.moneyActive, false)
			end
		end
	end
	-- slot grid
	if row.slots then
		row.slots:SetAlpha(dim and Style.DIM_ALPHA or 1)
		row.slots:Paint(dim)
	end
	-- slab (stone fill, border sides, next text, route wires)
	if row.slab and row.slabArt then
		local art = row.slabArt
		if dim then
			art.stone:SetVertexColor(0.5, 0.5, 0.5)
			art.next:SetTextColor(gr, gg, gb, 0.8)
			art.away:SetTextColor(gr, gg, gb, 0.8)
			for _, t in ipairs(art.sides) do t:SetVertexColor(gr, gg, gb, 0.3) end
		else
			art.stone:SetVertexColor(0.9, 0.9, 0.9)
			art.next:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
			art.away:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
			for _, t in ipairs(art.sides) do t:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], on and 1 or 0.55) end
		end
		paintWires(art, dim)
	end
end

-- A row's identity in its list (Style.Ident): its key the first time the key comes, then key.."#2",
-- key.."#3"... A key says what a row shows, and one thing stands in two places of a list (an item a
-- creature drops and is skinned for: both rows lit, the player's screenshot of 2026-12-10), so the
-- cursor, the lamp, a hold, a click and a level's kept cursor match the identity, never the key. The
-- first is the key itself: a cursor asked by key (place.cursor, a link) lands on the thing's first
-- row, and a row keeps its identity through a redraw while the rows above it do. An entry with no
-- key has none (a fact, never a stop). Identities belong to positions in a published list.
-- Compute only through the furthest request, even when a row occurs in several lists.
local identified = setmetatable({}, { __mode = "k" })
local function identities(entries, i, want)
	local s = identified[entries]
	if not (s and s.n == #entries) then
		s = { n = #entries, upto = 0, count = {}, taken = {} }
		identified[entries] = s
	end
	local count, taken = s.count, s.taken
	if taken[want] then return s end
	for j = s.upto + 1, math.min(i, s.n) do
		s.upto = j
		local key = entries[j].key
		if key ~= nil then
			local c = (count[key] or 0) + 1
			local ident = c == 1 and key or (key .. "#" .. c)
			while taken[ident] do
				c = c + 1
				ident = key .. "#" .. c
			end
			count[key], taken[ident], s[j] = c, j, ident
			if ident == want then break end
		end
	end
	return s
end
function Style.Ident(entries, i)
	return identities(entries, i)[i]
end

function Style.List(content, onChoose, onOpen, onMenu)
	local list = { rows = {}, painted = {}, paintedLabels = {}, pool = {}, tops = {}, labelTops = {}, runs = {} }
	-- One cursor (the Counter tab's critique, 2026-12-04: a cancel then a cross cancelled another
	-- auction): what is chosen survives by position. list:Pick(entries, ident, usable) -> the index of
	-- the entry whose identity is ident while usable(i) holds (usable nil: every row), else the nearest
	-- usable row to its position (or the chosen one's last position when it left), nil when no
	-- row is usable. The page is one stop for Blizzard's pointer (the tool page holds it there), so
	-- the row lit is the only cursor and every press reads it.
	-- list:Keep(entries, ident, usable) -> the index of the entry whose identity is ident while
	-- usable(i) holds, else nil: the mouse's selection, which is the thing clicked or nothing, never
	-- passed on.
	-- Identity and reverse lookup grow together during sliced layout. Even a jump
	-- to the end of a laid catalogue needs no search through its rows.
	-- list:Reset() forgets the position: a new place starts at its first usable row.
	function list:Find(entries, ident)
		if ident ~= nil then return identities(entries, #entries, ident).taken[ident] end
	end
	function list:Pick(entries, ident, usable)
		local n = #entries
		if n == 0 then return nil end
		local function ok(i) return i >= 1 and i <= n and (not usable or usable(i)) end
		local function nearest(from)
			from = math.max(1, math.min(n, from))
			if ok(from) then return from end
			for d = 1, n do
				if ok(from + d) then return from + d end
				if ok(from - d) then return from - d end
			end
		end
		local at = ident ~= nil and self:Find(entries, ident)
		if at then
			at = ok(at) and at or nearest(at)
		else
			at = nearest(self.pickAt or 1)
		end
		if at then self.pickAt = at end
		return at
	end
	function list:Keep(entries, ident, usable)
		local at = ident ~= nil and self:Find(entries, ident)
		if not at or (usable and not usable(at)) then return nil end
		self.pickAt = at
		return at
	end
	function list:Reset()
		self.pickAt = nil
	end
	-- the probes: a row's words measured at a width with no row made for them (one font string a
	-- face, shown at no alpha: a hidden one's wrapped height is not one to trust)
	local probe = {}
	for _, face in ipairs({ "row", "caption", "caps" }) do
		local fs = content:CreateFontString(nil, "OVERLAY", Style.FONT[face])
		fs:SetAlpha(0)
		fs:SetPoint("TOPLEFT")
		probe[face] = fs
	end
	local probeBody = content:CreateFontString(nil, "OVERLAY", Style.FONT.body)
	probeBody:SetAlpha(0)
	probeBody:SetPoint("TOPLEFT")
	if probeBody.SetSpacing then probeBody:SetSpacing(Style.LINE_SPACING) end
	probe.body = probeBody
	local function high(face, text, w, lines)
		local fs = probe[face]
		fs:SetMaxLines(lines)
		fs:SetWidth(w)
		fs:SetText(text)
		return fs:GetStringHeight()
	end
	local function wide(face, text)
		local fs = probe[face]
		fs:SetMaxLines(1)
		fs:SetWidth(0)
		fs:SetText(text)
		return fs:GetStringWidth()
	end
	list.wide = wide
	-- a row made for the pool (the rows in view take one each)
	local function makeRow()
		-- the cursor is told once, at the paint that made it
		local row = WC.ChildFrame("Button", content, true)
		row.face = WC.ChildFrame("Frame", row, true)
		list.added = true
		-- the hairline under it, inside its container (none under a run's last row: Lay); chosen,
		-- the lamp
		row.rule = Style.Hairline(row, "BACKGROUND", 3)
		row.rule:SetPoint("BOTTOMLEFT", RULE_IN, 0)
		row.rule:SetPoint("BOTTOMRIGHT", -RULE_IN, 0)
		row.rule:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], 0.14)
		row.lamp = Style.Lamp(row)
		row.band = Style.Band(row)
		row.band:SetPoint("TOPLEFT", 1, 0) -- inside its container's side lines
		row.band:SetPoint("BOTTOMRIGHT", -1, 0)
		-- a bar behind the row (a rung's quantity) and a mark down its left (bought through, yours)
		row.bar = fill(row, "BACKGROUND", 3)
		row.bar:SetPoint("TOPRIGHT", 0, -4)
		row.bar:SetPoint("BOTTOMRIGHT", 0, 4)
		row.bar:Hide()
		row.mark = fill(row, "ARTWORK")
		row.mark:SetPoint("TOPLEFT")
		row.mark:SetPoint("BOTTOMLEFT")
		row.mark:SetWidth(2)
		row.mark:Hide()
		-- the words over the row's art
		row.face:SetAllPoints()
		row.face:SetFrameLevel(row:GetFrameLevel() + 3)
		row.text = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
		row.text:SetJustifyH("LEFT")
		row.text:SetMaxLines(2)
		-- its width set by Lay: a width from two anchors is resolved only at
		-- the next layout, so a height measured at once wrapped at the old one
		row.text:SetPoint("TOPLEFT", INSET, -PAD + Style.Line(Style.SIZE.row))
		row.detail = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
		row.detail:SetJustifyH("LEFT")
		row.detail:SetMaxLines(2)
		row.right = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
		row.right:SetJustifyH("RIGHT")
		row.chevron = row.face:CreateTexture(nil, "OVERLAY")
		row.chevron:SetSize(CHEVRON, CHEVRON)
		row.chevron:SetPoint("RIGHT", -8, 0)
		row.chevron:SetAtlas("uitools-icon-chevron-right")
		row.chevron:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3])
		row.chevron:Hide()
		function row:SetLines(name, detail)
			self.rawName, self.rawDetail = name or "", detail or ""
			if self.dim then
				local gr, gg, gb = Style.DisabledColor()
				local tName, tDetail = dimCoins(self.rawName, gr, gg, gb), dimCoins(self.rawDetail, gr, gg, gb)
				if tName ~= self.rawName or tDetail ~= self.rawDetail then self.coinsDimmed = true end
				self.text:SetText(tName)
				self.detail:SetText(tDetail)
			else
				self.text:SetText(self.rawName)
				self.detail:SetText(self.rawDetail)
			end
		end
		-- an icon at the row's left (a texture path or file ID; an atlas name when atlas), the
		-- words moved right of it; nil takes it away
		function row:SetIcon(icon, atlas, size, tint)
			if icon and not self.icon then self.icon = self.face:CreateTexture(nil, "ARTWORK") end
			self.iconSize = size or ICON
			-- a mark of ours carries its own tint (Style.Mark: a quest under way's greyed "?")
			tint = tint or (atlas and select(2, Style.Mark(icon))) or nil
			self.iconTint = tint
			if self.icon then
				self.icon:ClearAllPoints()
				self.icon:SetPoint("CENTER", self.face, "LEFT", INSET - 4 + self.iconSize / 2, 0)
				Style.Icon(self.face, self.icon, icon, atlas, self.iconSize)
				self.icon:SetDesaturated(tint ~= nil)
				local c = tint or { 1, 1, 1, 1 }
				self.icon:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
			end
			self.iconed = icon ~= nil
		end
		-- a value at the row's right (a count, a sum); nil or "" none
		function row:SetRight(text)
			self.rawRight = text or ""
			if self.dim then
				local gr, gg, gb = Style.DisabledColor()
				local tRight = dimCoins(self.rawRight, gr, gg, gb)
				if tRight ~= self.rawRight then self.coinsDimmed = true end
				self.right:SetText(tRight)
			else
				self.right:SetText(self.rawRight)
			end
			self.right:SetShown(text ~= nil and text ~= "")
		end
		-- the row's value as a money field (Style.MoneyField) in place of its right word, while it is
		-- being set: money = { copper, active, onCell, onWheel }; nil the right word back
		function row:SetMoney(money)
			self.moneyActive = money and money.active or nil
			if not money then
				if self.money then self.money:Hide() end
				return
			end
			if not self.money then
				self.money = Style.MoneyField(self.face)
				self.money:SetPoint("RIGHT", -8, 0)
			end
			self.money.onCell, self.money.onWheel = money.onCell, money.onWheel
			self.money:Set(money.copper, money.active)
			self.money:Show()
			self.right:Hide()
		end
		-- The quantity field stays put as the stock text on its left changes.
		function row:SetNumber(number)
			if not number then
				if self.number then self.number:Hide() end
				return
			end
			if not self.number then self.number = Style.NumberField(self.face) end
			self.number.onClick, self.number.onWheel = number.onClick, number.onWheel
			self.number.n:SetText(number.text)
			self.number:ClearAllPoints()
			self.number:SetPoint("RIGHT", self.face, "RIGHT", -(EDGE + Style.FIELD_ARROW + 3), 0)
			self.number:Show()
		end
		local function syncBody(self)
			local src = self.spine or self.state
			local text = src and src.body
			local hasBody = text ~= nil and text ~= ""
			if hasBody and not self.body then
				self.body = Style.Font(self.face, Style.FONT.caption)
				if self.body.SetSpacing then self.body:SetSpacing(Style.LINE_SPACING) end
				self.body:SetWordWrap(true)
				self.body:SetMaxLines(0)
			end
			if self.body then
				self.body:SetText(hasBody and Style.Rich(text) or "")
				self.body:SetShown(hasBody)
			end
		end
		-- the row as a state row (Style.StateRow): state = { words, tone, count, away, body }; nil a plain row
		function row:SetState(state)
			self.state = state
			if state and not self.stateWords then
				self.count = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
				self.count:SetJustifyH("RIGHT")
				self.count:SetWordWrap(false)
				self.stateWords = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				self.stateWords:SetJustifyH("LEFT")
				self.stateWords:SetWordWrap(false)
				self.distance = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				self.distance:SetJustifyH("RIGHT")
				self.distance:SetWordWrap(false)
			end
			if self.stateWords then
				for _, fs in ipairs({ self.count, self.stateWords, self.distance }) do fs:SetShown(state ~= nil) end
			end
			syncBody(self)
			if not state then
				self:Paint()
				return
			end
			self.count:SetFontObject(Style.FONT.row)
			self.stateWords:SetJustifyH("LEFT")
			self.count:SetText(state.count or "")
			self.stateWords:SetText(state.words or "")
			self.distance:SetText(state.away or "")
			self:Paint()
		end
		-- Vertical spine step row (Tandem-1 Atelier Spine): bronze spine connecting Joint status nodes
		-- with cleanly indented rich body prose and optional drill-in chevron.
		function row:SetSpine(spine)
			self.spine = spine
			if spine and not self.spineArt then
				self.spineArt = {
					joint = Style.Joint(self.face),
					topWire = Style.Hairline(self.face, "BACKGROUND", 2),
					botWire = Style.Hairline(self.face, "BACKGROUND", 2),
					icon = self.face:CreateTexture(nil, "ARTWORK"),
				}
				self.spineArt.icon:Hide()
			end
			local art = self.spineArt
			if not spine then
				if art then
					art.joint:Hide()
					art.topWire:Hide()
					art.botWire:Hide()
					Style.Icon(self.face, art.icon)
				end
				syncBody(self)
				self.right:SetFontObject(self.slab and Style.FONT.caption or Style.FONT.row)
				self:Paint()
				return
			end
			self.right:SetFontObject(Style.FONT.caption)
			self.right:SetText(spine.right or "")
			self.right:SetShown(spine.right ~= nil and spine.right ~= "")
			syncBody(self)
			self:Paint()
		end
		function row:SetChevron(on) self.chevron:SetShown(on and true or false) end
		function row:SetBar(share, colour)
			self.barShare, self.barColour = share, colour
			if share then
				-- the chart's volume tone: a quantity is "how many", never the selection's bronze
				local c = colour or Style.VOLUME
				self.bar:SetVertexColor(c[1], c[2], c[3], BAR_ALPHA)
			end
			self.bar:SetShown(share ~= nil)
		end
		function row:SetMark(colour)
			self.markColour = colour
			if colour then self.mark:SetVertexColor(colour[1], colour[2], colour[3], 1) end
			self.mark:SetShown(colour ~= nil)
		end
		-- a box to type in several lines tall (a row's `area`: a mail's body), its words wrapping
		function row:SetArea(on)
			self.isArea = on and true or false
		end
		-- a box to type in: on true, or "search" (with the magnifier: Buying's find)
		function row:SetField(on)
			if on and not self.field then
				self.field = Style.Field(self)
			end
			if self.field then
				self.field:SetShown(on and true or false)
				self.field:SetLens(on == "search")
			end
			self.isField = on and true or false
			self.isSearch = on == "search"
		end
		-- the row's value as a grid of item slots (Style.SlotGrid) in place of its words: slots =
		-- { items = { { icon, count } or false, ... }, active (the slot lit while the row is chosen:
		-- chosen), onCell(i) a click on a slot }; nil none
		function row:SetSlots(slots, chosen)
			if not slots then
				if self.slots then self.slots:Hide() end
				return
			end
			if not self.slots then
				self.slots = Style.SlotGrid(self.face)
				self.slots:SetPoint("TOPLEFT", INSET - 4, -Style.SLOT_PAD)
				self.slots:SetPoint("RIGHT", -INSET, 0)
			end
			self.slots.onCell, self.slots.token = slots.onCell, slots.token
			self.slots:Set(slots.items, chosen and slots.active or nil)
			self.slots:Show()
		end
		-- the row as a slab: slab = { stops = { each stop's state in order: "done", "next" (the one
		-- headed to) or false }, next = words for what comes next, away = its distance }, nil a plain row again
		function row:SetSlab(slab)
			if slab and not self.slabArt then
				local art = { joints = {}, wires = {}, sides = {} }
				art.stone = self:CreateTexture(nil, "BACKGROUND", nil, 0)
				art.stone:SetPoint("TOPLEFT", 1, -1)
				art.stone:SetPoint("BOTTOMRIGHT", -1, 1)
				Style.Stone(art.stone, "claude", 0.9)
				for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
					local t = fill(self, "BORDER")
					t:SetPoint(side[1])
					t:SetPoint(side[2])
					if i <= 2 then t:SetHeight(1) else t:SetWidth(1) end
					art.sides[i] = t
				end
				art.next = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				art.next:SetJustifyH("RIGHT")
				art.next:SetWordWrap(false)
				-- the next stop's distance in Style.StateRow's fixed column: its yards changing as the
				-- player walks never move the words or the route beside it
				art.away = self.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
				art.away:SetJustifyH("RIGHT")
				art.away:SetWordWrap(false)
				art.away:SetPoint("BOTTOMRIGHT", -SLAB_X, 12)
				art.away:SetWidth(Style.StateRow.Sizes().away)
				art.next:SetPoint("BOTTOMRIGHT", -(SLAB_X + Style.StateRow.Sizes().away + 8), 12)
				self.slabArt = art
			end
			self.slab = slab
			local art = self.slabArt
			if not art then return end
			art.stone:SetShown(slab ~= nil)
			art.next:SetShown(slab ~= nil)
			art.away:SetShown(slab ~= nil)
			art.next:SetText(slab and slab.next or "")
			art.away:SetText(slab and slab.away or "")
			for _, t in ipairs(art.sides) do t:SetShown(slab ~= nil) end
			-- a slab's name is Body, as a row's (Title, it was "pretty big" for a card in a list: the
			-- player, 2026-12-05; Title is the band's alone)
			self.text:SetFontObject(Style.FONT.row)
			self.right:SetFontObject(slab and Style.FONT.caption or Style.FONT.row)
			if slab then self.rule:Hide() end
			if not slab then
				Style.HideUnused(art.joints, 0)
				Style.HideUnused(art.wires, 0)
			end
			self:Paint()
		end
		-- the slab's route along its foot, in the room `w` wide the row has (Lay)
		function row:LaySlab(w)
			local art, slab = self.slabArt, self.slab
			local n = #slab.stops
			-- the words of what comes next give way to the route: cut to what its beads at their
			-- closest leave (in a narrow slab long words ran over the joints: Small, 2026-12-05)
			art.next:SetWidth(0)
			local column = Style.StateRow.Sizes().away + 8
			local words = math.min(art.next:GetStringWidth(), math.max(40, w - 2 * SLAB_X - column - 24 - Style.JOINT - (n - 1) * SLAB_CLOSE))
			art.next:SetWidth(words)
			local room = w - 2 * SLAB_X - column - Style.JOINT - words - 24
			local pitch = n > 1 and math.min(SLAB_PITCH, room / (n - 1)) or 0
			local whole = pitch >= SLAB_BEADS or n == 1
			local bead = math.max(4, math.min(10, pitch - 3))
			local y = -(SLAB - 20) -- level with the words of what comes next
			local edge, wires = nil, 0
			for k = 1, n do
				local j = art.joints[k]
				if not j then
					j = Style.Joint(self.face)
					art.joints[k] = j
				end
				local state = slab.stops[k] or nil
				local full = whole or state == "next"
				local size = full and Style.JOINT or bead
				local cx = SLAB_X + Style.JOINT / 2 + (k - 1) * pitch
				j:Set(self, cx, y, k, state, not full and bead or nil)
				-- the wire from the joint before to this one, never through either
				if edge and cx - size / 2 > edge then
					wires = wires + 1
					local wire = art.wires[wires]
					if not wire then
						wire = fill(self.face, "ARTWORK")
						art.wires[wires] = wire
					end
					wire:ClearAllPoints()
					wire:SetPoint("LEFT", self, "TOPLEFT", edge, y)
					wire:SetSize(cx - size / 2 - edge, 2)
					wire:Show()
				end
				edge = cx + size / 2
			end
			Style.HideUnused(art.joints, n)
			Style.HideUnused(art.wires, wires)
			paintWires(art, self.dim)
		end
		function row:SetDim(on)
			self.dim = on and true or false
			self:Paint()
		end
		function row:SetHint(on)
			on = on and true or false
			if self.hint == on then return end
			self.hint = on
			self:Paint()
		end
		function row:SetChosen(on)
			on = on and true or false
			if self.chosen == on then return end
			self.chosen = on
			self:Paint()
		end
		-- the hold on this row, its answer awaited or come (Style.Charge; the tool page's one hold)
		function row:SetHold(hold, wait, landedAt)
			if not (hold or wait or landedAt or self.charge) then return end
			self.charge = self.charge or Style.Charge(self, function(state)
				self.held = state
				self:Paint()
			end)
			self.charge:Set(hold, wait, landedAt)
		end
		function row:Paint() applyRowDim(self) end
		Style.RowPressed(row)
		-- with the mouse: the faint hover (Style.RowHover); the lamp is the selection's (the caller's
		-- SetChosen), lit while the pointer is on it or anywhere else
		Style.RowHover(row)
		function row:SetInert(on)
			self.wantInert = on and true or false
			Style.Inert(self, self.wantInert or self.dim)
		end
		row:SetChosen(false)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		local function forget(b) b.press, b.lastPress = nil, nil end
		local function context()
			if list.clickContext then return list.clickContext() end
			return content
		end
		local function placeId(d)
			if not d then return nil end
			if type(d.place) == "table" and d.place.id ~= nil then return d.place.id end
			return d.place
		end
		row:SetScript("OnMouseDown", function(b, button)
			forget(b)
			local item = b.entry
			if not WC.Mouse() or not item or item ~= list.entries[b.at] then return end
			local dest = item.dest
			local p = { ident = b.ident, token = item.mouseToken, to = dest and dest.to, place = placeId(dest) }
			if item.action then p.terms = Style.Terms(item, item.action, b.ident) end
			p.page, p.subject = context()
			p.item, p.key, p.button, p.tip, p.kind = item, item.key, button, item.tip, item.kind
			b.press = p
		end)
		row:HookScript("OnHide", forget)
		row:HookScript("OnLeave", forget)
		local function release(b, button, double)
			local p, item = double and (b.press or b.lastPress) or b.press, b.entry
			if double then forget(b) else b.press, b.lastPress = nil, p end
			if not p or button ~= p.button or not WC.Mouse() or not b:IsVisible() or not item
				or (not double and item ~= p.item) or item ~= list.entries[b.at] or item.key ~= p.key
				or b.ident ~= p.ident or item.kind ~= p.kind or item.tip ~= p.tip then return end
			local page, subject = context()
			local dest = item.dest
			if page ~= p.page or subject ~= p.subject or p.token ~= item.mouseToken
				or p.to ~= (dest and dest.to) or p.place ~= placeId(dest) then return end
			if item.action or p.terms then
				if not item.action or not Style.Same(p.terms, Style.Terms(item, item.action, b.ident)) then return end
			end
			if button == "LeftButton" and WC.ChatLink and WC.ChatLink(item.tip) then return end
			if b.inert or b.dim then return end
			local action
			if button == "RightButton" then action = onMenu
			elseif double then action = list.onDouble
			elseif item.kind == "thing" then action = onChoose
			else action = onOpen end
			if action then action(item, b) end
		end
		row:SetScript("OnClick", release)
		row:SetScript("OnDoubleClick", function(b, button) release(b, button, true) end)
		list.rows[#list.rows + 1] = row
		return row
	end

	-- A live value reserves its sample's width beside the name. Longer values keep
	-- their own line below it. Use the same probe and gap for measurement and paint.
	local function valueBeside(right, sample, words)
		local vw = math.ceil(math.max(right ~= "" and wide("row", right) or 0, sample and wide("row", sample) or 0))
		if vw == 0 then return true, 0 end
		local rw = vw + INSET
		if rw <= words - rw then return true, rw end
		return false, 0
	end
	-- The slot owns both its height and the inputs that determine it. A second list
	-- may show the same entry at a different width, even in a different grid.
	local function measure(s, e)
		local padL, padR = list.sidePad or 0, list.rightPad or list.sidePad or 0
		local w = math.max(20, list.width - padL - padR)
		if e.room then return e.room end
		if e.slab then return SLAB end
		if e.slots then return Style.SlotGridHeight(#e.slots.items, w - 2 * INSET + 4) + 2 * Style.SLOT_PAD end
		-- a text area: always its lines tall, whatever it holds
		if e.area then return 2 * PAD + math.ceil(Style.AREA_LINES * Style.SIZE.row * 1.25) end
		if e.spine then
			local sp = e.spine
			local rightPad = list.tail
			local leftX = sp.icon and 66 or 40
			local rightStr = sp.right or ""
			local rightW = rightStr ~= "" and (math.ceil(wide("caption", rightStr)) + 14) or 0
			local titleRoom = math.max(1, w - leftX - rightPad - rightW)
			local bodyW = math.max(1, w - leftX - rightPad)
			local bodyStr = sp.body or ""
			if s.isSpine and s.spineW == w and s.spineTail == rightPad and s.name == (e.name or "")
				and s.spineRight == rightStr and s.spineBody == bodyStr and s.spineLast == sp.last
				and s.spineIcon == (sp.icon ~= nil) then return s.measured end
			s.isSpine, s.spineW, s.spineTail, s.name, s.spineRight, s.spineBody, s.spineLast, s.spineIcon =
				true, w, rightPad, e.name or "", rightStr, bodyStr, sp.last, sp.icon ~= nil
			local h = 8 + high("row", e.name or "", titleRoom, 2)
			if bodyStr ~= "" then h = h + 8 + high("body", Style.Rich(bodyStr), bodyW, 0) end
			h = math.max(Style.JOINT + 10, h + (sp.last and 10 or 26))
			s.measured = math.floor(h + 0.5)
			return s.measured
		end
		if s.isSpine then s.isSpine = false; s.words = nil end
		local size = e.icon and (e.iconSize or ICON) or nil
		local state = e.state and true or false
		local bodyStr = e.state and e.state.body or ""
		local inline = list.inline or e.inline
		local right = not e.money and e.right or ""
		local name, detail = e.name or "", e.detail or ""
		local g = e.cells and s.cols
		if e.cells and not g and (e.facts or "") ~= "" then
			detail = detail ~= "" and (e.facts .. "\n" .. detail) or e.facts
		end
		local tail = list.tail + (e.field == "search" and 28 or 0)
		local leadPad = INSET + (size and size + 8 or 0)
		local words = math.max(1, w - leadPad - tail)
		local grid = g and g.width
		if s.words == words and s.size == size and s.minHeight == e.minHeight and s.grid == grid
			and s.state == state and s.bodyStr == bodyStr
			and s.inline == inline and s.name == name
			and s.detail == detail and s.right == right and s.sample == e.rightSample then return s.measured end
		s.words, s.size, s.minHeight, s.grid = words, size, e.minHeight, grid
		s.state, s.bodyStr = state, bodyStr
		s.inline, s.name = inline, name
		s.detail, s.right, s.sample = detail, right, e.rightSample
		local beside, rw = true, 0
		if state then rw = Style.StateRow.Sizes().count
		elseif grid then rw = grid + CELL_GAP
		else beside, rw = valueBeside(right, e.rightSample, words) end
		local room = math.max(1, words - rw)
		local h = 2 * PAD
		if state then
			if bodyStr ~= "" then
				local bPad = 14
				local statusW = math.ceil(wide("caption", e.state.words or "")) + 14
				local titleRoom = math.max(1, words - statusW)
				h = 2 * bPad + high("row", name, titleRoom, 2) + 7 + high("body", Style.Rich(bodyStr), words, 0)
			else
				h = h + high("row", name, room, 2) + GAP + Style.StateRow.Sizes().line
			end
		elseif inline and not grid and detail ~= "" then
			local dw = math.min(math.ceil(wide("caption", detail)), math.floor(room / 2))
			h = h + high("row", name, math.max(1, room - dw - 10), 1)
		else
			h = h + high("row", name, room, 2)
			if detail ~= "" then h = h + GAP + high("caption", detail, room, 0) end
		end
		if not beside then
			h = h + GAP + math.max(high("row", right, words, 2), e.rightSample and high("row", e.rightSample, words, 2) or 0)
		end
		if size then h = math.max(h, size + 2 * PAD) end
		s.measured = math.max(e.minHeight or 0, math.floor(h + 0.5))
		return s.measured
	end

	-- Every entry laid as numbers: its top and height (list.tops[i]), its label's (list.labelTops[i]),
	-- each run's container (list.runs); frames only for what is in view (list:View). entries: { name,
	-- detail, icon, atlas, iconSize, right, rightSample, money, chevron, field, area, slots, slab, inline, tip (its link: a
	-- shift-click puts it in the chat box the player has open), label (its words, or
	-- { text, big (a stop's name: the title face), right (words at its right end) }) }; fill(row, entry,
	-- i) sets a row's content as it is given entry i; chevrons: whether any row has a chevron (every
	-- row's value then keeps its column). Returns the y under what is laid.
	-- Measuring is a row's words set on a probe, and thousands of rows new to the list (a shelf, a
	-- search's matches) were 15 to 25 ms: a Lay lays what the view reaches, whatever it costs, and on
	-- within LAY_BUDGET, the rest as background work on the frames after (WC.Background; list.laid of
	-- #entries; list.onGrow(y) as each slice lands), top down, so nothing laid ever moves; what the
	-- cursor reaches is laid at once (list:Through). The view (list.at, list.h) is its maker's to give
	-- before a Lay. A list cut short of its view by the clock grew into the view on the frames after,
	-- and its page's scroll bar came then: every row laid re-wrapped narrower, and at a tight clock
	-- the bar came and went each frame (2026-12-09).
	local LAY_BUDGET = 3
	local layOn
	-- Measure a run once, including the names. A grid that cannot hold them
	-- on one line leaves its facts to the detail line under each name.
	local function columns(entries, i, width, tail)
		local first = entries[i]
		local titles = type(first.label) == "table" and first.label.cols or nil
		local g = { titles = titles, w = {}, off = {} }
		local function widen(j, text, face)
			g.w[j] = math.max(g.w[j] or 0, math.ceil(wide(face, text or "")))
		end
		local last, n = i - 1, titles and #titles or 0
		for k = i, #entries do
			local e = entries[k]
			if k > i and (e.label or not e.cells) then break end
			last = k
			if e.cells and not titles then
				for j in pairs(e.cells) do n = math.max(n, j) end
			end
		end
		g.left, g.names = {}, {}
		for j = 1, n do
			local t = titles and titles[j]
			g.names[j] = type(t) == "table" and t.text or t
			g.left[j] = type(t) == "table" and t.left == true
			widen(j, g.names[j], "caption")
			if type(t) == "table" and t.sample then widen(j, t.sample, "row") end
			for k = i, last do
				local cells = entries[k].cells
				if cells then widen(j, cells[j] or Style.UNKNOWN, "row") end
			end
		end
		g.width = 0
		for j = n, 1, -1 do
			g.off[j] = g.width + (j < n and CELL_GAP or 0)
			g.width = g.off[j] + g.w[j]
		end
		for k = i, last do
			local e = entries[k]
			if e.cells then
				local size = e.icon and (e.iconSize or ICON) or nil
				local room = width - INSET - (size and size + 8 or 0) - tail - g.width - CELL_GAP
				if wide(faces(e), e.name or "") > room then return end
			end
		end
		return g
	end
	-- An entry { room = h } is h of room between the rows, never a row or a stop (no key: a fact), where
	-- the page lays what is not rows in its order among them (a panel's facts and tables between its
	-- sections' rows: list.tops[i] says where)
	function list:Lay(entries, y, gap, indent, inline, fill, chevrons)
		indent = indent or 0
		local width = math.max(1, content:GetWidth() - indent)
		chevrons = chevrons and true or false
		self.fill = fill
		-- Reuse published geometry. Paint checks the visible rows for changed text.
		local padL, padR = self.sidePad or 0, self.rightPad or self.sidePad or 0
		if entries == self.entries and #entries == self.n and width == self.width and indent == self.indent
			and padL == self.laidPadL and padR == self.laidPadR
			and inline == self.inline and gap == self.gap and y == self.top and chevrons == self.chevrons then
			self:Through(nil, debugprofilestop() + LAY_BUDGET, (self.at or 0) + 2 * math.max(1, self.h or 0))
			self.lo = nil
			self:Paint()
			return self.y
		end
		self:Relay(entries, y, gap, indent, inline, width, chevrons)
		return self.y
	end
	-- every entry laid anew from the top, what the view reaches now
	function list:Relay(entries, y, gap, indent, inline, width, chevrons)
		self.entries, self.n, self.indent, self.inline, self.gap = entries, #entries, indent, inline, gap
		self.laidPadL, self.laidPadR = self.sidePad or 0, self.rightPad or self.sidePad or 0
		self.width = width
		self.chevrons = chevrons
		-- the values' edge from the list's right, for what else hangs from it (a page's facts)
		self.tail = chevrons and (8 + CHEVRON + 4) or EDGE
		wipe(self.labelTops)
		wipe(self.runs)
		self.laid, self.y, self.top, self.first = 0, y, y, nil
		-- now: what the view reaches (the rest on the frames after)
		self:Through(nil, debugprofilestop() + LAY_BUDGET, (self.at or 0) + 2 * math.max(1, self.h or 0))
		self.lo = nil
		self:Paint()
	end
	-- entries laid on through entry upto (nil: all), or until the clock passes stop, or past below
	-- (how far down the content)
	function list:Through(upto, stop, below)
		local entries = self.entries
		local n = #entries
		if self.laid >= n then return end
		local tops, width, tail, gap = self.tops, self.width, self.tail, self.gap
		local padL, padR = self.sidePad or 0, self.rightPad or self.sidePad or 0
		local effW = math.max(20, width - padL - padR)
		local y = self.y
		local function close(i)
			local first = self.first
			if first then
				local a, z = tops[first], tops[i]
				local bare = entries[first] and entries[first].weight == "lead"
				self.runs[#self.runs + 1] = { y = a.y, h = a.y - z.y + z.h, last = i, bare = bare }
				self.first = nil
			end
		end
		local i = self.laid
		while i < n do
			if upto and i >= upto then break end
			if stop and -y >= (self.at or 0) + (self.h or 0) and debugprofilestop() > stop then break end
			if below and -y > below then break end
			i = i + 1
			local e = entries[i]
			local label = e.label
			-- a label, a field, a slab or a room ends a run: a field and a slab are their own. So does a
			-- row that begins one (e.run: a section of rows with no label of its own, after another's),
			-- and a row of another weight than the one above (the answer's own and what it points to
			-- never share a box: the player, 2026-12-11)
			if e.padBefore and e.padBefore > 0 then y = y - e.padBefore end
			local alone = e.slab or e.field or e.room or e.spine
			local prev = entries[i - 1]
			local g
			if e.cells and not label and prev and (prev.cells or type(prev.label) == "table" and prev.label.cols) then
				g = tops[i - 1].cols
			elseif e.cells or type(label) == "table" and label.cols then
				g = columns(entries, i, effW, tail)
			end
			-- a label of no words whose titles are not drawn (its run is no grid) is no label at all: no
			-- line, no break (R16 hoj: empty boxes between one section's rows)
			if type(label) == "table" and (label.text or "") == "" and not (g and g.titles) then label = nil end
			local starts = not label and not alone and prev and not (prev.slab or prev.field or prev.room or prev.spine)
				and (e.run or prev.weight ~= e.weight)
			if label or alone or starts then close(i - 1) end
			-- between two runs with no label between them, the room a label's words would stand over
			if starts and not e.padBefore then y = y - PAD end
			if label then
				local big = type(label) == "table" and label.big
				local aside = (type(label) == "table" and label.weight == "aside") or e.weight == "aside"
				local room = e.padBefore ~= nil and 0 or (i == 1 and LABEL_OPEN or LABEL_ROOM)
				-- columns' titles that do not fit beside the label's words stand on a line under them
				if g and g.titles then
					local words = type(label) == "table" and label.text or label
					local face = big and "row" or (aside and "caption" or "caps")
					g.lift = LABEL_X + wide(face, words or "") + 16 + g.width > effW - tail
				end
				-- a small label stands 4 clear of its first row (lit, the row's line touched it)
				local headH = big and 26 or 20
				self.labelTops[i] = { y = y, room = room, h = room + headH + (g and g.lift and 16 or 0) }
				y = y - self.labelTops[i].h
			end
			local t = tops[i] or {}
			t.cols, t.y, t.ident = g, y, Style.Ident(entries, i)
			t.h = measure(t, e)
			tops[i] = t
			if not alone then self.first = self.first or i end
			-- its place in its run, for the bands
			t.nth = alone and 0 or i - self.first + 1
			y = y - t.h - (e.padAfter or 0) - (i < n and (gap + (e.slab and 6 or 0)) or 0)
			if alone then close(i) end
		end
		self.laid, self.y = i, y
		if i >= n then
			close(n)
			for k = n + 1, #tops do tops[k] = nil end
		else
			WC.Background(layOn, "List layout")
		end
	end
	-- the rest laid on the frames after, in the frame's one budget for background work
	function layOn(stop)
		if not list.entries or list.laid >= #list.entries then return true end
		local from = -(list.y or 0)
		list:Through(nil, stop)
		-- painted again only when what was laid starts within the painted span: rows below it change
		-- nothing shown, nor does a band growing below it (its painted end was already past the span;
		-- a scroll paints it anew). A repaint at every slice ran each 1-2 ms past its budget (frames
		-- of 8.6 ms on the release's machine; a Buy list is one band, so it repainted every slice)
		if not list.hi or from <= list.hi then
			list.lo = nil
			list:Paint()
		end
		if list.onGrow then list.onGrow(list.y) end
		return list.laid >= #list.entries
	end

	-- the content's span in view (at: how far down it is scrolled, h: its height): the rows within a
	-- view's height of it painted, again only when the view leaves what is painted
	function list:View(at, h)
		self.at, self.h = at or 0, h or 0
		if self.lo and self.at >= self.lo and self.at + self.h <= self.hi then return end
		self:Paint()
	end
	-- row i of the entries given its frame: its content (fill), then its words laid in it
	local function layRow(row, e, i, x)
		local s = list.tops[i]
		local padL, padR = list.sidePad or 0, list.rightPad or list.sidePad or 0
		local isLead = e.weight == "lead"
		local w = math.max(20, list.width - padL - padR)
		local y = s.y
		row:ClearAllPoints()
		if isLead then
			-- inside a lead band the row and Style.Lamp span full band width (spine to rim),
			-- while row.face holds the panel's side padding so icons, text and chevrons align.
			row:SetPoint("TOPLEFT", content, "TOPLEFT", x, y)
			row:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
			row.face:ClearAllPoints()
			row.face:SetPoint("TOPLEFT", row, "TOPLEFT", padL, 0)
			row.face:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -padR, 0)
		else
			row:SetPoint("TOPLEFT", content, "TOPLEFT", x + padL, y)
			row:SetPoint("TOPRIGHT", content, "TOPRIGHT", -padR, y)
			row.face:ClearAllPoints()
			row.face:SetAllPoints(row)
		end
		row:SetHeight(s.h)
		if row.detail.SetSpacing then row.detail:SetSpacing(0) end
		if row.slab then
			-- a slab: its name and its count along the top, its route along the foot
			row.text:ClearAllPoints()
			row.text:SetPoint("TOPLEFT", SLAB_X, -12)
			row.text:SetMaxLines(1)
			row.right:ClearAllPoints()
			row.right:SetWidth(0)
			row.right:SetMaxLines(1)
			row.right:SetPoint("TOPRIGHT", -SLAB_X, -12 - Style.Baseline(Style.SIZE.row, Style.SIZE.caption) * 2) -- Small, on the name's baseline
			local rw = row.right:IsShown() and math.ceil(row.right:GetStringWidth()) + 12 or 0
			row.text:SetWidth(math.max(1, w - 2 * SLAB_X - rw))
			row.detail:ClearAllPoints()
			row:LaySlab(w)
			return
		end
		if row.spine and row.spineArt then
			local sp, art = row.spine, row.spineArt
			local rightPad = list.tail
			local radius = Style.JOINT / 2
			local cx = radius
			local cy = -(6 + 10)
			local wireW = 2
			local st = sp.state or "queued"
			local isDone = st == "done"
			local isActive = st == "running" or st == "active" or st == "next"
			local jState = isDone and "done" or isActive and "next" or nil
			local wirePad = radius
			if not sp.first then
				local topH = math.max(0, -(cy + wirePad))
				if topH > 0 then
					art.topWire:ClearAllPoints()
					art.topWire:SetPoint("TOP", row.face, "TOPLEFT", cx, 0)
					art.topWire:SetSize(wireW, topH)
					local wc = sp.prevDone and Style.SAGE or Style.BRONZE
					art.topWire:SetVertexColor(wc[1], wc[2], wc[3], sp.prevDone and 0.75 or 0.85)
					art.topWire:Show()
				else
					art.topWire:Hide()
				end
			else
				art.topWire:Hide()
			end
			if not sp.last then
				local botTop = cy - wirePad
				local botH = math.max(0, s.h + botTop)
				if botH > 0 then
					art.botWire:ClearAllPoints()
					art.botWire:SetPoint("TOP", row.face, "TOPLEFT", cx, botTop)
					art.botWire:SetSize(wireW, botH)
					local wc = isDone and Style.SAGE or Style.BRONZE
					art.botWire:SetVertexColor(wc[1], wc[2], wc[3], isDone and 0.75 or 0.85)
					art.botWire:Show()
				else
					art.botWire:Hide()
				end
			else
				art.botWire:Hide()
			end
			art.joint:Set(row.face, cx, cy, sp.index, jState)
			if isDone then
				art.joint.tick:SetVertexColor(Style.SAGE_TEXT[1], Style.SAGE_TEXT[2], Style.SAGE_TEXT[3], 1)
				art.joint.ring:SetVertexColor(Style.SAGE[1], Style.SAGE[2], Style.SAGE[3], 0.90)
			elseif st == "failed" then
				art.joint.ring:SetVertexColor(Style.TONE.bad[1], Style.TONE.bad[2], Style.TONE.bad[3], 0.95)
			elseif st == "blocked" then
				art.joint.ring:SetVertexColor(Style.AMBER_TEXT[1], Style.AMBER_TEXT[2], Style.AMBER_TEXT[3], 0.95)
			end
			local leftX = sp.icon and 66 or 40
			if sp.icon then
				art.icon:ClearAllPoints()
				art.icon:SetPoint("CENTER", row.face, "TOPLEFT", 48, cy)
				Style.Icon(row.face, art.icon, sp.icon, sp.atlas and true or false, 20)
			else
				Style.Icon(row.face, art.icon)
			end
			row.detail:ClearAllPoints()
			row.detail:SetText("")
			row.right:ClearAllPoints()
			row.right:SetFontObject(Style.FONT.caption)
			row.right:SetWidth(0)
			row.right:SetMaxLines(1)
			local rw = row.right:IsShown() and (math.ceil(row.right:GetStringWidth()) + 14) or 0
			if row.right:IsShown() then
				row.right:SetPoint("TOPRIGHT", row.face, "TOPRIGHT", -rightPad, -8 - Style.FACT.topDrop)
			end
			row.text:ClearAllPoints()
			row.text:SetFontObject(Style.FONT.row)
			row.text:SetMaxLines(2)
			row.text:SetWidth(math.max(1, w - leftX - rightPad - rw))
			row.text:SetPoint("TOPLEFT", leftX, -8 + Style.Line(Style.SIZE.row))
			if row.body and row.body:IsShown() then
				local nameH = math.ceil(row.text:GetStringHeight())
				local bodyTop = 8 + nameH + 8
				row.body:SetFontObject(Style.FONT.body)
				if row.body.SetSpacing then row.body:SetSpacing(Style.LINE_SPACING) end
				row.body:ClearAllPoints()
				row.body:SetPoint("TOPLEFT", row.face, "TOPLEFT", leftX, -bodyTop)
				row.body:SetWidth(math.max(1, w - leftX - rightPad))
			end
			if row.chevron:IsShown() then
				row.chevron:ClearAllPoints()
				row.chevron:SetPoint("RIGHT", row.face, "TOPRIGHT", -8, -(6 + Style.SIZE.row / 2))
			end
			row:Paint()
			return
		end
		if row.chevron:IsShown() then
			row.chevron:ClearAllPoints()
			row.chevron:SetPoint("RIGHT", -8, 0)
		end
		local lead = INSET + (row.iconed and row.iconSize + 8 or 0)
		row.text:ClearAllPoints()
		local nameSize, detailSize = Style.SIZE.row, Style.SIZE.caption
		row.text:SetFontObject(Style.FONT.row)
		row.detail:SetFontObject(Style.FONT.caption)
		row.right:SetFontObject(Style.FONT.row)
		for _, fs in ipairs(row.cellFs or {}) do fs:Hide() end
		local g = e.cells and s.cols
		if g then
			local tail = list.tail
			local words = math.max(1, w - lead - tail)
			local room = math.max(1, words - g.width - CELL_GAP)
			row.right:Hide()
			row.text:SetMaxLines(2)
			row.detail:SetMaxLines(0)
			row.text:SetWidth(room)
			row.detail:SetWidth(room)
			row.detail:ClearAllPoints()
			local detail = (row.detail:GetText() or "") ~= ""
			if detail then
				row.text:SetPoint("TOPLEFT", lead, -PAD + Style.Line(nameSize))
			else
				row.text:SetPoint("LEFT", lead, Style.Line(nameSize))
			end
			row.cellFs = row.cellFs or {}
			local r, gg, b, a = row.right:GetTextColor()
			for j, cw in ipairs(g.w) do
				local fs = row.cellFs[j]
				if not fs then
					fs = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
					fs:SetJustifyH("RIGHT")
					fs:SetMaxLines(1)
					row.cellFs[j] = fs
				end
				fs:SetFontObject(Style.FONT.row)
				-- unknown in the caption's ink, as a table's (Lines.lua)
				local c = e.cells[j] == nil and not row.dim and Style.CAPTION
				fs:SetText(e.cells[j] or Style.UNKNOWN)
				if c then fs:SetTextColor(c[1], c[2], c[3], c[4] or 1) else fs:SetTextColor(r, gg, b, a) end
				fs:SetWidth(cw)
				fs:SetJustifyH(g.left[j] and "LEFT" or "RIGHT")
				fs:ClearAllPoints()
				-- its column's span: right edge off[j] from the grid's end, cw wide, on the name's line
				if detail then
					fs:SetPoint("TOPRIGHT", row.face, "TOPRIGHT", -(tail + g.off[j]), -PAD + Style.Line(nameSize))
				else
					fs:SetPoint("RIGHT", row.face, "RIGHT", -(tail + g.off[j]), Style.Line(nameSize))
				end
				fs:Show()
			end
			if detail then
				row.detail:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
			end
			row:Paint()
			return
		end
		if row.state then
			local tail = list.tail
			row.right:Hide()
			row.detail:ClearAllPoints()
			row.detail:SetText("")
			-- a state row (Style.StateRow): its name and count over its words and distance, fixed columns
			local z = Style.StateRow.Sizes()
			local hasBody = row.body and row.body:IsShown()
			local topPad = hasBody and 14 or PAD
			if row.icon and row.iconed then
				row.icon:ClearAllPoints()
				if hasBody then
					row.icon:SetPoint("CENTER", row.face, "TOPLEFT", INSET - 4 + row.iconSize / 2, -topPad - row.iconSize / 2 - 1)
				else
					row.icon:SetPoint("CENTER", row.face, "LEFT", INSET - 4 + row.iconSize / 2, 0)
				end
			end
			if hasBody then
				row.count:Hide()
				row.distance:Hide()
				row.stateWords:ClearAllPoints()
				row.stateWords:SetWidth(0)
				row.stateWords:SetJustifyH("RIGHT")
				local sw = math.ceil(row.stateWords:GetStringWidth()) + 14
				row.stateWords:SetPoint("TOPRIGHT", row.face, "TOPRIGHT", -tail, -topPad - Style.FACT.topDrop)
				row.text:SetMaxLines(2)
				row.text:SetWidth(math.max(1, w - lead - tail - sw))
				row.text:SetPoint("TOPLEFT", lead, -topPad + Style.Line(nameSize))
				row.body:SetFontObject(Style.FONT.body)
				if row.body.SetSpacing then row.body:SetSpacing(Style.LINE_SPACING) end
				row.body:ClearAllPoints()
				row.body:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -7)
				row.body:SetWidth(math.max(1, w - lead - tail))
			else
				row.stateWords:SetJustifyH("LEFT")
				row.text:SetMaxLines(2)
				row.text:SetWidth(math.max(1, w - lead - tail - z.count))
				row.text:SetPoint("TOPLEFT", lead, -PAD + Style.Line(nameSize))
				row.count:ClearAllPoints()
				row.count:SetPoint("TOPRIGHT", row.face, "TOPRIGHT", -tail, -PAD + Style.Line(nameSize))
				row.count:SetWidth(z.count)
				row.stateWords:ClearAllPoints()
				row.stateWords:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
				row.stateWords:SetWidth(math.max(1, w - lead - tail - z.away - 8))
				row.distance:ClearAllPoints()
				row.distance:SetJustifyH("RIGHT")
				row.distance:SetPoint("TOPLEFT", row.stateWords, "TOPRIGHT", 8, 0)
				row.distance:SetWidth(z.away)
			end
			row:Paint()
			return
		end
		if row.icon and row.iconed then
			row.icon:ClearAllPoints()
			row.icon:SetPoint("CENTER", row.face, "LEFT", INSET - 4 + row.iconSize / 2, 0)
		end
		-- the value and the chevron at the right; the words stop short of them
		local tail = list.tail
		if row.isSearch then tail = tail + 28 end
		if row.number and row.number:IsShown() then tail = tail + row.number:GetWidth() + 2 * (Style.FIELD_ARROW + 3) end
		if row.picker and row.picker:IsShown() then tail = tail + row.picker:GetWidth() + 8 end
		local words = math.max(1, w - lead - tail)
		row.right:ClearAllPoints()
		row.right:SetWidth(0)
		row.right:SetMaxLines(1)
		local beside, rw = valueBeside(row.right:IsShown() and row.rawRight or "", e.rightSample, words)
		if beside then row.right:SetPoint("RIGHT", -tail, Style.Line(nameSize)) end
		local room = math.max(1, words - rw)
		local top = not beside or (row.detail:GetText() or "") ~= ""
		row.detail:ClearAllPoints()
		if (list.inline or e.inline) and (row.detail:GetText() or "") ~= "" then
			-- the detail right-aligned on the name's line, one line each, the name taking what
			-- it leaves (a few words beside a whole name, visual critique r3)
			row.text:SetMaxLines(1)
			row.detail:SetMaxLines(1)
			row.detail:SetWidth(0)
			local dw = math.min(math.ceil(row.detail:GetStringWidth()), math.floor((words - rw) / 2))
			local at = w - tail - rw - dw
			row.text:SetWidth(math.max(1, at - lead - 10))
			-- on the name's baseline (from the row's top with a value under it)
			if beside then
				row.text:SetPoint("LEFT", lead, Style.Line(nameSize))
				row.detail:SetPoint("LEFT", row.face, "LEFT", at, Style.Line(nameSize, detailSize))
			else
				row.text:SetPoint("TOPLEFT", lead, -PAD + Style.Line(nameSize))
				row.detail:SetPoint("TOPLEFT", row.face, "TOPLEFT", at, -PAD + Style.Line(nameSize, detailSize))
			end
			row.detail:SetWidth(math.max(1, dw))
		elseif row.isArea then
			-- a text area: its words from its top, as many lines as it is tall
			row.text:SetMaxLines(Style.AREA_LINES)
			row.text:SetWidth(room)
			row.text:SetPoint("TOPLEFT", lead, -PAD + Style.Line(nameSize))
		else
			row.text:SetMaxLines(2)
			row.detail:SetMaxLines(0) -- as many lines as measured: the row grew to fit them
			row.text:SetWidth(room)
			row.detail:SetWidth(room)
			-- a name alone in its row's middle; over its detail (and a value under it) from the top
			if top then
				row.text:SetPoint("TOPLEFT", lead, -PAD + Style.Line(nameSize))
			else
				row.text:SetPoint("LEFT", lead, Style.Line(nameSize))
			end
		end
		-- a value too long to stand beside the name: on its own line under it, the detail under that
		local under = row.text
		if not beside then
			row.right:SetMaxLines(2)
			row.right:SetWidth(words)
			row.right:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
			under = row.right
		end
		if not (list.inline or e.inline) or (row.detail:GetText() or "") == "" then
			row.detail:SetPoint("TOPLEFT", under, "BOTTOMLEFT", 0, -GAP)
		end
		-- from the row's right, at most 40% of it: never under the name or the price
		if row.barShare then row.bar:SetWidth(math.max(2, w * 0.4 * math.min(1, row.barShare))) end
		row:Paint()
	end
	-- A cursor change keeps the slot. Only changed words need fitting again.
	function list:Light(i, on)
		local row, e = self.painted[i], self.entries[i]
		if not row then return end
		if e.slots then row:SetSlots(e.slots, on) end
		if e.state then row:SetState(e.state) end
		if row.rawRight ~= (e.right or "") or row.rawDetail ~= (e.detail or "") then
			row:SetLines(e.name, e.detail)
			row:SetRight(e.right)
			layRow(row, e, i, self.indent)
		end
		row:SetChosen(on)
		return row
	end
	-- frames for the entries within a view's height of the view, the rest none
	function list:Paint()
		local entries = self.entries or {}
		local h = math.max(1, self.h or 0)
		local lo, hi = math.max(0, (self.at or 0) - h), (self.at or 0) + 2 * h
		self.lo, self.hi = lo, hi
		wipe(self.painted)
		wipe(self.paintedLabels)
		local indent = self.indent or 0
		local padL, padR = self.sidePad or 0, self.rightPad or self.sidePad or 0
		local effW = math.max(20, (self.width or 0) - padL - padR)
		-- the first entry that may reach the window (tops run down in order)
		local tops = self.tops
		local laid = self.laid or 0
		local a, z = 1, laid
		while a < z do
			local m = math.floor((a + z) / 2)
			if -tops[m].y + tops[m].h < lo then a = m + 1 else z = m end
		end
		local nr, nl = 0, 0
		local lastOf = {}
		for _, run in ipairs(self.runs) do lastOf[run.last] = true end
		for i = a, laid do
			local s = tops[i]
			local lt = self.labelTops[i]
			if -(lt and lt.y or s.y) > hi then break end
			local e = entries[i]
			if lt then
				local text = e.label
				local big = type(text) == "table" and text.big
				local right = type(text) == "table" and text.right or ""
				local aside = (type(text) == "table" and text.weight == "aside") or e.weight == "aside"
				if type(text) == "table" then text = text.text end
				nl = nl + 1
				local l = self.pool[nl]
				if not l then
					l = makeLabel(content)
					self.pool[nl] = l
				end
				-- its columns' titles over the run's cells (Style.List's columns)
				for _, fs in ipairs(l.cols or {}) do fs:Hide() end
				local g = s.cols
				local titles = g and g.titles and g.names
				-- a big label (a stop's name) is the Body face in gold; an aside label is quiet caption
				l.text:SetFontObject(big and Style.FONT.row or (aside and Style.FONT.caption or Style.FONT.caps))
				if big then
					l.text:SetTextColor(Style.GOLD[1], Style.GOLD[2], Style.GOLD[3], 1)
				elseif aside then
					l.text:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
				else
					l.text:SetTextColor(Style.GOLD[1], Style.GOLD[2], Style.GOLD[3], 1)
				end
				l.text:ClearAllPoints()
				l.text:SetPoint("LEFT", 0, 0)
				l.text:SetText(text)
				l.right:SetFontObject(Style.FONT.caption)
				l.right:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
				l.right:SetWordWrap(false)
				l.right:SetMaxLines(1)
				l.right:SetWidth(0)
				l.right:ClearAllPoints()
				l.right:SetPoint("RIGHT", 0, 0)
				l.right:SetText(right)
				l.right:SetShown(right ~= "")
				if titles then
					l.cols = l.cols or {}
					for j, t in ipairs(titles) do
						local fs = l.cols[j]
						if not fs then
							fs = l:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
							fs:SetJustifyH("RIGHT")
							fs:SetMaxLines(1)
							l.cols[j] = fs
						end
						fs:SetFontObject(Style.FONT.caption)
						fs:SetTextColor(Style.CAPTION[1], Style.CAPTION[2], Style.CAPTION[3], Style.CAPTION[4])
						fs:SetText(t)
						fs:SetWidth(g.w[j])
						fs:SetJustifyH(g.left[j] and "LEFT" or "RIGHT")
						fs:ClearAllPoints()
						fs:SetPoint("RIGHT", l, "RIGHT", -g.off[j], g.lift and -16 or 0)
						fs:Show()
					end
				end
				-- Show the thin vine only when the gap can hold both vine caps without colliding
				-- with the left heading or right-hand meta/column labels; clamp right text if crowded.
				local barW = math.max(1, (self.width or 0) - padL - padR - LABEL_X - self.tail)
				local textW = text ~= "" and math.ceil(l.text:GetStringWidth()) or 0
				local rightW = right ~= "" and math.ceil(l.right:GetStringWidth()) or 0
				local minVine = 2 * Style.VINE_CAP
				l.vine:ClearAllPoints()
				l.vine:SetPoint("LEFT", l.text, "RIGHT", 8, 0)
				if titles and titles[1] and not g.lift then
					local gap = (barW - (g.width or 0) - 8) - (textW + 8)
					if gap >= minVine then
						l.vine:SetPoint("RIGHT", l.cols[1], "LEFT", -8, 0)
						l.vine:Show()
					else
						l.vine:Hide()
					end
				elseif right == "" then
					local gap = (barW + self.tail) - (textW + 8)
					if gap >= minVine then
						l.vine:SetPoint("RIGHT", l, "RIGHT", self.tail, 0)
						l.vine:Show()
					else
						l.vine:Hide()
					end
				else
					if textW + 12 + rightW > barW then
						l.right:SetWidth(math.max(1, barW - textW - 12))
						l.vine:Hide()
					elseif (barW - rightW - 8) - (textW + 8) >= minVine then
						l.vine:SetPoint("RIGHT", l.right, "LEFT", -8, 0)
						l.vine:Show()
					else
						l.vine:Hide()
					end
				end
				l:SetHeight(big and 24 or 16)
				l:ClearAllPoints()
				self.paintedLabels[i] = l
				l.x, l.y, l.rightX = indent + padL + LABEL_X, lt.y - lt.room, -(padR + self.tail)
				l:SetPoint("TOPLEFT", content, "TOPLEFT", l.x, l.y)
				l:SetPoint("RIGHT", content, "RIGHT", l.rightX, 0)
				l:Show()
			end
			if -s.y + s.h >= lo and not e.room then
				-- A name may have arrived since layout. Reflow only when the height changed.
				if measure(s, e) ~= s.h then
					self.rows.used = math.max(nr, self.rows.used or 0)
					self.pool.used = math.max(nl, self.pool.used or 0)
					return self:Relay(entries, self.top, self.gap, indent, self.inline, self.width, self.chevrons)
				end
				nr = nr + 1
				local row = self.rows[nr] or makeRow()
				-- painted, and where, before it is filled: what fills it may ask whether it is in sight
				if row.entry ~= e or row.ident ~= s.ident then row.press = nil end
				row.entry, row.at, row.ident = e, i, s.ident
				self.painted[i] = row
				if self.fill then self.fill(row, e, i) end
				if e.cells and not s.cols then row:SetLines(e.name, s.detail) end
				layRow(row, e, i, indent)
				-- a hairline under each row; boxed/bare runs omit the rule under a run's last row
				local hideRule = e.field or e.slab or e.spine or lastOf[i]
				row.rule:SetShown(not hideRule)
				row.rule:Fit()
				-- a row read across (its value on its name's line, nothing under it) is banded every
				-- other one of its run; a row with a line under its name never (Style.Band)
				row.band:SetShown(not e.spine and s.nth % 2 == 0 and s.nth > 0 and (e.right or e.money or e.number or e.cells) ~= nil
					and (row.rawDetail == "" or self.inline or e.inline) == true)
				row:Show()
			end
		end
		for j = nr + 1, self.rows.used or 0 do
			local r = self.rows[j]
			r:Hide()
			r.entry = nil
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
			r:SetSize(1, 1)
		end
		for j = nl + 1, self.pool.used or 0 do
			local l = self.pool[j]
			l:Hide()
			l:ClearAllPoints()
			l:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
			l:SetSize(1, 1)
		end
		-- each non-lead run of rows in and near the view in its quiet container (lead runs are framed by their band's vines)
		self.boxes = self.boxes or {}
		local boxes = 0
		local runs = self.runs
		-- the run still being laid, to what is laid of it
		if self.first and self.laid >= self.first then
			local a, z = tops[self.first], tops[self.laid]
			local bare = entries[self.first] and entries[self.first].weight == "lead"
			runs = { { y = a.y, h = a.y - z.y + z.h, bare = bare } }
			for _, run in ipairs(self.runs) do runs[#runs + 1] = run end
		end
		for _, run in ipairs(runs) do
			if not run.bare and -run.y <= hi and -run.y + run.h >= lo then
				boxes = boxes + 1
				self.boxes[boxes] = self.boxes[boxes] or Style.Container(content)
				self.boxes[boxes]:Set(indent + padL, run.y, effW, run.h)
			end
		end
		self.rows.used, self.pool.used = nr, nl
		Style.HideUnused(self.boxes, boxes)
		if self.added then
			self.added = nil
			WC.RereadCursor(content)
		end
	end
	-- whether any of a painted row lies in the view itself (rows are painted a view's height past it
	-- each way, so one shown may be out of sight)
	function list:Seen(row)
		local i = row.at
		if not (i and self.painted[i] == row) then return false end
		local s = self.tops[i]
		return -s.y + s.h > (self.at or 0) and -s.y < (self.at or 0) + (self.h or 0)
	end
	-- the row painted for the entry whose identity is ident, if it is in view
	function list:RowOf(ident)
		for _, row in pairs(self.painted) do
			if row.ident == ident then return row end
		end
	end
	return list
end
