-- One item's price over real time, per house, from the scans kept
-- (WC.Market.Series, Times, Evidence). A step line: a price holds from one scan
-- to the next, a dot marks each scan that saw it, and the line breaks at a scan
-- that found none listed. The right edge is now, so a stale price looks stale.
-- A column of buttons beside it switches the tools; their state is kept in
-- WowCompanionMarketDB.chart. WC.PriceChart(parent) makes one; chart:Plot(itemID)
-- draws that item.
local S = WC.Style
local TOOLS_W, VOLUME = 112, 26 -- the buttons' column; the height of the sold strip
local HOME, NEUTRAL = { 0.82, 0.38, 0.30 }, { 0.55, 0.74, 0.86 }
local RANGES = { { "All" }, { "7 days", 168 }, { "3 days", 72 }, { "1 day", 24 } }
local DEFAULTS = { log = false, home = true, neutral = true, normal = false, sold = false, volume = true, range = 1 }

-- the tools' state, defaults filled; Core's save held it as WowCompanionDB.mods.PriceChart
-- before modules had a save of their own: taken over once, until docs/PLAN.md's removal
local function chartSettings()
	local m = WowCompanionMarketDB
	local core = WowCompanionDB
	local old = core and core.mods and core.mods.PriceChart
	if old then
		m.chart = m.chart or old
		core.mods.PriceChart = nil
		if next(core.mods) == nil then core.mods = nil end
	end
	m.chart = m.chart or {}
	for k, v in pairs(DEFAULTS) do
		if m.chart[k] == nil then m.chart[k] = v end
	end
	return m.chart
end
-- taken over as Market's save is read (WC.Saved makes the table just before)
local taker = CreateFrame("Frame")
taker:RegisterEvent("ADDON_LOADED")
taker:SetScript("OnEvent", function(self, _, addon)
	if addon ~= "WowCompanion_Market" then return end
	self:UnregisterEvent("ADDON_LOADED")
	chartSettings()
end)

local function short(c)
	if c >= 10000 then return ("%.1fg"):format(c / 10000) end
	if c >= 100 then return ("%ds"):format(c / 100) end
	return ("%dc"):format(c)
end
local function hex(rgb)
	return ("|cff%02x%02x%02x"):format(rgb[1] * 255, rgb[2] * 255, rgb[3] * 255)
end

function WC.PriceChart(parent)
	local db = chartSettings()
	local c = CreateFrame("Frame", nil, parent)
	local frame = CreateFrame("Frame", nil, c)
	frame:SetPoint("TOPLEFT")
	frame:SetPoint("BOTTOMRIGHT", -TOOLS_W - 12, 0)
	local back = frame:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.35)
	S.BarkRim(frame, -1, -1, -1, -1)
	local plot = CreateFrame("Frame", nil, frame)
	plot:SetPoint("TOPLEFT", 50, -26)
	plot:SetPoint("BOTTOMRIGHT", -10, 22)

	local function text(justify)
		local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetTextColor(unpack(S.DIM))
		fs:SetJustifyH(justify)
		return fs
	end
	local legend = text("LEFT")
	legend:SetPoint("TOPLEFT", 10, -8)
	local from, to = text("LEFT"), text("RIGHT")
	from:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -4)
	to:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -4)
	to:SetText("now")
	local none = text("CENTER")
	none:SetPoint("CENTER", plot)
	local ticks = {}
	for i = 1, 3 do ticks[i] = text("RIGHT") end

	local lines, rects, nl, nr = {}, {}, 0, 0
	local function line(x1, y1, x2, y2, rgb)
		nl = nl + 1
		local l = lines[nl]
		if not l then
			l = plot:CreateLine(nil, "ARTWORK")
			l:SetThickness(2)
			lines[nl] = l
		end
		l:SetColorTexture(rgb[1], rgb[2], rgb[3], 0.95)
		l:SetStartPoint("BOTTOMLEFT", plot, x1, y1)
		l:SetEndPoint("BOTTOMLEFT", plot, x2, y2)
		l:Show()
	end
	local function rect(x, y, w, h, rgb, a, layer)
		nr = nr + 1
		local t = rects[nr]
		if not t then
			t = plot:CreateTexture()
			rects[nr] = t
		end
		t:SetDrawLayer(layer or "BORDER")
		t:SetColorTexture(rgb[1], rgb[2], rgb[3], a)
		t:SetSize(math.max(1, w), math.max(1, h))
		t:ClearAllPoints()
		t:SetPoint("BOTTOMLEFT", x, y)
		t:Show()
	end

	-- a house's scans in view as { hour (fractional), low (nil: none listed),
	-- gone }, with the last one before the view, whose price holds into it
	local function scans(house, id, left)
		local byTime, out, before = {}, {}, nil
		for _, r in ipairs(WC.Market.Series(house, id)) do byTime[r.taken] = r end
		for _, taken in ipairs(WC.Market.Times(house)) do
			local r, hour = byTime[taken], taken / 3600
			local s = { hour = hour, low = r and r.low > 0 and r.low or nil, gone = r and r.gone or 0 }
			if hour < left then before = s else out[#out + 1] = s end
		end
		if before then table.insert(out, 1, before) end
		return out
	end

	local shown
	local function draw()
		local W, H = plot:GetSize()
		if not shown or W <= 0 or H <= VOLUME + 10 then return end
		for i = 1, nl do lines[i]:Hide() end
		for i = 1, nr do rects[i]:Hide() end
		nl, nr = 0, 0

		local now = time() / 3600
		local span = RANGES[db.range][2]
		local houses = {}
		if db.home then houses[#houses + 1] = { name = WC.Market.Home(), rgb = HOME } end
		if db.neutral then houses[#houses + 1] = { name = WC.Market.Neutral(), rgb = NEUTRAL } end
		local left = span and now - span
		if not left then
			for _, h in ipairs(houses) do
				local first = WC.Market.Series(h.name, shown)[1]
				if first then left = math.min(left or first.taken / 3600, first.taken / 3600) end
			end
		end
		left = left or now - 24
		if now - left < 1 then left = now - 1 end

		local lo, hi, most = nil, nil, 1
		local function see(p)
			if p and p > 0 then lo, hi = math.min(lo or p, p), math.max(hi or p, p) end
		end
		for _, h in ipairs(houses) do
			h.scans = scans(h.name, shown, left)
			h.ev = WC.Market.Evidence(h.name, shown)
			for _, s in ipairs(h.scans) do
				see(s.low)
				if s.hour >= left then most = math.max(most, s.gone) end
			end
			if h.ev then
				if db.normal then see(h.ev.normal) end
				if db.sold then see(h.ev.sold) end
			end
		end
		local has = lo ~= nil
		none:SetShown(not has)
		legend:SetShown(has)
		from:SetShown(has)
		to:SetShown(has)
		for _, t in ipairs(ticks) do t:SetShown(has) end
		if not has then
			none:SetText(#houses == 0 and "Both houses are switched off." or "No prices in this range.")
			return
		end

		local warp = db.log and math.log or function(p) return p end
		local unwarp = db.log and math.exp or function(p) return p end
		local tlo, thi = warp(lo), warp(hi)
		if thi == tlo then tlo, thi = warp(lo * 0.9), warp(hi * 1.1) end
		local pad = (thi - tlo) * 0.08
		tlo, thi = tlo - pad, thi + pad
		if not db.log then tlo = math.max(0, tlo) end
		local base = db.volume and VOLUME or 0
		local function x(hour) return math.max(0, (hour - left) / (now - left) * W) end
		local function y(p) return base + (warp(p) - tlo) / (thi - tlo) * (H - base) end

		for i, t in ipairs(ticks) do
			local p = unwarp(tlo + (thi - tlo) * (i - 1) / 2)
			rect(0, y(p), W, 1, S.BRONZE, 0.16)
			t:ClearAllPoints()
			t:SetPoint("RIGHT", plot, "BOTTOMLEFT", -6, y(p))
			t:SetText(short(p))
		end
		local function dashes(p, rgb, long)
			for px = 0, W - long, long + 6 do rect(px, y(p), long, 2, rgb, 0.8) end
		end
		for k, h in ipairs(houses) do
			if h.ev and db.normal then dashes(h.ev.normal, h.rgb, 14) end
			if h.ev and db.sold and h.ev.sold then dashes(h.ev.sold, h.rgb, 3) end
			for i, s in ipairs(h.scans) do
				if db.volume and s.gone > 0 and s.hour >= left then
					rect(x(s.hour) + (k == 1 and -5 or 1), 0, 4, math.max(1, s.gone / most * (VOLUME - 3)), h.rgb, 0.7, "ARTWORK")
				end
				local nxt = h.scans[i + 1]
				if s.low and nxt and nxt.low then
					line(x(s.hour), y(s.low), x(nxt.hour), y(s.low), h.rgb)
					line(x(nxt.hour), y(s.low), x(nxt.hour), y(nxt.low), h.rgb)
				end
				if s.low and s.hour >= left then rect(x(s.hour) - 3, y(s.low) - 3, 6, 6, h.rgb, 1, "OVERLAY") end
			end
		end
		local names = {}
		for _, h in ipairs(houses) do names[#names + 1] = hex(h.rgb) .. h.name .. "|r" end
		legend:SetText(table.concat(names, "   ") .. (db.volume and "   bars: units gone (est.)" or ""))
		from:SetText(date("%b %d %H:%M", left * 3600))
	end

	local tools = {
		{ function() return "Time: " .. RANGES[db.range][1] end, function() db.range = db.range % #RANGES + 1 end },
		{ function() return "Scale: " .. (db.log and "Log" or "Linear") end, function() db.log = not db.log end },
	}
	for _, t in ipairs({ { "home", WC.Market.Home() }, { "neutral", "Neutral" }, { "normal", "Normal" },
		{ "sold", "Sells at" }, { "volume", "Volume" } }) do
		tools[#tools + 1] = { function() return t[2] .. ": " .. (db[t[1]] and "On" or "Off") end,
			function() db[t[1]] = not db[t[1]] end }
	end
	for i, t in ipairs(tools) do
		local b = S.Button(c)
		b:SetSize(TOOLS_W - 6, 26)
		b:SetPoint("TOPRIGHT", -2, -(i - 1) * 31)
		b:SetText(t[1]())
		b:SetScript("OnClick", function(self)
			t[2]()
			self:SetText(t[1]())
			draw()
		end)
		WC.MarkFocusable(b)
	end

	plot:SetScript("OnSizeChanged", draw)
	function c:Plot(id)
		shown = id
		draw()
	end
	return c
end
