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
local Ink, Stack, Swap = class("Ink"), class("Stack"), class("Swap")
K.driver = WC.KeptFrame("Motion")
K.active, K.batch, K.serial = K.active or {}, K.batch or {}, K.serial or 0
K.owners, K.writers = K.owners or setmetatable({}, { __mode = "k" }), K.writers or {}
local active, batch = K.active, K.batch
M.Reduced = not not M.Reduced
M.Pixel = WC.Style.Pixel
local function round(v, unit) return math.floor(v / unit + 0.5) * unit end
function M.Snap(region, v) return round(v, M.Pixel(region)) end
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
		commit = opts.onCommit, settle = opts.onSettle }, Group)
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
	local v = o.value or 0
	local t = setmetatable({ group = self, value = v, target = v, velocity = 0,
		mode = o.mode or "spring", duration = o.duration or .18, tau = o.tau or .09,
		delay = o.delay or 0, eps = o.eps or .25, log = o.log, curve = o.curve,
		min = o.min, max = o.max, done = o.onSettle, binding = o.binding }, Track)
	self.tracks[#self.tracks + 1] = t
	return t
end
function Track:Get() return self.value end
function Track:Target() return self.target end
function Track:Velocity() return self.velocity end
function Track:Snapped(f) return M.Snap(f, self.value) end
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
	if self.min then v = math.max(self.min, v) end
	if self.max then v = math.min(self.max, v) end
	if self.log then assert(v > 0 and self.value > 0, "positive log track required") end
	now = instant(self.group, now) or self.duration <= 0
	if v == self.target and not (now and self.running) then return end
	self.group:Wake()
	self.target, self.pending = v, nil
	if now or v == self.value then return finish(self) end
	self.from, self.elapsed, self.running, self.span = self.value, -self.delay, true, self.duration
	-- Project the incoming tangent onto the monotone domain. Preserving
	-- velocity through a reversal would move away from the new target.
	local rate = self.velocity / (v - self.value)
	self.w = 5.83 / self.duration
	self.slope = math.max(0, math.min(3, rate * self.duration))
	self.velocity = math.max(0, math.min(self.w, rate)) * (v - self.value)
end
local function advance(t, dt)
	if not t.running then return end
	if t.elapsed < 0 then
		t.elapsed = t.elapsed + dt
		if t.elapsed < 0 then return end
		dt, t.elapsed = t.elapsed, 0
	end
	local dx = t.value - t.target
	if t.mode == "ease" then
		t.elapsed = t.elapsed + dt
		if t.elapsed >= t.span - 1e-12 then return finish(t) end
		local u = t.elapsed / t.span
		local slope = t.curve == "smooth" and 0 or t.curve == "carry" and t.slope or 3
		local p = u*u*(3-2*u) + slope*u*(1-u)^2
		t.velocity = (t.target-t.from) / t.span * (1-u) * (6*u+slope*(1-3*u))
		t.value = t.from + (t.target-t.from)*p
		return
	elseif t.mode == "exp" then
		local e = math.exp(-dt / t.tau)
		t.value = t.log and t.target * (t.value/t.target)^e or t.target + dx*e
		t.velocity = t.log and t.value * math.log(t.target/t.value) / t.tau or (t.target-t.value)/t.tau
	else
		local w = t.w
		local e, c = math.exp(-w*dt), t.velocity + w*dx
		t.value, t.velocity = t.target + (dx+c*dt)*e, (c-w*(dx+c*dt))*e
	end
	if math.abs(t.target-t.value) <= t.eps and math.abs(t.velocity) <= t.eps*t.w*.5 then finish(t) end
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
function Group:Scroll(s, content, opts)
	opts = opts or {}
	local sc = effect(self, Scroll, { frame = s, content = content, mode = "free",
		offset = self:Track(opts), gap = self:Track(opts), opts = opts })
	return sc
end
function Scroll:Mode() return self.mode end
function Scroll:VisualHeight() return self.height end
function Scroll:VisualScroll() return self.y end
function Scroll:Slack() return self.slack or 0 end
function Scroll:Release()
	self.mode, self.last, self.anchor = "free", nil, nil
	self.offset:Jump(self.frame:GetVerticalScroll())
	self.gap:Jump(0)
	if self.opts.onYield then self.opts.onYield(self) end
end
function Scroll:Sample()
	local s = self.frame
	if self.last and not M.Writing(s) then
		local y = s:GetVerticalScroll()
		if y ~= self.last then
			if y == s:GetVerticalScrollRange() then self.last = y else self:Release() end
		end
	end
	return self.mode
end
function Scroll:AtEnd()
	local s = self.frame
	return self:Sample() == "bottom" or s:GetVerticalScroll() >= s:GetVerticalScrollRange() - (self.opts.endTolerance or 4)
end
function Scroll:PinBottom(now)
	local s = self.frame
	if self.mode ~= "bottom" or now then
		local range = s:GetVerticalScrollRange()
		self.gap:Jump(now and 0 or math.max(0, range - s:GetVerticalScroll()))
		self.offset:Jump(math.max(0,(self.goal or 0)-s:GetHeight()))
	end
	self.mode, self.anchor, self.last = "bottom", nil, s:GetVerticalScroll()
end
function Scroll:PinAnchor(fn)
	self.mode, self.anchor = "anchor", fn
	self.last = self.frame:GetVerticalScroll()
	self.offset:Jump(self.last)
end
function Scroll:SetTarget(h, opts)
	local shift, now = opts and opts.shift or 0, opts and opts.instant
	local view = opts and opts.viewport or self.frame:GetHeight()
	if not (opts and opts.viewport) and self.view ~= view and self.mode == "bottom" then
		self.offset:Jump(math.max(0,(self.goal or 0)-view))
	end
	self.view = view
	self.goal, self.request = h, true
	self.busy = now and self.mode == "bottom" and self.frame:IsVisible() or nil
	self.catch = opts and opts.catchUp and self.mode == "bottom" and self.gap:Settled() and self.frame:GetVerticalScroll()
	if self.mode == "free" then return end
	self.offset:Shift(math.max(-self.offset:Get(), shift))
	local target = self.anchor and self.anchor() or math.max(0,h-view)
	if opts and opts.duration and target ~= self.offset:Target() then
		self.offset.duration, self.gap.duration = opts.duration, opts.duration
	end
	self.offset:To(target,now)
	self.gap:To(0,now)
end
function Scroll:RangeChanged()
	if self.mode == "bottom" and not M.Writing(self.frame) and self:Sample() == "bottom"
		and self.last ~= self.frame:GetVerticalScrollRange() then
		self.request = true
		self.group:Wake()
	end
end
local function write(sc, h)
	local s = sc.frame
	if sc.opts.viewportCommit then sc.opts.viewportCommit() end
	local unit, view = M.Pixel(s), s:GetHeight()
	local at = sc.mode == "free" and s:GetVerticalScroll() or sc.offset:Get()
	sc.applied, sc.distance = sc.offset:Get(), sc.gap:Get()
	local y, edge = round(at,unit), round(h-at,unit)
	local height = y + edge
	local slack = sc.mode == "bottom" and y > 0 and math.max(0,round(view,unit)-edge) or 0
	sc.height, sc.slack = height, slack
	sc.content:SetHeight(math.max(1,height+slack))
	s:UpdateScrollChildRect()
	local range, actual = s:GetVerticalScrollRange(), s:GetVerticalScroll()
	if sc.mode == "bottom" and sc.catch then
		-- A text-only publication can change the native extent with no
		-- track delta. Start from the reader's measured pre-write offset.
		sc.gap:Jump(math.max(0,range-sc.catch))
		sc.gap:To(0)
	end
	sc.catch = nil
	-- ScrollBar defers its native clamp to this writer even in free mode.
	if sc.mode == "free" then y = actual
	elseif sc.mode == "bottom" then y = range - round(sc.gap:Get(),unit)
	else y = at end
	y = math.max(0,math.min(range,y))
	if actual ~= y then s:SetVerticalScroll(y) end
	sc.y = s:GetVerticalScroll()
	if sc.mode ~= "free" then sc.last = sc.y end
end
function Scroll:advance()
	if self.busy then self.request, self.busy = true, nil end
end
function Scroll:complete() self.busy = nil end
function Scroll:NeedsCommit()
	return self.request or self.applied ~= self.offset:Get() or self.distance ~= self.gap:Get()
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
	if self.opts.onCommit then self.opts.onCommit(self,self.height,self.y,self.slack) end
end
function Scroll:Clear()
	self.last, self.mode, self.anchor, self.slack = nil, "free", nil, 0
	self.goal, self.view, self.busy, self.catch, self.request = nil, nil, nil, nil, nil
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
	return effect(self,Swap,{ opts=opts, p=self:Track({mode="ease", duration=opts.duration or .15}) })
end
function Swap:Settled() return self.p:Settled() end
function Swap:Clear()
	if self.frame then
		self.frame:SetAlpha(1)
		if self.opts.place and self.group:CanMove(self.frame) then self.opts.place(self.frame,0) end
	end
	local out,done = self.out,self.done
	self.frame,self.out,self.done = nil,nil,nil
	if out then out:SetAlpha(1) end
	if done then done(out) end
end
function Swap:release(widget)
	if self.frame == widget or self.out == widget then
		self.p:Jump(1)
		self:Clear()
	end
end
function Swap:Nudge(frame,dir,now)
	if self.frame ~= frame or self.out then self:Clear() end
	self.frame,self.dir = frame,dir
	self.p:Jump(0)
	self.p:To(1,now)
end
function Swap:Crossfade(frame,out,opts)
	self:Clear()
	self.frame,self.out,self.done = frame,out,opts and opts.onDone
	self.p:Jump(0)
	self.p:To(1,opts and opts.instant)
end
function Swap:paint()
	if not self.frame then return end
	local p = self.p:Get()
	if self.out then
		self.frame:SetAlpha(p)
		self.out:SetAlpha(1-p)
	else
		self.frame:SetAlpha(1-(1-(self.opts.minAlpha or .65))*(1-p))
		if self.opts.place and self.group:CanMove(self.frame) then
			self.opts.place(self.frame,self.dir*(self.opts.travel or 24)*(1-p))
		end
	end
end
function Swap:retire()
	if self.frame and self.p:Settled() then self:Clear() end
end

-- A stack lays out animated extents in order. Both neighbours read the
-- same boundary. Reordering carries only the displaced item's translation.
function Group:Stack(opts)
	return effect(self,Stack,{ opts=opts or {}, byKey={}, items={}, base=0, bottom=0, goal=0 })
end
function Stack:State(key) return self.byKey[key] end
function Stack:VisualBottom() return self.bottom end
function Stack:TargetBottom() return self.goal end
function Stack:Shift(delta)
	self.base,self.goal,self.bottom = self.base+delta,self.goal+delta,self.bottom+delta
	for _,s in pairs(self.byKey) do
		if s.y then s.y = s.y + delta end
		s.targetY = s.targetY + delta
	end
	self.group:Wake()
end
function Stack:Layout(items,opts)
	if opts and opts.shift then self:Shift(opts.shift) end
	local order,now = {},opts and opts.instant
	for _,s in pairs(self.byKey) do s.exiting = true end
	for i=1,#items do
		local item = items[i]
		local key = assert(item.key)
		local s = self.byKey[key]
		if not s then
			s = { key=key, size=self.group:Track(self.opts), move=self.group:Track(self.opts) }
			self.byKey[key] = s
		end
		assert(s.exiting ~= false,"duplicate stack key")
		-- Flow belongs to the logical key. A recycled clip may no longer
		-- receive writes or a return-to-pool callback from the exiting key.
		if s.binding and s.binding.live and s.item.clip ~= item.clip then
			self.group:Release(s.item.clip)
		end
		s.binding = item.clip and self.group:Bind(item.clip,key)
		s.item,s.exiting = item,false
		order[i] = s
	end
	for i,s in ipairs(self.items) do
		if s.exiting then table.insert(order,math.min(i,#order+1),s) end
	end
	self.items = order
	local y,goal = self.base,self.base
	for i=1,#order do
		local s = order[i]
		local h,gap = s.item.height,s.item.gap or 0
		local total = h+gap
		local before = s.y and s.y-(s.margin or 0) or y
		s.ratio = total>0 and gap/total or 0
		s.targetY,s.targetHeight = goal+gap,s.exiting and 0 or h
		s.move:Shift(before-y-s.move:Get())
		s.move:To(0,now)
		s.size:To(s.exiting and 0 or total,now)
		y,goal = y+s.size:Get(),goal+s.size:Target()
	end
	self.goal = goal
	self.group:Wake()
end
function Stack:paint()
	local y = self.base
	for i=1,#self.items do
		local s = self.items[i]
		local size = s.size:Get()
		s.margin = size*s.ratio
		s.y,s.height = y+s.margin+s.move:Get(),size-s.margin
		y = y+size
		s.settled = s.size:Settled() and s.move:Settled()
		s.alpha = s.item.height>0 and math.min(1,s.height/s.item.height) or 0
		local clip = s.item.clip
		if clip and s.binding.live and self.group:CanMove(clip) then
			local h = M.Snap(clip,s.y+s.height)-M.Snap(clip,s.y)
			clip:SetShown(h>0)
			if h>0 then clip:SetHeight(h) end
			if s.item.alpha then clip:SetAlpha(s.alpha) end
		end
	end
	self.bottom = y
end
local function discard(stack,i)
	local s = table.remove(stack.items,i)
	s.move:Destroy()
	s.size:Destroy()
	stack.byKey[s.key] = nil
	if s.binding then
		if not s.binding.live then return end
		stack.group:Release(s.item.clip)
	end
	if stack.opts.onExit then stack.opts.onExit(s.key,s.item) end
end
function Stack:retire()
	for i=#self.items,1,-1 do
		local s = self.items[i]
		if s.exiting and s.settled then discard(self,i) end
	end
end
function Stack:Clear()
	for i=#self.items,1,-1 do discard(self,i) end
	self.bottom,self.goal,self.base = 0,0,0
end
