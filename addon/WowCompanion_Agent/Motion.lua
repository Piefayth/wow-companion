-- The content owns its clock. Measure and commit once; between paints only
-- move measured edges, scroll and change the ink. Never rewrap text on a tick.
local Motion = {}
Motion.__index = Motion

local function fadeProgress(elapsed)
	return 1 - (1 - math.min(1, elapsed / 0.18)) ^ 3
end

function Motion:Finish(fs)
	local fade = self.ink[fs]
	if not fade then return end
	if fade.start then
		fs:ClearAlphaGradient()
	elseif fs:GetAlpha() == fade.applied then
		-- A recycled row can already have another style's opacity.
		fs:SetAlpha(fade.alpha)
	end
	self.ink[fs] = nil
end

-- The last offset we wrote remains ours when the viewport or range
-- changes. Wheel, bar, pad and navigation release it by moving away.
local function following(m)
	if m.last == nil then return false end
	local y = m.scroll:GetVerticalScroll()
	if m.last == y then return true end
	if y == m.scroll:GetVerticalScrollRange() then
		m.last = y
		return true
	end
	m.last, m.slide = nil, nil
	return false
end

function Motion:Sliding()
	if self.slide and following(self) then return self.slide end
end

function Motion:AtEnd()
	return following(self) or self.scroll:GetVerticalScroll() >= self.scroll:GetVerticalScrollRange() - 4
end

-- A ScrollFrame can publish its final range after layout. Reuse the
-- restore pass; a same-frame edit can still replace it with smooth travel.
function Motion:RangeChanged()
	if not self.resize and not self.slide and following(self) and self.last ~= self.scroll:GetVerticalScrollRange() then
		self.slide = { time = 0 }
		self.content:SetScript("OnUpdate", self.tick)
	end
end

local function shade(fs, fade, p)
	fs:SetAlpha(fade.alpha * (0.45 + 0.55 * p))
	fade.applied = fs:GetAlpha()
end

-- With the other tangent zero, slopes in [0, 3] keep the cubic monotone.
local function curve(size)
	size.time = 0
	size.duration, size.travel = size.duration or 0.18, size.travel or 0
	local slope = size.travel ~= 0 and (size.velocity or 0) * size.duration / size.travel or 0
	size.slope = math.min(3, math.max(0, slope))
	return size
end

-- The track rises only as old steps leave the top of a full drawer.
-- Carry unfinished travel into a burst; the pointer target never moves.
function Motion:Roll(track, distance, limit)
	local prior = self.roll
	if prior and prior.track ~= track then
		prior.track:SetPoint("TOPLEFT", 0, 0)
		prior = nil
	end
	self.roll = nil
	if not track then return end
	local offset = math.min(limit, distance + (prior and prior.offset or 0))
	track:SetPoint("TOPLEFT", 0, -offset)
	self.roll = curve({ track = track, travel = offset, offset = offset, velocity = prior and prior.velocity })
	self.content:SetScript("OnUpdate", self.tick)
end

-- The layout paints both edges at the same progress. Sample ownership
-- before it changes the range: a range clamp isn't a manual scroll.
local function resize(m, size, p)
	local s, follow = m.scroll, following(m)
	size.paint(p, follow)
	if follow then
		-- Layout moves the end. Travel only the remaining distance to
		-- that measured end; a pinned reader has zero distance throughout.
		local goal = math.max(0, s:GetVerticalScrollRange() - size.gap * (1 - p))
		if s:GetVerticalScroll() ~= goal then s:SetVerticalScroll(goal) end
		m.last = s:GetVerticalScroll()
	end
end

-- A new measurement inherits the visible frame. Only a restore or
-- completed transition advances to the old destination first.
function Motion:StopResize(settle)
	local size = self.resize
	if not size then return end
	if settle then resize(self, size, 1) end
	size.cleanup()
	self.resize = nil
end

-- Cubic with a stationary end. A new target in the same direction
-- inherits the displayed velocity instead of braking on every token.
local function progress(size)
	local p = math.min(1, size.time / size.duration)
	local slope = size.slope
	size.velocity = size.travel / size.duration * (1 - p) * (6 * p + slope * (1 - 3 * p))
	return p * p * (3 - 2 * p) + slope * p * (1 - p)^2
end

function Motion:Repaint()
	local size = self.resize
	resize(self, size, progress(size))
end

function Motion:Resize(paint, follow, cleanup, size)
	local s = self.scroll
	self.slide = nil
	size = curve(size or {})
	size.paint, size.cleanup = paint, cleanup
	self.last = follow and s:GetVerticalScroll() or nil
	size.gap = follow and math.max(0, s:GetVerticalScrollRange() - self.last) or 0
	self.resize = size
	resize(self, size, 0)
	self.content:SetScript("OnUpdate", self.tick)
end

function Motion:Tick(dt)
	local size = self.resize
	if size then
		size.time = size.time + dt
		local p = progress(size)
		if p == 1 then self:StopResize(true) else resize(self, size, p) end
	end
	local m = self:Sliding()
	if m then
		local s = self.scroll
		if m.time == 0 then s:UpdateScrollChildRect() end
		local goal = s:GetVerticalScrollRange()
		m.time = m.time + dt
		local p = m.from and progress(m) or 1
		s:SetVerticalScroll(p == 1 and goal or m.from + (goal - m.from) * p)
		self.last = s:GetVerticalScroll()
		if p == 1 or goal == m.from then self.slide = nil end
	end
	local r = self.roll
	if r and not r.paused then
		r.time = r.time + dt
		r.offset = r.travel * (1 - progress(r))
		r.track:SetPoint("TOPLEFT", 0, -r.offset)
		if r.offset == 0 then self.roll = nil end
	end
	for fs, fade in pairs(self.ink) do
		fade.time = fade.time + dt
		local p = fadeProgress(fade.time)
		if p == 1 or not fs:IsShown() or fs:GetText() ~= fade.text then
			self:Finish(fs)
		elseif fade.start then
			fade.edge = fade.start + (fade.stop - fade.start) * p
			fs:SetAlphaGradient(fade.edge, fade.stop - fade.start)
		else
			if fs:GetAlpha() == fade.applied then shade(fs, fade, p) else self.ink[fs] = nil end
		end
	end
	if not self.resize and not self.slide and not self.roll and not next(self.ink) then self.content:SetScript("OnUpdate", nil) end
end

function Motion:Follow(instant)
	self:StopResize(true)
	local s = self.scroll
	local y, goal = s:GetVerticalScroll(), s:GetVerticalScrollRange()
	if instant or y >= goal or not s:IsVisible() then
		s:SetVerticalScroll(goal)
		y = s:GetVerticalScroll()
		if not s:IsVisible() then
			self.slide, self.last = nil, y
			return
		end
	elseif self:Sliding() and self.slide.goal == goal then
		return
	end
	-- Recheck the range next frame. A restore has no travel, even if it grew.
	self.last = y
	self.slide = curve({ from = not instant and y, goal = goal, travel = goal - y })
	self.content:SetScript("OnUpdate", self.tick)
end

-- Draft markup contains escaped pipes, colour spans, and inline icons.
local function letters(text)
	local plain = text:gsub("||", " "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", " ")
	return strlenutf8 and strlenutf8(plain) or select(2, plain:gsub("[^\128-\191]", ""))
end

function Motion:Reveal(fs, before, draft)
	local text = fs:GetText()
	if text == before then return end
	local prior = self.ink[fs]
	if not text or text == "" or not fs:IsVisible() then return self:Finish(fs) end
	if draft and fs.SetAlphaGradient and fs.ClearAlphaGradient and before and before ~= "" and text:sub(1, #before) == before then
		local count = prior and prior.stop or letters(before)
		local start = prior and prior.edge or count
		local stop = count + letters(text:sub(#before + 1))
		if stop <= start then return self:Finish(fs) end
		self:Finish(fs)
		self.ink[fs] = { time = 0, text = text, start = start, edge = start, stop = stop }
		fs:SetAlphaGradient(start, stop - start)
	elseif prior and not prior.start and fs:GetAlpha() == prior.applied then
		-- Revisions faster than the fade must not keep dimming the same line.
		prior.text = text
	else
		self:Finish(fs)
		self.ink[fs] = { time = 0, text = text, alpha = fs:GetAlpha() }
		shade(fs, self.ink[fs], 0)
	end
	self.content:SetScript("OnUpdate", self.tick)
end

function Motion:Reset()
	self:StopResize(true)
	self:Roll(nil)
	self.slide, self.last = nil, nil
	for fs in pairs(self.ink) do self:Finish(fs) end
	self.content:SetScript("OnUpdate", nil)
end

function WC.AnswerMotion(content, scroll)
	local m = setmetatable({ content = content, scroll = scroll, ink = {} }, Motion)
	m.tick = function(_, dt) m:Tick(dt) end
	content:SetScript("OnHide", function()
		if m:Sliding() then scroll:SetVerticalScroll(scroll:GetVerticalScrollRange()) end
		m:Reset()
	end)
	return m
end
