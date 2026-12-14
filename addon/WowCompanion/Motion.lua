-- Targets change in a measure pass. Flush publishes that batch once;
-- the sole driver advances every active group before painting any group.
local K = WC.Kept("Motion")
local M = WC.Motion or {}
WC.Motion = M
local function class(name)
	local c = K[name] or {}
	K[name], c.__index = c, c
	return c
end
local Group, Track, Scroll = class("Group"), class("Track"), class("Scroll")
local Ink, Swap = class("Ink"), class("Swap")
K.driver = WC.KeptFrame("Motion")
K.active, K.batch, K.serial = K.active or {}, K.batch or {}, K.serial or 0
K.owners, K.writers = K.owners or setmetatable({}, { __mode = "k" }), K.writers or {}
local active, batch = K.active, K.batch
M.Reduced = not not M.Reduced
function M.CanMove(f)
	if not f then return false end
	if not InCombatLockdown() then return true end
	if f.CanChangeProtectedState then return f:CanChangeProtectedState() end
	return not f:IsProtected()
end

function M.ActiveCount() return #active end
function Group:IsActive() return self.active end
function Group:Wake()
	if self.dead then return end
	self.dirty = true
	if self.active then return end
	self.active = true
	local i = #active
	while i > 0 do
		local other = active[i]
		if other.order < self.order or other.order == self.order and other.id < self.id then break end
		i = i - 1
	end
	table.insert(active, i + 1, self)
	if #active == 1 then K.driver:SetScript("OnUpdate", K.tick) end
end
local function sleep(g)
	if not g.active then return end
	g.active = false
	for i = #active, 1, -1 do
		if active[i] == g then table.remove(active, i) break end
	end
	if #active == 0 then K.driver:SetScript("OnUpdate", nil) end
end
function M.Group(owner, opts)
	opts = opts or {}
	K.serial = K.serial + 1
	local g = setmetatable({ owner = owner, order = opts.order or 20, id = K.serial,
		tracks = {}, effects = {}, bindings = {}, active = false,
		commit = opts.onCommit, settle = opts.onSettle, arrived = opts.arrived }, Group)
	if opts.settleOnHide ~= false then
		local slot = K.owners[owner]
		if not slot then
			slot = {}
			K.owners[owner] = slot
			owner:HookScript("OnHide", function()
				for i = #slot, 1, -1 do slot[i]:Settle() end
			end)
		end
		slot[#slot + 1] = g
	end
	return g
end
function Group:OnCommit(fn) self.commit = fn end
local function instant(g, now)
	return now or M.Reduced or not g.owner:IsVisible()
end

-- A binding is a generation, not just a key: A -> B -> A cannot revive A.
function Group:Release(widget)
	local binding = self.bindings[widget]
	if not binding then return end
	self.bindings[widget], binding.live = nil, false
	for i = #self.tracks, 1, -1 do
		local tr = self.tracks[i]
		if tr.binding == binding then tr:Destroy() end
	end
	for i = 1, #self.effects do
		local fx = self.effects[i]
		if fx.release then fx:release(widget) end
	end
end
function Group:Bind(widget, key)
	local b = self.bindings[widget]
	if b and b.key == key then return b end
	self:Release(widget)
	b = { key = key, live = true }
	self.bindings[widget] = b
	return b
end
function Group:Track(o)
	o = o or {}
	if o.curve == "spring" or o.curve == "exp" then
		assert(self.arrived, "asymptotic tracks need a shared arrival test")
	end
	local v = o.value or 0
	local t = setmetatable({ group = self, value = v, target = v, velocity = 0,
		duration = o.duration or .18, curve = o.curve, delay = o.delay or 0,
		tau = o.tau, log = o.log,
		done = o.onSettle, binding = o.binding }, Track)
	self.tracks[#self.tracks + 1] = t
	return t
end
function Track:Get() return self.value end
function Track:Target() return self.target end
function Track:Velocity() return self.velocity end
function Track:Settled() return not self.running end
function Track:Destroy()
	local list = self.group.tracks
	for i = #list, 1, -1 do
		if list[i] == self then table.remove(list, i) break end
	end
	self.running, self.pending, self.dead = nil, nil, true
end
local function finish(t)
	t.value, t.velocity, t.running, t.pending = t.target, 0, nil, t.done
end
function Track:Shift(delta)
	if delta == 0 or self.dead then return end
	self.value, self.target = self.value + delta, self.target + delta
	if self.from then self.from = self.from + delta end
	self.group:Wake()
end
function Track:Jump(v) self:To(v, true) end
function Track:To(v, now)
	if self.dead then return end
	now = instant(self.group, now) or self.duration <= 0
	if v == self.target and not (now and self.running) then return end
	self.group:Wake()
	self.target, self.pending = v, nil
	if now or v == self.value then return finish(self) end
	self.from, self.elapsed, self.running, self.span = self.value, -self.delay, true, self.duration
	-- Project the incoming tangent onto the monotone domain. Preserving
	-- velocity through a reversal would move away from the new target.
	local rate = self.velocity / (v - self.value)
	if self.curve == "spring" then
		self.w = 5.83 / self.span
		self.velocity = math.max(0, math.min(self.w, rate)) * (v - self.value)
	elseif self.curve == "exp" then
		assert(self.tau > 0, "glide requires a positive time constant")
		assert(not self.log or self.value > 0 and v > 0, "log glide requires positive endpoints")
	else
		self.slope = math.max(0, math.min(3, rate * self.span))
		self.velocity = self.slope * (v - self.value) / self.span
	end
end
-- A layout has one clock. Carry its velocity in document units across
-- revisions, even when some space moves between sections.
function Track:Restart(travel, now)
	local speed = self.velocity * (self.travel or 0)
	self:Jump(0)
	self.travel = travel
	self.velocity = travel ~= 0 and speed / travel or 0
	self:To(1, now)
end
function Track:Blend(from, to)
	if self.value <= 0 then return from end
	if self.value >= 1 then return to end
	return to + (from - to) * (1 - self.value)
end
local function advance(t, dt)
	if not t.running then return end
	t.elapsed = t.elapsed + dt
	if t.elapsed <= 0 then return end
	if t.curve == "exp" then
		local e = math.exp(-t.elapsed / t.tau)
		t.value = t.log and t.target * (t.from/t.target)^e or t.target + (t.from-t.target)*e
		t.velocity = t.log and t.value * math.log(t.target/t.value)/t.tau or (t.target-t.value)/t.tau
		return
	elseif t.curve == "spring" then
		dt = math.min(t.elapsed,dt)
		local x, w = t.value-t.target, t.w
		local e, c = math.exp(-w*dt), t.velocity+w*x
		t.value, t.velocity = t.target+(x+c*dt)*e, (c-w*(x+c*dt))*e
		return
	end
	if t.elapsed >= t.span - 1e-12 then return finish(t) end
	local u = t.elapsed / t.span
	if t.curve == "linear" then
		t.value = t.from + (t.target-t.from)*u
		t.velocity = (t.target-t.from)/t.span
		return
	end
	local slope = t.curve == "smooth" and 0 or t.curve == "carry" and t.slope or 3
	local p = u*u*(3-2*u) + slope*u*(1-u)^2
	t.velocity = (t.target-t.from) / t.span * (1-u) * (6*u+slope*(1-3*u))
	t.value = t.from + (t.target-t.from)*p
end

local function effect(g, c, o)
	o.group = g
	g.effects[#g.effects+1] = o
	return setmetatable(o, c)
end
local function paint(g)
	if g.dead or g.painting then return end
	g.dirty, g.painting = false, true
	for i=1,#g.effects do
		local fx = g.effects[i]
		if fx.paint then fx:paint() end
	end
	if g.commit then g.commit(g) end
	g.painting = nil
end
local function publish(g)
	local ok, err = pcall(paint, g)
	if not ok then
		g.painting = nil
		sleep(g)
		error(err, 0)
	end
end
local function settle(g)
	if g.dead then return end
	local busy = false
	for i=#g.tracks,1,-1 do
		local t = g.tracks[i]
		if t and t.pending then
			local done = t.pending
			t.pending = nil
			done(t)
		end
		if t and t.running then busy = true end
	end
	for i=1,#g.effects do
		local fx = g.effects[i]
		if fx.retire then fx:retire() end
		if fx.busy then busy = true end
	end
	if busy or g.dirty then return end
	sleep(g)
	if g.settle then g.settle(g) end
end
function Group:Flush()
	self:Wake()
	if self.painting or K.stepping or self.dead then return end
	publish(self)
	settle(self)
end
function Group:Settle()
	if not self.active then return end
	for i=1,#self.tracks do
		local t = self.tracks[i]
		if t.running then finish(t) end
	end
	for i=1,#self.effects do
		local fx = self.effects[i]
		if fx.complete then fx:complete() end
	end
	self:Flush()
end
function Group:Reset()
	self:Settle()
	for widget in pairs(self.bindings) do self:Release(widget) end
	for i=1,#self.effects do
		local fx = self.effects[i]
		if fx.Clear then fx:Clear() end
	end
end
function Group:Destroy()
	self:Reset()
	sleep(self)
	self.dead = true
	local slot = K.owners[self.owner]
	if slot then
		for i=#slot,1,-1 do if slot[i] == self then table.remove(slot,i) end end
	end
end
function M.SetReduced(on)
	M.Reduced = not not on
	if on then for i=#active,1,-1 do active[i]:Settle() end end
end
local function step(dt)
	local n = #active
	for i=1,n do batch[i] = active[i] end
	for i=1,n do
		local g = batch[i]
		for j=1,#g.tracks do advance(g.tracks[j], dt) end
		-- A camera or time span is one projection. Finish all its coordinates
		-- together, in the caller's units, before publishing any of them.
		if g.arrived and g.arrived() then
			for j=1,#g.tracks do
				local t = g.tracks[j]
				if t.running then finish(t) end
			end
		end
		for j=1,#g.effects do
			local fx = g.effects[j]
			if fx.advance then fx:advance(dt) end
		end
	end
	for i=1,n do if batch[i].active then publish(batch[i]) end end
	for i=1,n do
		local g = batch[i]
		batch[i] = nil
		if g.active then settle(g) end
	end
end
function M.Step(dt)
	if K.stepping or #active == 0 then return end
	K.stepping = true
	local ok, err = pcall(step, math.min(.05, math.max(0, dt)))
	K.stepping = nil
	if not ok then error(err, 0) end
end
K.tick = WC.Perf.Wrap("Motion tick", function(_, dt) M.Step(dt) end)
K.driver:SetScript("OnUpdate", #active > 0 and K.tick or nil)

-- Only the commit owns the range. No fields are written onto the widget;
-- a range callback raised synchronously cannot compete with its writer.
function M.Writing(scroll) return K.writers[scroll] ~= nil end
function Group:Scroll(s, content, viewportCommit)
	return effect(self, Scroll, { frame = s, content = content, mode = "free", height = content:GetHeight() or 1, distance = 0,
		gap = self:Track({curve="carry"}), viewportCommit = viewportCommit })
end
-- A stale native range can restrict travel, never extend the page.
function Scroll:Range()
	local bottom = math.max(0, self.height - self.frame:GetHeight())
	return math.min(bottom, self.frame:GetVerticalScrollRange()), bottom
end
function Scroll:Mode() return self.mode end
function Scroll:VisualHeight() return self.height end
function Scroll:VisualScroll() return self.y end
function Scroll:Slack() return self.content:GetHeight() - self.height end
function Scroll:Release()
	self.mode, self.last, self.anchor, self.catch = "free", nil, nil, nil
	self.gap:Jump(0)
end
function Scroll:Sample()
	local s = self.frame
	if self.last and not M.Writing(s) then
		local y = s:GetVerticalScroll()
		if y ~= self.last then
			if self.mode == "bottom" and y >= self:Range() then
				self.last = y
				self.gap:Jump(0)
			else
				self:Release()
			end
		end
	end
	return self.mode
end
function Scroll:AtEnd()
	local s = self.frame
	return self:Sample() == "bottom" or s:GetVerticalScroll() >= self:Range()
end
function Scroll:PinBottom(now, catchUp)
	local s = self.frame
	local y = s:GetVerticalScroll()
	if now or self.mode ~= "bottom" then
		self.gap:Jump(now and 0 or math.max(0, self:Range() - y))
		self.gap:To(0)
	end
	self.catch = catchUp and self.gap:Settled() and y or nil
	self.mode, self.anchor, self.last = "bottom", nil, y
	self.verify = now and s:IsVisible()
end
function Scroll:PinAnchor(fn)
	self:Release()
	self.mode, self.anchor = "anchor", fn
	self.last = self.frame:GetVerticalScroll()
end
function Scroll:RangeChanged()
	if not M.Writing(self.frame) and self:Sample() == "bottom" and self.last ~= self:Range() then
		self.request = true
		self.group:Wake()
	end
end
local function write(sc, h)
	local s = sc.frame
	if sc.viewportCommit then sc.viewportCommit() end
	sc.height = math.max(1, h)
	sc.content:SetHeight(sc.height)
	s:UpdateScrollChildRect()
	local range, bottom = sc:Range()
	local actual = s:GetVerticalScroll()
	local y = actual
	if sc.mode == "bottom" then
		if sc.catch then
			sc.gap:Jump(math.max(0, range - sc.catch))
			sc.gap:To(0)
		end
		y = range - sc.gap:Get()
		-- A restored page can get its first native range a frame late.
		if sc.verify and range < bottom then
			sc.request = true
			sc.group:Wake()
		end
	elseif sc.anchor then
		y = sc.anchor()
	end
	sc.catch, sc.verify, sc.distance = nil, nil, sc.gap:Get()
	y = math.max(0, math.min(range, y))
	if actual ~= y then s:SetVerticalScroll(y) end
	sc.y = s:GetVerticalScroll()
	if sc.mode ~= "free" then sc.last = sc.y end
end
function Scroll:NeedsCommit()
	return self.request or self.distance ~= self.gap:Get()
end
function Scroll:Commit(h)
	local s = self.frame
	if M.Writing(s) or not self.group:CanMove(self.content) or not self.group:CanMove(s) then return end
	self:Sample()
	self.request = nil
	K.writers[s] = self
	local ok, err = pcall(write, self, h)
	K.writers[s] = nil
	if not ok then error(err,0) end
end
function Scroll:Clear()
	self:Release()
	self.request, self.verify = nil, nil
end

-- Defer the entire geometry write, not a stale set of arguments. The next
-- commit reads the current binding, including after a pool rebind.
function Group:CanMove(frame)
	if M.CanMove(frame) then return true end
	if not self.deferred then
		self.deferred = true
		WC.AfterCombat(function()
			self.deferred = nil
			if not self.dead then self:Flush() end
		end)
	end
	return false
end

local function letters(text)
	local plain = text:gsub("||", " "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", " ")
	return strlenutf8 and strlenutf8(plain) or select(2, plain:gsub("[^\128-\191]", ""))
end
function Group:Ink(opts)
	opts = opts or {}
	return effect(self,Ink,{ active = {}, duration = opts.duration or .18, low = opts.minAlpha or .45 })
end
function Ink:Finish(fs)
	local f = self.active[fs]
	if not f then return end
	if f.start then fs:ClearAlphaGradient()
	elseif fs:GetAlpha() == f.applied then fs:SetAlpha(f.alpha) end
	self.active[fs] = nil
	self.busy = next(self.active) ~= nil
end
Ink.release = Ink.Finish
function Ink:Clear()
	for fs in pairs(self.active) do self:Finish(fs) end
end
Ink.complete = Ink.Clear
local function shade(fs,f,alpha)
	fs:SetAlpha(f.alpha*alpha)
	f.applied = fs:GetAlpha()
end
function Ink:Reveal(fs,before,draft,key)
	if key ~= nil then self.group:Bind(fs,key) end
	local text = fs:GetText()
	if not text or text == "" or instant(self.group) or not fs:IsVisible() then return self:Finish(fs) end
	if text == before then return end
	local prior = self.active[fs]
	if draft and fs.SetAlphaGradient and fs.ClearAlphaGradient and before and before ~= "" and text:sub(1,#before) == before then
		local count = prior and prior.stop or letters(before)
		local start = prior and prior.edge or count
		local stop = count + letters(text:sub(#before+1))
		self:Finish(fs)
		if stop <= start then return end
		self.active[fs] = { text = text, time = 0, start = start, edge = start, stop = stop }
		fs:SetAlphaGradient(start,stop-start)
	elseif prior and not prior.start and fs:GetAlpha() == prior.applied then
		prior.text = text
	else
		self:Finish(fs)
		local f = { text = text, time = 0, alpha = fs:GetAlpha() }
		self.active[fs] = f
		shade(fs,f,self.low)
	end
	self.busy = true
	self.group:Wake()
end
function Ink:advance(dt)
	for _,f in pairs(self.active) do f.time = f.time+dt end
end
function Ink:paint()
	for fs,f in pairs(self.active) do
		local p = 1-(1-math.min(1,f.time/self.duration))^3
		if p >= 1 or not fs:IsShown() or fs:GetText() ~= f.text then self:Finish(fs)
		elseif f.start then
			f.edge = f.start + (f.stop-f.start)*p
			fs:SetAlphaGradient(f.edge,f.stop-f.start)
		elseif fs:GetAlpha() == f.applied then shade(fs,f,self.low+(1-self.low)*p)
		else self.active[fs] = nil end
	end
	self.busy = next(self.active) ~= nil
end

function Group:Swap(opts)
	opts = opts or {}
	return effect(self,Swap,{ opts=opts, p=self:Track({duration=opts.duration or .15}) })
end
function Swap:Settled() return self.p:Settled() end
function Swap:Clear()
	if self.frame then
		self.frame:SetAlpha(1)
		if self.opts.place and self.group:CanMove(self.frame) then self.opts.place(self.frame,0) end
	end
	self.frame = nil
end
function Swap:release(widget)
	if self.frame == widget then
		self.p:Jump(1)
		self:Clear()
	end
end
function Swap:Nudge(frame,dir,now)
	if self.frame ~= frame then self:Clear() end
	self.frame,self.dir = frame,dir
	self.p:Jump(0)
	self.p:To(1,now)
end
function Swap:paint()
	if not self.frame then return end
	local remaining = 1-self.p:Get()
	self.frame:SetAlpha(1-(1-(self.opts.minAlpha or .65))*remaining)
	if self.opts.place and self.group:CanMove(self.frame) then
		self.opts.place(self.frame,self.dir*(self.opts.travel or 24)*remaining)
	end
end
function Swap:retire()
	if self.frame and self.p:Settled() then self:Clear() end
end
