-- One item's prices over time, one house at a time: the window's one chart part (the window
-- design, 2.2, player/research/window-information-design-2026-12-04.md), drawn small as a page's
-- preview and whole as the Chart level, and beside Auction's ladder. A dot is a read of the house
-- (its cheapest each, from a scan, snapshot or listing check); nothing joins two dots, since a line across the time
-- between reads is a price nobody saw (a read that found none listed draws no dot, so it shows as a
-- gap). Under them, how many left at each read, on the same time axis. A price line across (an
-- asking price, a buy price), a time cursor on a read. The range eases from one span to the next
-- (a target and a current, as the Compendium's map camera does), nothing running at rest.
--
-- WC.ChartLayout(reads, from, to, line, w, h, strip) -> the drawing, pure (tools/test_chart.py):
--   reads { { t, low (nil: none listed), gone }, ... } oldest first; from, to the times shown; line
--   a price or nil; w, h the plot's size; strip the height of the strip of what left (0: none).
--   { dots = { { x, y, t } }, bars = { { x, h } }, ticks = { { y, value } }, lineY, lo, hi }:
--   every dot and bar of a read inside [from, to]; the prices' scale from the dots in range and the
--   line, a little room above and below; ticks at its bottom, middle and top.
-- WC.Chart(parent) -> chart: chart:Plot(reads, line, cursor, span, now, eased) draws them, once
-- (cursor: the selected read, its dot lit and a line down through it; span: the span shown up to now, nil
-- for all the reads, eased or at once; a Plot then a Range drew every chart twice, the Compendium's
-- page pushes 7 ms, 2026-12-05); chart:Words(text) the words shown when nothing is in range.
local S = WC.Style

local PAD = 0.1 -- the share of the prices' span left above and below them
local DOT = 6 -- a read; the newest larger and bright

-- Add an observed lowest buyout to this draw, never to the scan history.
function WC.ChartQuote(reads, look, house, id)
	if not (look and look.house == house and look.id == id and look.at and not look.partial) then return end
	local first = look.rows and look.rows[1]
	local last = reads[#reads]
	if first and first.each and first.each > 0 and (not last or last.t < look.at or (last.t == look.at and last.low ~= first.each)) then
		reads[#reads+1] = { t = look.at, low = first.each, live = true }
	end
end

function WC.ChartLayout(reads, from, to, line, w, h, strip)
	local out = { dots = {}, bars = {}, ticks = {} }
	if to <= from or w <= 0 or h <= strip then return out end
	local lo, hi, most = nil, nil, 0
	for _, r in ipairs(reads) do
		if r.t >= from and r.t <= to then
			if r.low then lo, hi = math.min(lo or r.low, r.low), math.max(hi or r.low, r.low) end
			most = math.max(most, r.gone or 0)
		end
	end
	if line then lo, hi = math.min(lo or line, line), math.max(hi or line, line) end
	if not lo then return out end
	if hi == lo then lo, hi = lo * 0.9, hi * 1.1 + 1 end
	local pad = (hi - lo) * PAD
	lo, hi = math.max(0, lo - pad), hi + pad
	out.lo, out.hi = lo, hi
	local function x(t) return (t - from) / (to - from) * w end
	local function y(v) return strip + (v - lo) / (hi - lo) * (h - strip) end
	for _, r in ipairs(reads) do
		if r.t >= from and r.t <= to then
			if r.low then out.dots[#out.dots + 1] = { x = x(r.t), y = y(r.low), t = r.t, read = r } end
			if strip > 0 and most > 0 and (r.gone or 0) > 0 then
				out.bars[#out.bars + 1] = { x = x(r.t), h = math.max(1, r.gone / most * (strip - 2)) }
			end
		end
	end
	for i = 0, 2 do
		local v = lo + (hi - lo) * i / 2
		out.ticks[#out.ticks + 1] = { y = y(v), value = v }
	end
	if line then out.lineY = y(line) end
	return out
end

-- a price as an axis says it: 12,340g, 132g, 95.3g, 1.8g, 85s, 40c: one unit, the game's own letters
-- for it, never a made-up one ("12kg" read as kilograms). From a hundred gold the tenths go, and
-- thousands are grouped as the game groups them. The axis makes the room its widest label needs
-- (GUTTER below): "131.7g" once ran out past the chart's frame (the player's photo, 2026-12-06).
local function short(c)
	if c >= 999500 then
		local g = tostring(math.floor(c / 10000 + 0.5))
		local grouped = g:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
		return grouped .. "g"
	end
	if c >= 10000 then return ("%.1fg"):format(c / 10000) end
	if c >= 100 then return ("%ds"):format(c / 100) end
	return ("%dc"):format(c)
end
WC.ChartLabel = short
local GUTTER, GUTTER_PAD = 44, 8 -- the least room left of the plot for the axis' labels; a label's clearance from the frame

local EASE = 12 -- how quickly the range comes to its target, a second's share (exponential)
local STRIP = 28 -- the strip of what left, under the prices on the same time axis

function WC.Chart(parent)
	local c = CreateFrame("Frame", nil, parent)
	local back = c:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.35)
	-- a thin bronze frame closes the plot, so it sits in the page's structure
	for i, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local r = c:CreateTexture(nil, "BORDER")
		r:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.55)
		r:SetPoint(edge[1])
		r:SetPoint(edge[2])
		if i <= 2 then r:SetHeight(1) else r:SetWidth(1) end
	end
	local plot = CreateFrame("Frame", nil, c)
	plot:SetPoint("TOPLEFT", GUTTER, -12) -- the axis' top label, centred on the plot's top, Style.CLEAR under the frame
	c.gutter = GUTTER
	plot:SetPoint("BOTTOMRIGHT", -10, 24)
	local function text(justify)
		local fs = c:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		fs:SetJustifyH(justify)
		return fs
	end
	local words = text("CENTER")
	words:SetPoint("CENTER", plot)
	local left, right = text("LEFT"), text("RIGHT")
	left:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -5) -- clear of the volume bars over it
	right:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -5)
	-- the price line's own price, in gold in the axis' gutter on its line: never over the dots
	local tag = c:CreateFontString(nil, "OVERLAY", S.FONT.caps)
	tag:SetJustifyH("RIGHT")
	local ticks = {}
	for i = 1, 3 do ticks[i] = text("RIGHT") end
	local pool, n = {}, 0
	local function rect(x, y, w, h, rgb, a, layer)
		n = n + 1
		local t = pool[n]
		if not t then
			t = plot:CreateTexture()
			pool[n] = t
		end
		t:SetDrawLayer(layer or "BORDER")
		t:SetColorTexture(rgb[1], rgb[2], rgb[3], a)
		t:SetSize(math.max(1, w), math.max(1, h))
		t:ClearAllPoints()
		t:SetPoint("BOTTOMLEFT", x, y)
		t:Show()
	end

	local reads, line, cursor, say = {}, nil, nil, "No prices read yet."
	local from, to, goal -- the range shown, and where it is going ({ from, to })
	local visible, inspect, pointed
	local function sample()
		local x, y = GetCursorPosition()
		local scale, leftEdge, bottom = plot:GetEffectiveScale(), plot:GetLeft(), plot:GetBottom()
		local read
		if visible and leftEdge and bottom then
			x, y = x / scale - leftEdge, y / scale - bottom
			for i = #visible, 1, -1 do
				local d = visible[i]
				if math.abs(x - d.x) <= d.radius and math.abs(y - d.y) <= d.radius then read = d.read; break end
			end
		end
		if pointed ~= read then pointed = read; inspect(c, read) end
	end
	local function leave()
		plot:SetScript("OnUpdate", nil)
		if pointed then pointed = nil; inspect(c, nil) end
	end
	local function enter()
		if inspect then plot:SetScript("OnUpdate", sample); sample() end
	end
	function c:Inspect(callback)
		if inspect == callback then return end
		leave()
		inspect = callback
		plot:EnableMouse(callback ~= nil)
		plot:SetScript("OnEnter", callback and enter)
		plot:SetScript("OnLeave", callback and leave)
		plot:SetScript("OnHide", callback and leave)
		if callback and plot:IsVisible() and plot:IsMouseOver() then enter() end
	end
	local draw
	function draw()
		for i = 1, n do pool[i]:Hide() end
		n, visible = 0, nil
		local w, h = plot:GetWidth(), plot:GetHeight()
		if not from or w <= 0 then return end
		local lay = WC.ChartLayout(reads, from, to, line, w, h, STRIP)
		local has = #lay.dots > 0
		words:SetShown(not has)
		words:SetText(say)
		for i, t in ipairs(ticks) do
			local k = lay.ticks[i]
			-- a tick the line's price would overlap gives way to it
			t:SetShown(has and k ~= nil and not (lay.lineY and math.abs(k.y - lay.lineY) < 12))
			if k then
				t:ClearAllPoints()
				t:SetPoint("RIGHT", plot, "BOTTOMLEFT", -4, k.y)
				t:SetText(short(k.value))
				rect(0, k.y, w, 1, S.BRONZE, 0.14)
			end
		end
		left:SetText(date("%b %d", from) or "")
		right:SetText(to >= time() - 600 and "now" or date("%b %d", to) or "")
		-- what left, a second series in a cooler tone
		for _, b in ipairs(lay.bars) do rect(b.x - 1, 0, 3, b.h, S.VOLUME, 0.7, "ARTWORK") end
		tag:SetShown(lay.lineY ~= nil)
		if lay.lineY then
			rect(0, lay.lineY - 0.5, w, 1, S.GOLD, 1, "ARTWORK")
			tag:ClearAllPoints()
			tag:SetPoint("RIGHT", plot, "BOTTOMLEFT", -4, lay.lineY)
			tag:SetText(short(line))
		end
		-- the plot gives its labels the room the widest of them needs: laid again at the new width
		-- (its OnSizeChanged) when that is not the room it has
		local need = GUTTER
		for i, t in ipairs(ticks) do
			if lay.ticks[i] then need = math.max(need, math.ceil(t:GetStringWidth()) + 4 + GUTTER_PAD) end
		end
		if lay.lineY then need = math.max(need, math.ceil(tag:GetStringWidth()) + 4 + GUTTER_PAD) end
		if need ~= c.gutter then
			c.gutter = need
			plot:SetPoint("TOPLEFT", need, -12)
			return draw()
		end
		local newest = lay.dots[#lay.dots]
		for _, d in ipairs(lay.dots) do
			local lit = cursor == d.read or (not cursor and d == newest)
			local size = lit and DOT + 2 or DOT
			d.radius = size / 2
			rect(d.x - size / 2, d.y - size / 2, size, size, lit and S.HEAD or { 0.82, 0.62, 0.36 }, 1, "OVERLAY")
			if cursor == d.read then rect(d.x, 0, 1, h, S.HEAD, 0.5, "ARTWORK") end
		end
		visible = lay.dots
	end
	local function ease(_, dt)
		if not goal then
			c:SetScript("OnUpdate", nil)
			return
		end
		local k = 1 - math.exp(-EASE * dt)
		from, to = from + (goal[1] - from) * k, to + (goal[2] - to) * k
		if math.abs(goal[1] - from) < 30 and math.abs(goal[2] - to) < 30 then
			from, to, goal = goal[1], goal[2], nil
		end
		draw()
	end
	function c:Words(text) say = text end
	function c:Plot(newReads, newLine, newCursor, span, now, eased)
		reads, line, cursor = newReads or {}, newLine, newCursor
		now = now or time()
		local first = reads[1] and reads[1].t or now - 86400
		local a = span and now - span or math.min(first, now - 3600)
		if eased and from then
			-- the new reads at the span shown, eased to the new span from the next frame
			goal = { a, now }
			c:SetScript("OnUpdate", ease)
			draw()
		else
			from, to, goal = a, now, nil
			c:SetScript("OnUpdate", nil)
			draw()
		end
	end
	plot:SetScript("OnSizeChanged", draw)
	return c
end
