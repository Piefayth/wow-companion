-- List-owned display rows and slots. Only the viewport gets buttons.
-- Column widths span their table, even across section titles.
local Compendium = WowCompanionCompendium
local C, S, Row = HarvestChecklist, WC.Style, WC.Row
local P, List, Fmt = C.BookPlaces, C.BookListModel, C.BookFormat
local keyOf, ART = Fmt.keyOf, Fmt.ART
local ceil, floor, max, min = math.ceil, math.floor, math.max, math.min
local Rows = WC.Kept("WowCompanionCompendium/BookList")
Compendium.BookList = Rows
local host = Rows.host
local st = Rows._ or {
	rowPool = {}, headPool = {}, boxes = {}, painted = {}, charges = {},
	items = {}, stops = {}, slots = {}, slotOf = {}, lines = {}, runs = {},
	sel = 1, vscroll = 0, total = 0,
}
Rows._ = st
Rows.surfaces = Rows.surfaces or {}
local function top() return host and host.top() end
local function getReader() return host and host.getReader() end
local WELL_PAD = S.PANEL_PAD
-- Compact grid from Style. Leave the title band for the chevron and a body
-- line with one panel pad above and below for each ordinary row.
local ROW_H, HEAD_H = S.SIZE.row + 2 * WELL_PAD, S.SIZE.title + 2 * WELL_PAD
local LEAD, TAIL, UNDER = ROW_H + WELL_PAD, S.HEAD_H, S.CLEAR / 2
local COL_GAP = WELL_PAD + S.CLEAR
-- Home's tiles: a tile's height, its least width, the gap between tiles (as many across as fit, up
-- to five: their width the list's, st.tileW). A tile reads down its middle: the icon on the stone,
-- the need's name (two lines' room, never cut: a word too long for its tile has a short name, p.short),
-- the nearest's distance at its foot (none until known: the page's status says what it waits on)
-- Home's original five-column grid uses a heading-sized icon and three
-- heading heights per tile. At minimum width the inset is one panel pad.
local TILE = { h = 3 * HEAD_H, min = 3 * HEAD_H - 2 * WELL_PAD, gap = WELL_PAD, most = 5, icon = HEAD_H }
Rows.tileMin = TILE.min
-- Home's original 38% preview (240 to 360 wide) gives way to the grid
-- when fewer than three tiles fit. Each well needs its two panel pads.
function Rows.homeSplit(w)
	local rows = w - S.SEAM - 2 * WELL_PAD - floor(max(240, min(360, w * 0.38)))
	if rows < 2 * WELL_PAD + 3 * TILE.min + 2 * TILE.gap then return w end
	return rows
end
-- A tile's own art (Home's needs), made on the row that first shows one: a slab of the lighter
-- stone outlined in full bronze, the need's icon on the stone itself (no socket behind it: a box in
-- a box, the dark square behind icons the player names; visual critique r3), its selection
-- Ember (Style.lua)
local function tileArt(b)
	if b.art then return b.art end
	local art = { all = {} }
	art.slab = b:CreateTexture(nil, "BACKGROUND", nil, 1)
	art.slab:SetPoint("TOPLEFT", 1, -1)
	art.slab:SetPoint("BOTTOMRIGHT", -1, 1)
	S.Stone(art.slab, "claude")
	art.all[1] = art.slab
	local c = S.BRONZE
	for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
		{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
		local t = b:CreateTexture(nil, "BORDER")
		t:SetColorTexture(c[1], c[2], c[3], S.CONTAINER_LINE)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if side[3] then t:SetHeight(1) else t:SetWidth(1) end
		art.all[#art.all + 1] = t
	end
	b.art = art
	return art
end
function Rows.ident(stop)
	local i = st.stops[stop]
	return i and S.Ident(st.items, i)
end
-- the hold on a row, its answer awaited (Style.Charge; the page's one hold). The charges are kept by
-- row in the list's state: every painted row asks for its own, and the frame budget counts a field read
-- on a frame as a game call
local function setHold(b, hold, wait)
	local charge = st.charges[b]
	if not (hold or wait or charge) then return end
	if not charge then
		charge = S.Charge(b)
		st.charges[b] = charge
	end
	charge:Set(hold, wait)
end
local function bindRow(b)
	b.SetHold = setHold
	b:SetScript("OnMouseDown",function(self,button)
		if button=="RightButton" then
			local r=self.entry
			self.menuPage,self.menuIdent,self.menuMap,self.menuObject=top(),Rows.ident(self.stop),r and (r.map or r.zone),r and r.e and keyOf(r.e)
		end
	end)
	b:SetScript("OnEnter", function(self)
		if not WC.Mouse() then return end
		Rows.hover(self.stop)
		if not self.stop then Rows.rowTip(self) end
	end)
	b:SetScript("OnLeave", function(self)
		self.menuPage=nil
		if st.tipRow == self then Rows.rowTip(nil) end
		if self.stop and st.hoverAt == self.stop then Rows.hover(nil) end
	end)
	b:SetScript("OnClick", function(self, button)
		-- shift-clicked, the thing's link into the chat box the player has open
		local l = self.entry and self.entry.link
		local link = l and (l.hyperlink or l.item and "item:" .. l.item or l.spell and "spell:" .. l.spell or l.quest and "quest:" .. l.quest)
		if button == "LeftButton" and WC.ChatLink(link) then return end
		if not self.stop then return end
		if button == "RightButton" then
			local r=self.entry
			local valid=self.menuPage==top() and r and self.menuIdent==Rows.ident(self.stop) and self.menuMap==(r.map or r.zone) and self.menuObject==(r.e and keyOf(r.e))
			self.menuPage=nil
			if valid and host then host.onVerbMenu(self.entry, self) end
			return
		end
		-- a thing is selected (its preview follows it), a place is gone into
		if WC.Mouse() and self.entry.kind == "thing" then return Rows.choose(self.stop) end
		if host then host.onOpen(self.entry) end
	end)
	-- a double-click opens the thing its first click selected (the game runs this in place of OnClick
	-- for the second click); never a door's, whose first click already went in and left another row
	-- under the pointer
	b:SetScript("OnDoubleClick", function(self, button)
		if button ~= "LeftButton" or not WC.Mouse() or not self.stop then return end
		local it, ent = self.entry, top()
		if self.stop == st.sel and it and ent and Rows.ident(self.stop) == ent.cursor and it.kind == "thing" and it.dest and host then host.onOpenThing(it) end
	end)
end
local function makeRow(i)
	local b = WC.ChildFrame("Button", st.content, true)
	b.lit = S.Lamp(b)
	b.band = S.Band(b)
	b.band:SetPoint("TOPLEFT", 1, 0) -- inside its container's side lines
	b.band:SetPoint("BOTTOMRIGHT", -1, 0)
	-- the hairline under a row, as every list's (Style.lua)
	b.rule = S.Hairline(b, "BACKGROUND", 3)
	b.rule:SetPoint("BOTTOMLEFT", 10, 0)
	b.rule:SetPoint("BOTTOMRIGHT", -10, 0)
	b.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.14)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.chev = b:CreateTexture(nil, "OVERLAY")
	b.chev:SetSize(16, 16)
	b.chev:SetPoint("RIGHT", -8, 0)
	b.chev:SetAtlas("uitools-icon-chevron-right")
	b.chev:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3])
	b.right = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	b.right:SetJustifyH("RIGHT")
	b.right:SetWordWrap(false)
	b.name = b:CreateFontString(nil, "OVERLAY", S.FONT.row)
	b.name:SetJustifyH("LEFT")
	b.name:SetWordWrap(false)
	b.dot = b:CreateTexture(nil, "OVERLAY")
	b.dot:SetSize(9, 9)
	b.dot:SetPoint("LEFT", b.icon, "TOPRIGHT", -3, -1)
	if WC.HasAtlas(ART.mark) then b.dot:SetAtlas(ART.mark) end
	b:SetPushedTexture([[Interface\Buttons\WHITE8X8]])
	b:GetPushedTexture():SetVertexColor(0, 0, 0, 0.35)
	-- with the mouse, the faint hover every list's rows have (Style.RowHover); the lamp is the selection's
	S.RowHover(b)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	bindRow(b)
	st.rowPool[i] = b
	return b
end
local function makeHead(i)
	local f = WC.ChildFrame("Frame", st.content, true)
	f:SetHeight(HEAD_H)
	f.text = f:CreateFontString(nil, "OVERLAY", S.FONT.caps)
	f.text:SetJustifyH("LEFT")
	f.right = f:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	f.right:SetPoint("BOTTOMRIGHT", -28, 4) -- on the rows' values' edge
	f.line = WC.ChildFrame("Frame", f, true)
	f.line:SetHeight(16)
	f.line:SetAlpha(0.42)
	f.line:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
	f.line:SetPoint("RIGHT", f.right, "LEFT", -8, 0)
	S.VineLine(f.line, "Thin", false, true, true)
	st.headPool[i] = f
	return f
end
-- the view's height and the farthest the scroll goes (of the rows laid: those asking lay past it first)
function Rows.viewH() return max(1, st.scroll:GetHeight() or 1) end
function Rows.most() return max(0, st.total - Rows.viewH()) end

-- the row button of stop i, while it is painted
local function rowOf(i) return st.painted[i] end
Rows.DIM = { 0.55, 0.53, 0.5 }
Rows.UNSEEN = { 0.76, 0.73, 0.66 }
function Rows.words(it, map, x, y)
	if it.map == map and it.placed and not it.pending then
		if it.tile then
			local d = C.Book.Distance(it.placed, x, y)
			if d then return List.led(it, Fmt.yards(d)) end
		elseif it.distance or it.where then
			return List.led(it, Fmt.whereWords(it.placed, x, y))
		end
	end
end

local function rowAtlas(it)
	if it.atlas and WC.HasAtlas((S.Mark(it.atlas))) then return it.atlas end
end

local function paintRow(b, it, s, lit)
	local atlas = rowAtlas(it)
	local icon = atlas or it.icon or false
	local isFact = it.kind == "fact" and not s.group
	local size = it.tile and TILE.icon or isFact and S.FACT.iconSize or 24
	if b.shownIcon ~= icon or b.iconSize ~= size then
		b.iconSize = size
		b.shownIcon = icon
		S.Icon(b, b.icon, atlas or it.icon, atlas ~= nil, size)
	end
	-- an unseen thing (other players' claims alone): its name a little greyer, its icon fainter
	local unseen = (it.unseen or (it.e and it.e.unseen)) and true or false
	-- a thing keeps its words: only its verb says why it cannot act
	local fightOff = it.kind ~= "thing" and Row.Cant(it)
	local at = st.wordsAt
	b.words = at and Rows.words(it, at.map, at.x, at.y)
	local wordsRight
	if b.words and it.where then
		if s.group.mode > 1 and s.group.under == it.where then b.under = b.words
		else b.colFs[it.where]:SetText(b.words) end
	elseif b.words then wordsRight = b.words end
	local name, right = it.name or "", fightOff or b.under or wordsRight or it.right or ""
	local factKV = isFact and right ~= ""
	local dim = (it.quiet or Row.IsDim(it)) and "dim" or factKV and "factLabel" or unseen and "unseen" or "plain"
	if b.shownName ~= name then b.shownName = name b.name:SetText(name) end
	if it.placeholder and not fightOff then dim = "hint" end
	if b.shownDim ~= dim then
		b.shownDim = dim
		b.base = dim == "dim" and Rows.DIM or dim == "factLabel" and S.LABEL or dim == "unseen" and Rows.UNSEEN or dim == "hint" and S.FIELD_HINT or S.PARCHMENT
	end
	local rightTone = it.quiet and "dim" or (factKV or it.distance) and "value" or "caption"
	if b.shownRightTone ~= rightTone then
		b.shownRightTone = rightTone
		b.rightBase = rightTone == "value" and S.PARCHMENT or rightTone == "dim" and Rows.DIM or S.CAPTION
	end
	local rowAlpha = Row.IsDim(it) and S.DIM_ALPHA or 1
	if b.shownRowAlpha ~= rowAlpha then b.shownRowAlpha = rowAlpha b:SetAlpha(rowAlpha) end
	if b.shownUnseen ~= unseen then b.shownUnseen = unseen S.IconAlpha(b.icon, unseen and 0.6 or 1) end
	if b.shownRight ~= right then b.shownRight = right b.right:SetText(right) end
	b.dot:SetShown(it.mark and WC.HasAtlas(ART.mark) and not it.tile or false)
	Rows.setLit(b, lit)
end
-- a row lit or not: the lamp, its name in gold over its own colour; the search's field by its own
-- rim (Style.Field), its words bright
function Rows.setLit(b, on)
	on = on and true or false
	if b.isLit == on and b.litBase == b.base and b.litForm == b.form and b.litRight == b.rightBase then return end
	b.litRight = b.rightBase
	b.isLit, b.litBase, b.litForm = on, b.base, b.form
	local box, tile = b.form == "box", b.form ~= nil and b.form:find("^tile") ~= nil
	-- each kind its own state: a row the lamp and its name gold, the field its own rim and its
	-- words bright, a tile Ember alone (its name as at rest)
	b.lit:SetShown(on and not box and not tile)
	if b.field then b.field:Lit(on and box) end
	if tile and on and not b.ember then b.ember = S.Ember(b) end
	if b.ember then b.ember:SetShown(tile and on) end
	local c = (on and not tile) and (box and S.PARCHMENT or S.GOLD) or b.base or S.PARCHMENT
	b.name:SetTextColor(c[1], c[2], c[3], c[4] or 1)
	local right = on and not tile and S.PARCHMENT or b.rightBase or S.CAPTION
	b.right:SetTextColor(right[1], right[2], right[3], right[4] or 1)
	local arrow = on and S.GOLD or S.BRONZE
	b.chev:SetVertexColor(arrow[1], arrow[2], arrow[3])
end
-- a memo of the most recently used: a key used is kept, one unused through a whole generation is let
-- go; recall(m, k) its value, keep(m, k, v), turn(m) between lays (a generation ends there once it
-- holds n keys: never within a lay, so a list longer than n is measured once, its keys all in the
-- generation it made)
local function memo(n) return { n = n, now = {}, was = {}, count = 0 } end
local function keep(m, k, v)
	if m.now[k] == nil then m.count = m.count + 1 end
	m.now[k] = v
end
local function turn(m)
	if m.count >= m.n then m.was, m.now, m.count = m.now, {}, 0 end
end
local function recall(m, k)
	local v = m.now[k]
	if v == nil then
		v = m.was[k]
		if v ~= nil then keep(m, k, v) end
	end
	return v
end
-- the probes: words measured on font strings shown at no alpha (a hidden font string's wrapped height
-- is not one to trust, Style.List); the faces' sizes, which the interface's fonts may change, are in
-- every memo's key
local function probe(face)
	if not Rows.probes then
		Rows.probes = {}
		for _, f in ipairs({ "row", "caption", "caps" }) do
			local fs = st.content:CreateFontString(nil, "OVERLAY", S.FONT[f])
			fs:SetAlpha(0)
			fs:SetPoint("TOPLEFT")
			Rows.probes[f] = fs
		end
	end
	return Rows.probes[face]
end
-- words wrapped at w: their height; w 0: one line's width
function Rows.gauge(face, text, w)
	local fs = probe(face)
	if w == 0 then return fs:GetUnboundedStringWidthForText(text) end
	fs:SetWordWrap(true)
	fs:SetMaxLines(0)
	fs:SetWidth(w)
	fs:SetText(text)
	local h = fs:GetStringHeight()
	fs:SetText("")
	return h
end
-- Intrinsic width (w=0) or wrapped height. Share the same bounded
-- measurements between the row, its heading and the preview.
Rows.textMeasures = Rows.textMeasures or memo(4000)
-- the memo's key for words of face at w, the face's font as it is now (a caller measuring many words at
-- once, a long table's every value, reads it once)
local function fontKey(face, w)
	local path, size, flags = probe(face):GetFont()
	return face .. "\0" .. (path or "") .. "\0" .. (size or 0) .. "\0" .. (flags or "") .. "\0" .. w .. "\0"
end
local function measured(face, w, at, text)
	if (text or "") == "" then return 0 end
	local key = at .. text
	local n = recall(Rows.textMeasures, key)
	if not n then
		n = ceil(Rows.gauge(face, text, w))
		keep(Rows.textMeasures, key, n)
	end
	return n
end
function Rows.measureText(face, text, w) return measured(face, w, fontKey(face, w), text) end
-- the faces' fonts as they are now, in one string (a layout is laid for them)
local function fonts() return fontKey("row", 0) .. fontKey("caption", 0) .. fontKey("caps", 0) end
-- the room columns of widths w take beside a name (a column of width 0 is not laid: none)
local function colsWidth(w)
	local s = 0
	for _, x in ipairs(w) do if x > 0 then s = s + x + COL_GAP end end
	return s
end
-- the width of a name's longest word: the least room it is ever given beside columns (a word is
-- never cut, the player's photo); kept with the words' measures. at: the row face's key, when the
-- caller has it
local function longestWord(name, at)
	at = at or fontKey("row", 0)
	local key = at .. "\1" .. (name or "")
	local most = recall(Rows.textMeasures, key)
	if most then return most end
	most = 0
	for word in (name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("%S+") do
		most = max(most, measured("row", 0, at, word))
	end
	keep(Rows.textMeasures, key, most)
	return most
end

-- A moving distance owns the full range of Fmt.whereWords on the shared
-- yard scale. Allocate that same space for "finding", a spot and an area.
local distances = { S.COUNT_SAMPLE .. "-" .. S.YARD_SAMPLE, "within " .. S.YARD_SAMPLE,
	"roams, " .. S.YARD_SAMPLE, "somewhere near", "spot not known" }
local function metric(it, face, w, value)
	local size = Rows.measureText(face, value, w)
	if it.distance or it.where then
		for _, text in ipairs(distances) do
			size = max(size, Rows.measureText(face, List.led(it, text), w))
		end
	elseif it.rightSample then
		size = max(size, Rows.measureText(face, it.rightSample, w))
	end
	return size
end
function Rows.rowLead(it)
	local hasIcon = it.icon or rowAtlas(it)
	if it.kind == "fact" and not it.cols then
		return hasIcon and (S.FACT.padX + S.FACT.iconSize + S.PANEL_PAD) or S.FACT.padX
	end
	return hasIcon and LEAD or S.PANEL_PAD
end
function Rows.rowTail(it)
	if it.kind == "fact" and not it.cols then return S.FACT.padX end
	return TAIL
end

local function measureRow(it, s, W)
	if s.group then
		local lay = Rows.colRows(it, s.group, W)
		s.columns = lay
		local h = lay.nameH + 2 * WELL_PAD
		if lay.numsBelow then h = h + UNDER + lay.capH end
		if lay.underH > 0 then h = h + UNDER + lay.underH end
		return max(ROW_H, ceil(h))
	end
	local fact = it.kind == "fact"
	local room = max(1, W - Rows.rowLead(it) - Rows.rowTail(it))
	local name, right = it.name or "", it.right or ""
	local hasValue = right ~= "" or it.rightSample
	local face = fact and (right ~= "" or it.quiet) and "caption" or "row"
	local value = fact and "row" or "caption"
	local width = hasValue and metric(it, value, 0, right) + WELL_PAD or 0
	local base = fact and S.FACT.rowH or ROW_H
	if it.distance and not it.prefix then
		-- Lock plain distance rows to one right-aligned column (S.YARD_SAMPLE); never drop distance to line 2.
		s.two = false
		return base
	end
	s.two = Rows.measureText(face, name, 0) + width + 1 > room
	if not s.two then return base end
	local lines = hasValue and metric(it, value, room, right) + UNDER or 0
	return max(base, Rows.measureText(face, name, room) + lines + 2 * (fact and S.FACT.air or WELL_PAD))
end
-- A changed record can repaint directly while its measured height holds.
function Rows.replace(i, spec)
	local row = Row.Display(spec, st.items, i, st.rowsLaid.here)
	st.items[i] = row
	local s = st.slots[i]
	return s and measureRow(row, s, st.rowsLaid.W) ~= s.h, s ~= nil
end
-- each table's columns, shared by its heading and its rows (s.group): their widths (w), the column
-- that may go under the name (under: Where's), and the table's mode, the first whose names' room
-- holds every row's longest word: 1 every column beside the name; 2 Where under the name, the others
-- beside it; 3 the name over the whole row, the other columns on a line under it, Where under them.
-- A table runs from a heading with columns on under headings without (a profession's runs under the
-- first's Skill), so its rows lay out alike from run to run. Read as the layout comes to them:
-- layCols(items, W) is the reader, its to(i) reads through item i, and through the end of its
-- table when it is a table's (its widths are the whole table's)
local function layCols(items, W)
	local c = { j = 0, groups = {} }
	local rowAt, capAt = fontKey("row", 0), fontKey("caption", 0)
	local function close()
		local g = c.g
		if not g then return end
		local floor = g.floor
		local room = W - LEAD - TAIL
		local all = colsWidth(g.w)
		local nums = all - (g.under and (g.w[g.under] + COL_GAP) or 0)
		g.mode = room - all >= floor and 1 or (g.under and room - nums >= floor) and 2 or 3
	end
	-- the next item read
	local function step()
		c.j = c.j + 1
		local it = items[c.j]
		local g = c.g
		if (it.heading or it.note) and (it.cols or not g) then
			close()
			c.g = nil
			if it.cols then
				g = { w = {}, floor = 0 }
				c.g = g
				for j, title in ipairs(it.cols) do
					g.w[j] = measured("caption", 0, capAt, title)
					if title == P.WHERE then g.under = j end
				end
				c.groups[c.j] = g
			end
		elseif it.cols then
			if not g then
				g = { w = {}, floor = 0 }
				c.g = g
			end
			for j, v in ipairs(it.cols) do
				local width = j == it.where and metric(it, "caption", 0, v) or measured("caption", 0, capAt, v)
				if width > (g.w[j] or 0) then g.w[j] = width end
			end
			c.groups[c.j] = g
			local lw = longestWord(it.name, rowAt)
			if lw > g.floor then g.floor = lw end
		end
	end
	function c.to(i, pace)
		while c.j < i do step() end
		local g = c.groups[i]
		if not g or g.mode then return end
		while c.g == g and c.j < #items do
			step()
			if pace then pace() end
		end
		if c.g == g and c.j >= #items then
			close()
			c.g = nil
		end
	end
	return c
end
-- a row's columns as its section's mode lays them: { texts, w (those beside or under the name, the
-- others ""), nameRoom, nameH, numsBelow (the columns on a line under the name), under (the words
-- under the name: the row's own (it.under: words, never a column, so they never set a section's
-- mode), else Where's), underH, capH (a line of Small words) }
function Rows.colRows(it, g, W)
	local room = W - LEAD - TAIL
	local texts, w = {}, {}
	for j, x in ipairs(g.w) do
		local away = g.mode > 1 and j == g.under
		texts[j], w[j] = away and "" or (it.cols[j] or ""), away and 0 or x
	end
	local under = it.under or g.mode > 1 and g.under and it.cols[g.under] or ""
	local beside = g.mode == 3 and 0 or colsWidth(w)
	local nameRoom = max(1, room - beside)
	local lay = { texts = texts, w = w, nameRoom = nameRoom, numsBelow = g.mode == 3, under = under, capH = Rows.measureText("caption", "0", room) }
	lay.nameH = Rows.measureText("row", it.name or "", nameRoom)
	lay.underH = under ~= "" and metric(it, "caption", lay.numsBelow and room or nameRoom, under) or 0
	return lay
end
-- Lay a section title against the same right edge as its values. If the
-- title and labels collide, the title wraps above them, not behind them.
local function headSize(it, s, W, base)
	local face = it.note and "caption" or "caps"
	local text = it.note or it.heading:upper()
	local right = Rows.measureText("caption", it.right, 0)
	if s.group then
		local g = s.group
		right = colsWidth(g.w)
		if g.mode > 1 and g.under then right = right - g.w[g.under] - COL_GAP end
		right = max(0, right - COL_GAP)
	end
	local wide = max(1, W - 2 * WELL_PAD)
	local title = Rows.measureText(face, text, 0)
	s.headWidth = min(wide, title)
	local valueRoom = max(1, W - WELL_PAD - TAIL)
	s.valueWidth = min(right, valueRoom)
	s.headLift = right > 0 and 2 * WELL_PAD + title > W - TAIL - right
		and S.CLEAR + Rows.measureText("caption", s.group and "0" or it.right, valueRoom) or 0
	local gap = right > 0 and TAIL + right + WELL_PAD or 0
	s.vine = not it.note and title + 2 * WELL_PAD + 2 * S.VINE_CAP + gap <= W
	local high = Rows.measureText(face, text, wide)
	return base + s.headLift + max(0, high - Rows.measureText(face, "0", wide))
end
-- a frame's column font strings (f.colFs) set to texts at the widths w, right-aligned from the rows'
-- values' edge, each on y below the frame's top (or above its bottom); the leftmost's, or nil
local function setCols(f, texts, w, point, y)
	f.colFs = f.colFs or {}
	local x, left = TAIL, nil
	for j = w and #w or 0, 1, -1 do
		local fs = f.colFs[j]
		if not fs then
			fs = f:CreateFontString(nil, "OVERLAY", S.FONT.caption)
			fs:SetJustifyH("RIGHT")
			fs:SetWordWrap(false)
			f.colFs[j] = fs
		end
		fs:ClearAllPoints()
		if w[j] > 0 then
			fs:SetPoint(point, -x, y)
			fs:SetText(texts[j] or "")
			fs:Show()
			x, left = x + w[j] + COL_GAP, fs
		else
			fs:SetText("")
			fs:Hide()
		end
	end
	S.HideUnused(f.colFs, w and #w or 0)
	return left
end
-- A block: a non-stop item that is more than a line of words, drawn in a heading's frame: an item's
-- tooltip (it.tip: Core's block, Style.TipBlock) or, inside a container, the day's four bars (it.bars:
-- units by six hours on a 0 to 24 axis, each bar's count over it, an empty span a foot only).
-- The original sales panel has 44 units of plot, two caption lines plus
-- clearance at each end for the counts and hours.
local BLOCK_GAP = WELL_PAD - UNDER
local PLOT = ROW_H + COL_GAP
local BARS_H = PLOT + 2 * (2 * S.SIZE.caption + S.CLEAR)
function Rows.tipHigh(it, W) return S.TipHeight(it.tip, W, st.content) + BLOCK_GAP end
local function paintBlock(h, it, s)
	h.block = h.block or { bars = {}, counts = {}, hours = {} }
	local k = h.block
	for _, set in ipairs({ k.counts, k.hours }) do
		for _, r in ipairs(set) do r:Hide() end
	end
	if k.tip then k.tip:Hide() end
	for _, bar in ipairs(k.bars) do
		bar.foot:Hide()
		bar.body:Hide()
		bar.top:Hide()
	end
	if k.box then k.box:Hide() end
	if not (it.tip or it.bars) then return end
	local W = st.content:GetWidth()
	if it.tip then
		k.tip = k.tip or S.TipBlock(h)
		k.tip:Set(it.tip, 0, 0, W)
		return
	end
	k.box = k.box or S.Container(h)
	k.box:Set(0, 0, W, s.h - BLOCK_GAP)
	local function words(set, i, face)
		local fs = set[i]
		if not fs then
			fs = h:CreateFontString(nil, "OVERLAY", face)
			set[i] = fs
		end
		fs:ClearAllPoints()
		fs:Show()
		return fs
	end
	local most = 1
	for _, n in ipairs(it.bars) do most = max(most, n) end
	local x0, x1, base, tall = HEAD_H / 2, W - HEAD_H / 2, s.h - BLOCK_GAP - 2 * S.SIZE.caption, PLOT
	local wide = (x1 - x0) / #it.bars
	for i, n in ipairs(it.bars) do
		local bar = k.bars[i]
		if not bar then
			bar = { foot = h:CreateTexture(nil, "ARTWORK"), body = h:CreateTexture(nil, "ARTWORK"), top = h:CreateTexture(nil, "OVERLAY") }
			k.bars[i] = bar
		end
		local l, r = x0 + (i - 1) * wide + 3, x0 + i * wide - 3
		local high = floor(tall * n / most + 0.5)
		bar.foot:SetColorTexture(S.BRONZE[1] * 0.45, S.BRONZE[2] * 0.45, S.BRONZE[3] * 0.45, 1)
		bar.foot:ClearAllPoints()
		bar.foot:SetPoint("TOPLEFT", h, "TOPLEFT", l, -(base - 3))
		bar.foot:SetSize(r - l, 3)
		bar.foot:Show()
		bar.body:SetColorTexture(S.BRONZE[1] * 0.7, S.BRONZE[2] * 0.7, S.BRONZE[3] * 0.7, 1)
		bar.body:ClearAllPoints()
		bar.body:SetPoint("BOTTOMLEFT", h, "TOPLEFT", l, -base)
		bar.body:SetSize(r - l, max(1, high))
		bar.body:SetShown(high > 0)
		bar.top:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.8)
		bar.top:ClearAllPoints()
		bar.top:SetPoint("BOTTOMLEFT", bar.body, "TOPLEFT", 0, -1)
		bar.top:SetSize(r - l, 1)
		bar.top:SetShown(high > 0)
		local count = words(k.counts, i, S.FONT.caption)
		count:SetJustifyH("CENTER")
		count:SetPoint("BOTTOM", h, "TOPLEFT", (l + r) / 2, -(base - high - 4))
		count:SetText(tostring(n))
		local lit = n == most and S.PARCHMENT or S.CAPTION
		count:SetTextColor(lit[1], lit[2], lit[3], lit[4] or 1)
	end
	for i = 0, #it.bars do
		local hour = words(k.hours, i + 1, S.FONT.caption)
		hour:SetJustifyH("CENTER")
		hour:SetPoint("TOP", h, "TOPLEFT", x0 + i * wide, -(base + 5))
		hour:SetText(tostring(i * 24 / #it.bars))
		hour:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], 0.6)
	end
end
-- one item given its frame: a heading or a note, else a row or a tile
local function paintItem(it, s, nh, nr)
	local y = -(s.top - st.vscroll)
	if it.heading or it.note then
		local h = st.headPool[nh] or makeHead(nh)
		paintBlock(h, it, s)
		h.text:SetText(it.note or it.heading:upper())
		h.text:SetFontObject(it.note and S.FONT.caption or S.FONT.caps)
		h.text:SetWidth(s.headWidth or 0)
		h.text:SetPoint("BOTTOMLEFT", WELL_PAD, 4 + (s.headLift or 0))
		h.right:SetText(s.group and "" or it.right or "")
		h.right:SetWidth(s.valueWidth or 0)
		local tt, tw = it.cols or {}, s.group and s.group.w
		if s.group and s.group.mode > 1 and s.group.under then
			tt, tw = {}, {}
			for j, x in ipairs(s.group.w) do tt[j], tw[j] = j == s.group.under and "" or it.cols[j], j == s.group.under and 0 or x end
		end
		local titles = setCols(h, tt, tw, "BOTTOMRIGHT", 4)
		-- with no count the vine runs to the rows' edge; with one (or columns' titles), to a gap before it
		h.line:ClearAllPoints()
		h.line:SetPoint("LEFT", h.text, "RIGHT", WELL_PAD, 0)
		if titles then h.line:SetPoint("RIGHT", titles, "LEFT", -WELL_PAD, 0)
		elseif (it.right or "") == "" then h.line:SetPoint("RIGHT", h, "RIGHT", 0, 0)
		else h.line:SetPoint("RIGHT", h.right, "LEFT", -WELL_PAD, 0) end
		h.line:SetShown(s.vine)
		h:SetHeight(s.h)
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", st.content, "TOPLEFT", 0, y)
		h:SetPoint("TOPRIGHT", st.content, "TOPRIGHT", 0, y)
		h:Show()
		return
	end
	local b = st.rowPool[nr] or makeRow(nr)
	b.entry, b.stop, b.y = it, s.stop, -s.top
	b.line, b.col = s.line, s.col
	-- A link without a primary action still has its tooltip and Shift-click, not a button lamp.
	b:EnableMouse(s.stop ~= nil or it.link ~= nil)
	b:GetPushedTexture():SetAlpha(s.stop and 1 or 0)
	-- its form set only when it changes (a tile, a field, a passive fact, or an actionable row),
	-- its place only when it moved
	local isFact = it.kind == "fact" and not s.group
	local factKV = isFact and (it.right or "") ~= ""
	local lead = (it.tile or it.kind == "field" or s.group) and LEAD or Rows.rowLead(it)
	local form = it.tile and ("tile" .. st.tileW) or it.kind == "field" and "box" or s.group and "cols"
		or factKV and (s.two and "factKVTwo" or "factKV")
		or isFact and (s.two and "factTwo" or (it.quiet and "factDim" or "fact"))
		or s.two and "two" or "row"
	if b.form ~= form or b.lead ~= lead then
		b.form, b.lead, b.at = form, lead, nil
		local tile, box = it.tile and true or false, it.kind == "field" and true or false
		local art = tile and tileArt(b) or b.art
		if art then for _, t in ipairs(art.all) do t:SetShown(tile) end end
		if box and not b.field then b.field = S.Field(b) end
		if b.field then b.field:SetShown(box) end
		b.icon:ClearAllPoints()
		b.name:ClearAllPoints()
		b.right:ClearAllPoints()
		-- a tile's name is Small, a passive key-value fact's label is Small (Style.FACT) with Body
		-- value, an actionable row's name is Body with Small right words
		local two, cols = not tile and not box and not s.group and s.two and true or false, s.group ~= nil
		b.name:SetFontObject((tile or factKV or (isFact and it.quiet)) and S.FONT.caption or S.FONT.row)
		b.right:SetFontObject(factKV and S.FONT.row or S.FONT.caption)
		b.name:SetJustifyH(tile and "CENTER" or "LEFT")
		b.right:SetJustifyH(tile and "CENTER" or two and "LEFT" or "RIGHT")
		b.name:SetWordWrap(tile or two or cols)
		b.right:SetWordWrap(two)
		b.name:SetMaxLines(tile and 2 or (two or cols) and 0 or 1)
		b.right:SetMaxLines(two and 0 or 1)
		b.rule:SetShown(not tile and not box and not isFact)
		if tile then
			b:SetSize(st.tileW, TILE.h)
			b.icon:SetPoint("CENTER", b, "TOP", 0, -(12 + TILE.icon / 2))
			b.chev:Hide()
			b.name:SetPoint("TOPLEFT", 6, -(12 + TILE.icon + 8))
			b.name:SetPoint("BOTTOMRIGHT", -6, 24)
			b.right:SetPoint("BOTTOMLEFT", 8, 8)
			b.right:SetPoint("BOTTOMRIGHT", -8, 8)
		elseif cols then
			-- the name from the top, wrapped short of the columns (paintItem sets its right edge)
			b.icon:SetPoint("CENTER", b, "LEFT", LEAD / 2, 0)
			b.name:SetPoint("TOPLEFT", LEAD, -WELL_PAD)
		elseif isFact and two then
			b.icon:SetPoint("CENTER", b, "LEFT", S.FACT.padX + S.FACT.iconSize / 2, 0)
			b.name:SetPoint("TOPLEFT", lead, -S.FACT.air)
			b.name:SetPoint("TOPRIGHT", -S.FACT.padX, -S.FACT.air)
			b.right:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -S.FACT.wrapGap)
			b.right:SetPoint("TOPRIGHT", b.name, "BOTTOMRIGHT", 0, -S.FACT.wrapGap)
		elseif isFact then
			b.icon:SetPoint("CENTER", b, "LEFT", S.FACT.padX + S.FACT.iconSize / 2, 0)
			b.right:SetPoint("RIGHT", -S.FACT.padX, S.Line(S.SIZE.row))
			if factKV then
				b.name:SetPoint("LEFT", lead, S.Line(S.SIZE.row, S.SIZE.caption))
				b.name:SetPoint("RIGHT", b.right, "LEFT", -S.FACT.gap, -S.Baseline(S.SIZE.row, S.SIZE.caption))
			else
				b.name:SetPoint("LEFT", lead, S.Line(S.SIZE.row))
				b.name:SetPoint("RIGHT", -S.FACT.padX, S.Line(S.SIZE.row))
			end
		elseif two then
			-- the name over the whole row, the words under it, both wrapped
			b.icon:SetPoint("CENTER", b, "LEFT", LEAD / 2, 0)
			b.name:SetPoint("TOPLEFT", lead, -WELL_PAD)
			b.name:SetPoint("TOPRIGHT", -TAIL, -WELL_PAD)
			b.right:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -UNDER)
			b.right:SetPoint("TOPRIGHT", b.name, "BOTTOMRIGHT", 0, -UNDER)
		else
			b.icon:SetPoint("CENTER", b, "LEFT", LEAD / 2, 0)
			b.right:SetPoint("RIGHT", box and -HEAD_H or -TAIL, S.Line(S.SIZE.row, S.SIZE.caption))
			if box then b.name:SetPoint("LEFT", 12, S.Line(S.SIZE.row))
			else b.name:SetPoint("LEFT", lead, S.Line(S.SIZE.row)) end
			b.name:SetPoint("RIGHT", b.right, "LEFT", -8, S.Baseline(S.SIZE.row, S.SIZE.caption))
		end
		b.shownDim, b.shownIcon, b.shownRightTone = nil, nil, nil -- its icon and tones are the form's
	end
	local at = (it.tile and s.x or 0) .. " " .. y
	if b.at ~= at then
		b.at = at
		b:ClearAllPoints()
		if it.tile then
			b:SetPoint("TOPLEFT", st.content, "TOPLEFT", s.x, y)
		else
			b:SetPoint("TOPLEFT", st.content, "TOPLEFT", 0, y)
			b:SetPoint("TOPRIGHT", st.content, "TOPRIGHT", 0, y)
		end
	end
	-- the columns as the section's mode lays them (Rows.colRows): beside the name's first line, or on a
	-- line under the name; Where under the name (or under the columns' line), wrapped
	if s.group then
		local W = st.content:GetWidth()
		local lay = s.columns
		local colsY = lay.numsBelow and -(WELL_PAD + lay.nameH + UNDER) or -(WELL_PAD + S.SIZE.row - S.SIZE.caption)
		setCols(b, lay.texts, lay.w, "TOPRIGHT", colsY)
		b.name:SetPoint("TOPRIGHT", -(W - LEAD - lay.nameRoom), -WELL_PAD)
		b.right:ClearAllPoints()
		b.right:SetJustifyH("LEFT")
		b.right:SetWordWrap(true)
		b.right:SetMaxLines(0)
		local underY = -(WELL_PAD + lay.nameH + UNDER + (lay.numsBelow and lay.capH + UNDER or 0))
		b.right:SetPoint("TOPLEFT", LEAD, underY)
		b.right:SetPoint("TOPRIGHT", -(lay.numsBelow and TAIL or (W - LEAD - lay.nameRoom)), underY)
		b.under = lay.under
	else
		if b.colFs then S.HideUnused(b.colFs, 0) end
		b.under = nil
	end
	if not it.tile then
		b:SetHeight(s.h)
		-- a door's chevron; a thing's inside is its Open with the mouse, never a chevron to aim at
		b.chev:SetShown(s.stop ~= nil and it.kind == "door")
		b.rule:SetShown(it.kind ~= "field" and it.kind ~= "fact" and not s.last) -- none on passive facts or a run's last row
		b.rule:Fit()
	end
	-- a row of one line, read across from its name to its value, is banded every other one of its
	-- run; passive facts, multi-line rows, tiles and fields never (Style.Band, Style.FACT)
	b.band:SetShown(not it.tile and it.kind ~= "field" and it.kind ~= "fact" and not b.under and s.h <= ROW_H and s.nth ~= nil and s.nth % 2 == 0)
	paintRow(b, it, s, s.stop and s.stop == Rows.shownStop())
	local hold = host and host.getHold()
	setHold(b, hold and hold.ident == it.ident and hold or nil, it.action and it.action.wait)
	b:Show()
	local press = WC.Mouse() and s.stop and it.kind == "command" and Row.Action(it)
	if host then host.pressSurface(b, press and WC.RowAction(it, press, it.ident) or nil, st.scroll, it.ident) end
	if b.surface then Rows.surfaces[nr], b.surface.marker = b.surface, b end
	-- no hover light on a row that is no stop (a fact read, never a button) or on the field (its rim)
	local still = not s.stop or it.kind == "field" or Row.PointerLit(it)
	if b.noHover ~= still then
		b.noHover = still
		S.HoverRefresh(b)
	end
	if s.stop then st.painted[s.stop] = b end
end

-- Focus and lookahead share the same address for a painted link.
local function destination(it)
	if not it then return end
	local p = it.dest and it.dest.place
	if p then return p.kind=="thing" and p or nil end
	if it.spell then return C.BookPlaces.spell(it.spell) end
	if it.result then return C.BookPlaces.thing(it.key) end
	if it.e then return C.BookPlaces.thing(C.BookFormat.keyOf(it.e)) end
end
function Rows.focus()
	C.BookStore.focus(destination(st.items[st.stops[Rows.shownStop()]]))
end
local function viewport(first,last)
	local list = {}
	local function add(i)
		local p = destination(st.items[i])
		if p then list[#list+1] = p end
	end
	if first then
		for i=first,last do add(i) end
		add(first-1)
		add(last+1)
	end
	C.BookStore.follow("lookahead",1,list)
end
function Rows.beginViewport()
	if not st.rowPool[1] then st.pending = {} end
end
local function visibleSlot(s, at)
	return s and s.top + s.h > at and s.top < at + Rows.viewH()
end
-- The layout already owns all stops. Paint one new button per foreground
-- turn, or through the stop the controller just selected.
local function fill(through)
	if through and (st.painted[through] or not visibleSlot(st.slotOf[through], st.vscroll)) then return end
	while st.pending do
		local nr = st.rowPool.used + 1
		local s = st.pending[nr]
		paintItem(st.items[s.item], s, nil, nr)
		st.rowPool.used = nr
		if not st.pending[nr + 1] then st.pending = nil end
		if not through or s.stop == through then break end
	end
end
function Rows.pending() return st.pending ~= nil end
function Rows.reserve()
	if st.pending then
		fill()
		local pointed = Rows.pointerRow()
		Rows.hover(pointed and pointed.stop)
	else
		-- Allow a partial row at both edges while waiting for a list.
		local i = #st.rowPool + 1
		if i <= floor(Rows.viewH() / ROW_H) + 2 then makeRow(i):Hide() end
	end
end
function Rows.paint()
	local h = Rows.viewH()
	local lo, hi = st.vscroll, st.vscroll + h
	Rows.layTo(hi + 1, hi + h)
	local slots, items = st.slots, st.items
	-- A new page, scroll or reflow needs its entire viewport immediately.
	local pending = st.pending
	local filling = pending and (not pending.W or pending.W == st.rowsLaid.W and pending.page == top()
		and pending.query == top().query and st.paintedTop == lo and st.paintedHeight == h)
	st.pending = nil
	wipe(st.painted)
	st.fade:SetShown(hi < st.total - 1)
	-- The open run follows the completed ones.
	local boxes = 0
	local open = st.rowsLaid and st.rowsLaid.run
	if open then open.h = st.rowsLaid.y - open.top end
	for i = 1, #st.runs + (open and 1 or 0) do
		local run = st.runs[i] or open
		if run.top <= hi and run.top + run.h >= lo then
			boxes = boxes + 1
			st.boxes[boxes] = st.boxes[boxes] or S.Container(st.content)
			st.boxes[boxes]:Set(0, lo - run.top, st.rowsLaid.W, run.h)
		end
	end
	S.HideUnused(st.boxes, boxes)
	-- the first slot that may reach the window (slots are in order of their top)
	local a, z = 1, #slots
	while a < z do
		local m = floor((a + z) / 2)
		if slots[m].top + slots[m].h < lo then a = m + 1 else z = m end
	end
	local nr, nh = 0, 0
	local first,last
	for i = a, #slots do
		local s = slots[i]
		if s.top > hi then break end
		if s.top + s.h >= lo then
			local it = items[s.item]
			local nextSlot = slots[i + 1]
			if it.heading and nextSlot and nextSlot.top >= hi and s.top >= lo then break end
			if it.heading or it.note then nh = nh + 1 else nr = nr + 1 end
			first,last = first or s.item,s.item
			if filling and nr > 1 and not (it.heading or it.note or st.rowPool[nr]) then
				st.pending = st.pending or { W = st.rowsLaid.W, page = top(), query = top().query }
				st.pending[nr] = s
			else
				paintItem(it, s, nh, nr)
			end
		end
	end
	viewport(first,last)
	st.first, st.last, st.paintedTop, st.paintedHeight, st.mouse = first, last, lo, h, WC.Mouse()
	for i = nr + 1, st.rowPool.used or 0 do
		st.rowPool[i]:Hide()
		st.rowPool[i].stop, st.rowPool[i].entry = nil, nil
	end
	st.rowPool.used = min(nr, #st.rowPool)
	S.HideUnused(st.headPool, nh)
	st.content:SetHeight(h)
	-- rows dealt anew under a still pointer (a scroll, a list laid again) fire no OnEnter
	if host then host.onAttachSearch() end
	local pointed = Rows.pointerRow()
	Rows.hover(pointed and pointed.stop)
	Rows.rowTip(pointed)
end

-- the scroll set (kept within the list) and the rows painted for it
function Rows.setScroll(v)
	local h = Rows.viewH()
	Rows.layTo((v or 0) + h + 1)
	v = min(max(0, st.total - h), max(0, v or 0))
	if v == st.vscroll and next(st.painted) then return end
	st.vscroll = v
	Rows.paint()
end
function Rows.padStop()
	if visibleSlot(st.slotOf[st.sel], st.vscroll) then return st.sel end
end
-- Reveal a chosen action. A row taller than the viewport stays at its
-- readable position instead of alternating between its two ends.
local function inView(i)
	local s = i and st.slotOf[i]
	if not s then return end
	local h, at = Rows.viewH(), st.vscroll
	if s.h > h then
		if not visibleSlot(s, at) then Rows.setScroll(s.top > at and s.top or s.top + s.h - h) end
		return
	end
	local before = st.slots[s.item - 1]
	local topY = s.top
	if before and st.items[before.item].heading and s.h + before.h <= h then topY = before.top end
	if topY < at then Rows.setScroll(topY)
	elseif s.top + s.h > at + h then Rows.setScroll(s.top + s.h - h) end
end


Rows.kept = Rows.kept or setmetatable({}, { __mode = "k" })
-- Invalidate only cached layouts whose items reference itemID (never global wipe).
function Rows.invalidateItem(itemID)
	if not itemID then return end
	for specs, L in pairs(Rows.kept) do
		local hit = false
		for _, it in ipairs(L.items or {}) do
			if it.item == itemID or (it.link and it.link.item == itemID)
				or (it.tip and it.tip.item == itemID) or it.key == "item:" .. itemID then
				hit = true
				break
			end
		end
		if hit then Rows.kept[specs] = nil end
	end
end
-- the layout's tables as the list reads them (stops, slots...) from lay state L
local function useLay(L)
	st.rowsLaid = L
	st.stops, st.slots, st.slotOf, st.lines, st.runs, st.total, st.tileW = L.stops, L.slots, L.slotOf, L.lines, L.runs, L.y, L.tileW
end
-- the layout laid on, an item at a time, until enough(L) says it is far enough or every item is laid
local function layOn(enough,L,pace)
	L = L or st.rowsLaid
	if not L or L.done then return end
	local items, W = L.items, L.W
	-- its run (between headings, the field and the tiles) closed: its container's top and height
	local function close()
		local run = L.run
		if run then
			run.h = L.y - run.top
			L.runs[#L.runs + 1] = run
			L.lastRow.last = true
		end
		L.run = nil
	end
	while L.i < #items do
		if enough and enough(L) and not (items[L.i] and items[L.i].heading) then
			if L==st.rowsLaid then st.total = L.y end
			return
		end
		L.i = L.i + 1
		local i, it = L.i, items[L.i]
		-- Only our display at this exact position survives a reflow.
		if it.entries ~= items or it.index ~= i then
			it = Row.Display(C.BookStore.read(L.reader or getReader(),List.resolve,it), items, i, L.here)
			items[i] = it
		end
		L.cols.to(i, pace)
		local s = { item = i, group = L.cols.groups[i] }
		if it.heading or it.note then
			close()
			if L.tileCol > 0 then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
			-- a heading that opens the list has nothing over it to stand apart from: its words level
			-- with the preview's top (at HEAD_H the rows began 23 under the map beside them)
			s.top, s.h = L.y, it.tip and Rows.tipHigh(it, W) or it.bars and BARS_H
				or headSize(it, s, W, i == 1 and S.SUMMARY.headH or HEAD_H)
			L.y = L.y + s.h
		else
			if Row.IsStop(it) then
				L.stops[#L.stops + 1] = i
				s.stop = #L.stops
			end
			if it.tile then
				close()
				if L.tileCol == 0 then L.line = L.line + 1 L.tileLine = L.line end
				s.top, s.h, s.x = L.y, TILE.h, L.tileCol * (L.tileW + TILE.gap)
				s.line, s.col = L.tileLine, L.tileCol + 1
				L.tileCol = L.tileCol + 1
				if L.tileCol >= L.perLine then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
			else
				if L.tileCol > 0 then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
				if s.stop then L.line = L.line + 1 end
				local fact = it.kind == "fact"
				if it.kind == "field" or fact then close()
				elseif not L.run then
					if L.slots[#L.slots] and items[L.slots[#L.slots].item].kind == "field" then L.y = L.y + WELL_PAD end
					L.run = { top = L.y, rows = 0 }
				end
				-- its place in its run, for the bands (passive facts stand outside containers and bands)
				if L.run then
					L.run.rows = L.run.rows + 1
					s.nth = L.run.rows
				end
				local rh = it.kind == "field" and ROW_H or measureRow(it, s, W)
				s.top, s.h, s.line, s.col = L.y, rh, L.line, 1
				L.y = L.y + rh
				if it.kind ~= "field" and not fact then L.lastRow = s end
			end
			if s.stop then
				L.slotOf[s.stop] = s
				local on = rawget(L.lines, s.line)
				if not on then on = {} rawset(L.lines, s.line, on) end
				on[#on + 1] = s
			end
		end
		L.slots[#L.slots + 1] = s
		if pace then pace() end
	end
	close()
	if L.tileCol > 0 then L.y = L.y + TILE.h + TILE.gap L.tileCol = 0 end
	L.done = true
	if L==st.rowsLaid then st.total = L.y end
end
-- laid past y (every item whose top is above it), to stop i, to the end
function Rows.layTo(y, ahead)
	layOn(function(L)
		return L.y > y and L.tileCol == 0 and (not ahead or L.y > ahead or L.items[L.i + 1].resolve)
	end)
end
function Rows.layStop(i) layOn(function(L) return #L.stops >= i end) end
function Rows.layAll() layOn(nil) end
-- a line's stops, laid to when first asked (the cursor's step down)
local LINE = { __index = function(_, l)
	local L = st.rowsLaid
	if type(l) == "number" and l > L.line or (l == L.line and L.tileCol > 0) then
		layOn(function() return L.line > l and L.tileCol == 0 end)
		return rawget(L.lines, l)
	end
end }
-- the items laid out anew from the top, as far as the view and the scroll ask
local function layout(items, reader)
	turn(Rows.textMeasures)
	local W = st.content:GetWidth()
	-- the grid's edges are the containers' and the field's (it stood 6 inside them), its tiles sharing
	-- the whole width (whole-unit tiles left what was over at the right: Home's list stood further from
	-- its right edge than its left, the player, 2026-12-10)
	local perLine = max(1, min(TILE.most, floor((W + TILE.gap) / (TILE.min + TILE.gap))))
	return { items = items, W = W, i = 0, y = 0, line = 0, tileCol = 0, tileLine = 0, perLine = perLine,
		tileW = (W - (perLine - 1) * TILE.gap) / perLine, here = top().place.id, fonts = fonts(),
		combat = WC.InCombat(), cols = layCols(items, W), stops = {}, slots = {},
		slotOf = {}, lines = setmetatable({}, LINE), runs = {}, reader = reader }
end
-- Prepare a private layout. A newer query or page can discard it at
-- any yield without affecting the current cursor, slots or buttons.
local function stage(specs,pace,reader)
	if not (st.content and host and host.isPageVisible()) then return end
	local items = Row.Slots(specs,pace)
	local L = layout(items, reader or C.BookStore.reader())
	local hi = Rows.viewH()+1
	layOn(function() return L.y>hi and L.tileCol==0 end,L,pace)
	return L
end
function Rows.stage(specs,pace,reader)
	Rows.kept[specs] = stage(specs,pace,reader)
end
function Rows.layRows(specs)
	if specs then
		st.lastSpecs = specs
		st.items = Row.Slots(specs)
	end
	local L = layout(st.items)
	useLay(L)
	if specs or st.lastSpecs then Rows.kept[specs or st.lastSpecs] = L end
	Rows.layTo(st.vscroll + Rows.viewH() + 1)
	st.vscroll = min(st.vscroll, Rows.most())
	Rows.paint()
end

local function kept(specs, ent)
	local k = Rows.kept[specs]
	if k and k.W == st.content:GetWidth() and k.fonts == fonts() and k.combat == WC.InCombat() and k.here == ent.place.id then
		return k
	end
end

-- Find the same record after a reorder. A mouse list starts unselected.
local function selection(L, ent, pace)
	local mouse = WC.Mouse()
	if mouse and not ent.cursor or ent.row == 0 then return 0 end
	local want = max(1, ent.row or 1)
	layOn(function() return #L.stops >= want end, L, pace)
	if #L.stops == 0 then return 0 end
	want = min(want, #L.stops)
	if ent.cursor and S.Ident(L.items,L.stops[want]) ~= ent.cursor then
		local i = 1
		while true do
			if i > #L.stops then
				if L.done then
					if mouse then return 0 end
					break
				end
				layOn(function() return #L.stops >= i end,L,pace)
			elseif S.Ident(L.items,L.stops[i]) == ent.cursor then
				want = i
				break
			else
				i = i + 1
				if pace then pace() end
			end
		end
	end
	if not ent.cursor and not visibleSlot(L.slotOf[want], st.restoreScroll or st.vscroll)
		or mouse and Row.PointerLit(L.items[L.stops[want]]) then return 0 end
	return want
end

function Rows.prepare(specs, ent, reader, pace)
	local L = kept(specs, ent)
	if not L then L = stage(specs, pace, reader) end
	if not L then return end
	-- A layout already on screen belongs to input. Never suspend while changing it.
	if L == st.rowsLaid then return L.items, Rows.shownItem(), nil, #L.stops>0 end
	Rows.kept[specs] = nil
	local hi = (st.restoreScroll or st.vscroll) + Rows.viewH() + 1
	layOn(function() return L.y>hi and L.tileCol==0 end,L,pace)
	local stop = selection(L, ent, pace)
	Rows.kept[specs] = L
	return L.items, L.items[L.stops[stop]], stop, #L.stops>0
end

function Rows.show(specs, ent, prepared, stop)
	local moved = st.wordsAt
	st.wordsAt = nil
	st.lastSpecs = specs
	local k = kept(specs, ent)
	if k then
		k.reader = nil
		if k == st.rowsLaid and st.items == k.items and not moved and st.mouse == WC.Mouse()
			and st.paintedTop == st.vscroll and st.paintedHeight == Rows.viewH() then
			viewport(st.first,st.last)
			host.onAttachSearch()
			Rows.rowTip(Rows.pointerRow())
		else
			st.items = k.items
			useLay(k)
			Rows.layTo(st.vscroll + Rows.viewH() + 1)
			st.vscroll = min(st.vscroll, Rows.most())
			Rows.paint()
		end
	else
		Rows.layRows(specs)
	end
	st.sel = prepared == st.items and stop or selection(st.rowsLaid, ent)
	if st.pending then fill(st.sel) end
	if st.sel > 0 then ent.row, ent.cursor = st.sel, Rows.ident(st.sel) end
	local pointed = Rows.pointerRow()
	st.hoverAt = pointed and pointed.stop
	local lit = Rows.shownStop()
	for stop, b in pairs(st.painted) do Rows.setLit(b, stop == lit) end
	if st.restoreScroll then
		Rows.setScroll(st.restoreScroll)
		st.restoreScroll = nil
	end
	if st.sel > 0 and not WC.Mouse() and not visibleSlot(st.slotOf[st.sel], st.vscroll) then inView(st.sel) end
end
-- Include tooltip-only rows in pointer lookup, never in the stop list.
function Rows.pointerRow()
	local surface = WC.Pointed(Rows.surfaces)
	return surface and surface.marker or WC.Pointed(st.rowPool)
end
-- A pooled row can change records without a pointer event. The tooltip
-- belongs to the pointed frame and its current link, not to its pool slot.
function Rows.rowTip(row)
	local link = row and row.entry and row.entry.link
	local kind = link and (link.item and "item" or link.quest and "quest")
	local id = kind and (link.hyperlink or link[kind])
	if st.tipRow == row and st.tipKind == kind and st.tipID == id then return end
	if st.tipRow and GameTooltip:IsOwned(st.tipRow) then GameTooltip:Hide() end
	st.tipRow, st.tipKind, st.tipID = kind and row, kind, id
	if not id then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if link.hyperlink then GameTooltip:SetHyperlink(link.hyperlink)
	elseif kind == "item" then GameTooltip:SetItemByID(id)
	else GameTooltip:SetHyperlink(("quest:%d"):format(id)) end
	GameTooltip:Show()
end
-- the stop under the pointer that the lamp and the preview show, if it is such a row
function Rows.overStop()
	local i = st.hoverAt
	return WC.Mouse() and i and Row.PointerLit(st.items[st.stops[i] or 0]) and i or nil
end
-- the stop the preview shows: the door or command under the pointer, else the selection
function Rows.shownStop() return Rows.overStop() or st.sel end
-- The row under the pointer: its tooltip; a record only the faint hover light (Style.RowHover), a door
-- or command the lamp and the preview.
function Rows.hover(i)
	Rows.rowTip(rowOf(i))
	local was = Rows.shownStop()
	st.hoverAt = i
	local now = Rows.shownStop()
	if now == was then return end
	local left, came = rowOf(was), rowOf(now)
	if left then Rows.setLit(left, false) end
	if came then Rows.setLit(came, true) end
	if host then host.onDrawShown() end
end
function Rows.choose(i)
	if i then Rows.layStop(i) end
	if not i or i < 0 or i > #st.stops then return end
	local was = rowOf(Rows.shownStop())
	if was then Rows.setLit(was, false) end
	st.sel = i
	if not WC.Mouse() then inView(i) end
	if st.pending then fill(i) end
	local b = rowOf(Rows.shownStop())
	if b then Rows.setLit(b, true) end
	if host then host.onAnchor(b) end
	local ent = top()
	ent.cursor, ent.row = Rows.ident(i), i
	if host then host.onDrawShown() end
end

local function bindScroll()
	st.scroll:SetScript("OnMouseWheel", function(_, delta)
		WC.Input()
		Rows.setScroll(st.vscroll - delta * ROW_H)
	end)
end
function Rows.build(parent)
	st.scroll = CreateFrame("ScrollFrame", nil, parent)
	st.content = CreateFrame("Frame", nil, st.scroll)
	st.content:SetSize(1, 1)
	st.scroll:SetScrollChild(st.content)
	st.scroll:EnableMouseWheel(true)
	bindScroll()
	-- rows running on under the list's foot fade into it (at Medium Home's tiles were cut through
	-- with no sign of more)
	st.fade = CreateFrame("Frame", nil, st.scroll) -- the scroll's own: gone with it (the Map)
	st.fade:SetPoint("BOTTOMLEFT", st.scroll, "BOTTOMLEFT")
	st.fade:SetPoint("BOTTOMRIGHT", st.scroll, "BOTTOMRIGHT")
	st.fade:SetHeight(24)
	st.fade:SetFrameLevel(st.scroll:GetFrameLevel() + 10)
	st.fade.art = st.fade:CreateTexture(nil, "OVERLAY")
	st.fade.art:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	st.fade.art:SetAllPoints()
end
function Rows.bind(callbacks)
	host = callbacks
	Rows.host = callbacks
end
function Rows.setShown(shown) st.scroll:SetShown(shown) end
function Rows.layout(left, wellPad, bottomReserve, shift)
	st.scroll:ClearAllPoints()
	st.scroll:SetPoint("TOPLEFT", wellPad, -wellPad)
	st.scroll:SetPoint("BOTTOMRIGHT", shift, "BOTTOMLEFT", left - wellPad, wellPad + bottomReserve)
	st.content:SetWidth(max(1, left - 2 * wellPad))
end
function Rows.clear(items)
	st.pending = nil
	st.items = items
	st.stops, st.sel, st.hoverAt = {}, 0, nil
	Rows.rowTip(nil)
	C.BookStore.follow("lookahead", 1, {})
	C.BookStore.focus(nil)
	wipe(st.painted)
end
function Rows.items() return st.items end
function Rows.stops() return st.stops end
function Rows.selected() return st.sel end
function Rows.scroll() return st.vscroll end
function Rows.hoverAt() return st.hoverAt end
function Rows.clearHover() st.hoverAt = nil end
function Rows.setRestoreScroll(v) st.restoreScroll = v end
function Rows.resetScroll(restore) st.vscroll, st.restoreScroll = 0, restore end
function Rows.shownItem() return st.items[st.stops[Rows.shownStop()] or 0] end
function Rows.selectedItem() return st.items[st.stops[st.sel] or 0] end
function Rows.padItem() return st.items[st.stops[Rows.padStop() or 0]] end
function Rows.painted() return st.painted end
function Rows.paintedSelected() return st.painted[st.sel] end
function Rows.paintedForItem(index) local s = st.slots[index]; return s and st.painted[s.stop] end
function Rows.paintedByIdent(ident)
	for _, b in pairs(st.painted) do if b.entry.ident == ident then return b end end
end
function Rows.paintedField()
	for _, b in pairs(st.painted) do if b.entry.kind == "field" and b.entry.asked then return b end end
end
function Rows.slots() return st.slots end
function Rows.slotOf() return st.slotOf end
function Rows.runs() return st.runs end
function Rows.laid() return st.rowsLaid end
function Rows.pool() return st.rowPool end
function Rows.heads() return st.headPool end
function Rows.scrollFrame() return st.scroll end
function Rows.contentFrame() return st.content end
function Rows.tipRow() return st.tipRow end
function Rows.wordsMoved(map, x, y)
	for _, b in ipairs(st.rowPool) do
		local it = b:IsVisible() and b.entry
		if it then
			local words = Rows.words(it, map, x, y)
			if words and words ~= (b.words or it.where and it.cols[it.where] or it.right) then return true end
		end
	end
	return false
end
for _, row in ipairs(st.rowPool) do bindRow(row) end
if st.scroll then bindScroll() end
local wrap = WC.Perf.Wrap
Rows.layRows = wrap("Compendium rows", Rows.layRows)
Rows.paint = wrap("Compendium paint", Rows.paint)
Rows.choose = wrap("Compendium choose", Rows.choose)

-- Walk reading passages by one row, tile grids by line and column.
function Rows.move(dx, dy)
	local cur = st.slotOf[st.sel]
	if dy ~= 0 then
		local best, bd
		if cur then
			for _, s in ipairs(st.lines[cur.line + dy] or {}) do
				local d = math.abs(s.col - cur.col)
				if not bd or d < bd then best, bd = s, d end
			end
		else
			-- While reading between actions, the first action in the
			-- direction of travel is the next possible cursor.
			-- (down: laid on until one comes; up: those above the view are laid already)
			local i = dy > 0 and 1 or #st.stops
			while i >= 1 do
				if i > #st.stops then Rows.layStop(i) end
				local s = st.slotOf[i]
				if not s then break end
				if dy > 0 and s.top + s.h > st.vscroll or dy < 0 and s.top < st.vscroll + Rows.viewH() then best = s; break end
				i = i + dy
			end
		end
		Rows.layTo(st.vscroll + Rows.viewH() + min(ROW_H, Rows.viewH()) + 1)
		local at = max(0, min(Rows.most(), st.vscroll + dy * min(ROW_H, Rows.viewH())))
		-- If both actions fit together, one press reveals the next without skipping any text.
		-- Across a longer passage, read toward it one row at a time.
		if best and (visibleSlot(best, st.vscroll) or (visibleSlot(cur, st.vscroll)
			and max(cur.top + cur.h, best.top + best.h) - min(cur.top, best.top) <= Rows.viewH())) then
			return Rows.choose(best.stop)
		end
		if at ~= st.vscroll then
			if not visibleSlot(cur, at) and top().row ~= 0 then Rows.choose(0) end
			Rows.setScroll(at)
			-- Stop on a newly exposed action once all of it fits; never
			-- jump another screen over prose to reveal its far edge.
			if best and best.top >= at and best.top + best.h <= at + Rows.viewH() then Rows.choose(best.stop) end
		end
		return
	end
	for _, s in ipairs(cur and st.lines[cur.line] or {}) do
		if s.col == cur.col + dx then Rows.choose(s.stop); return true end
	end
end
function Rows.retext(map, x, y)
	if map and x then st.wordsAt = { map = map, x = x, y = y } end
	for _, b in ipairs(st.rowPool) do
		if b:IsVisible() and b.entry then paintRow(b, b.entry, st.slots[b.entry.index], b.isLit) end
	end
end
