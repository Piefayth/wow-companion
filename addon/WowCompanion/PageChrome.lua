-- Shared list-page chrome. The viewport owns the scrollbar gutter and the mouse
-- dock owns its slot, so data and selection change only what paints inside them.
local S = WC.Style
local GAP = 6
local BUTTON_H = 28 -- Style.ButtonLook height
local STATUS_W = 240 -- shared room for the currency, age or progress indicator

function WC.ScrollHost(parent, opts)
	local scroll = WC.ChildFrame("ScrollFrame", parent, true)
	scroll:SetAllPoints()
	local content = WC.ChildFrame("Frame", scroll, true)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	local rail = WC.ChildFrame("Frame", scroll, true)
	rail:SetPoint("TOPRIGHT")
	rail:SetPoint("BOTTOMRIGHT")
	rail:SetWidth(WC.ScrollBar.ROOM)
	WC.MarkIgnored((WC.ScrollBar.Build(rail, scroll, 0, scroll:GetFrameLevel())))
	scroll:SetClipsChildren(true)
	scroll:EnableMouseWheel(true)
	local host = { scroll = scroll, content = content, barWell = rail }
	local max, min = math.max, math.min
	local step = opts and opts.step or 36
	scroll:SetScript("OnMouseWheel", function(self, delta)
		WC.Input()
		local most = max(0, content:GetHeight() - self:GetHeight())
		local at = min(most, max(0, self:GetVerticalScroll() - delta * step))
		self:SetVerticalScroll(at)
		host:Overflow(most, at)
	end)
	local fade = WC.ChildFrame("Frame", scroll, true)
	fade:SetPoint("BOTTOMLEFT")
	fade:SetPoint("BOTTOMRIGHT")
	fade:SetHeight(24)
	fade:SetFrameLevel(scroll:GetFrameLevel() + 10)
	local art = fade:CreateTexture(nil, "OVERLAY")
	art:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	art:SetAllPoints()
	host.fade = fade
	function host:Width(width)
		local w = math.max(1, width - WC.ScrollBar.ROOM)
		content:SetWidth(w)
		return w
	end
	function host:Overflow(most, at)
		most = most or max(0, content:GetHeight() - scroll:GetHeight())
		at = at or scroll:GetVerticalScroll()
		local over = most > 0
		rail:SetShown(over)
		fade:SetShown(over and at < most)
		return over
	end
	function host:InView(tops, labels, i)
		local t = tops[i]
		if not t then return end
		local first = -t.y - (labels[i] and labels[i].h or 0)
		local last = -t.y + t.h
		local at, h = scroll:GetVerticalScroll(), scroll:GetHeight()
		if first < at then scroll:SetVerticalScroll(math.max(0, first))
		elseif last > at + h then scroll:SetVerticalScroll(math.max(0, last - h)) end
	end
	scroll:HookScript("OnVerticalScroll", function() host:Overflow() end)
	return host
end

local gatePress = WC.Press
local tools = WC.Kept("RowOwners")
function WC.RowOwner(name, owner) tools[name] = owner end
-- A mouse command is armed in the named row's secure PreClick and consumed once by its macro.
function WCToolClick(name)
	local tool = tools[name]
	local click = tool and tool.clicked
	if click then
		tool.clicked = nil
		if WC.Mouse() and not InCombatLockdown() then gatePress(click.label, click.run) end
	end
end

-- The secure surface a macro verb is clicked through: a clipped button of its own over the verb's
-- button, placed in screen units, so neither its parent nor its anchor protects the page. Every page of
-- rows presses through it. tool: the page, named
-- (WC.RowOwner) with Top(), Draw(), Later(), Hover(marker, on) and VerbMenu(entry, marker); marker:
-- the row or button, with its action and the page it was laid for.
local function macroSurface(tool, marker, viewport)
	if InCombatLockdown() then return end
	local surface = marker.surface
	if not surface then
		local clip = WC.ChildFrame("Frame", UIParent, true)
		clip:SetClipsChildren(true)
		clip:EnableMouse(false)
		local b = WC.ChildFrame("Button", clip, true, nil, "SecureActionButtonTemplate,SecureHandlerStateTemplate")
		if marker.entry then
			-- over a command's row: the row's lamp is its light while the pointer is on it (ToolPage)
			S.RowPressed(b)
			b:HookScript("OnEnter", function() tool:Hover(marker, true) end)
			b:HookScript("OnLeave", function() tool:Hover(marker, false) end)
			b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			b:EnableMouseWheel(true)
			b:SetScript("OnMouseWheel", function(_, delta) viewport:GetScript("OnMouseWheel")(viewport, delta) end)
		else
			S.ButtonLook(b)
			b:RegisterForClicks("LeftButtonUp")
		end
		WC.MarkIgnored(b)
		b:SetAttribute("type1", "macro")
		b:SetAttribute("useOnKeyDown", false)
		b:SetAttribute("_onstate-fight", [[if newstate == "combat" then self:SetAttribute("macrotext1", nil); self:Hide() end]])
		RegisterStateDriver(b, "fight", "[combat] combat; free")
		b:Hide()
		marker.surface, surface = b, b
		local function valid()
			local m = marker
			return m:IsVisible() and m.action and m.action.secure and (not m.action.confirm or m.action.confirmed) and not m.action.disabled and m.page == tool:Top()
				and WC.Mouse() and not WC.InCombat() and not InCombatLockdown()
		end
		function b:Disarm()
			self.down, self.downButton = nil, nil
			if self.release then self.release() self.release = nil end
		end
		b:HookScript("OnMouseDown", function(self, button)
			self.down = valid() and marker.action
			self.downButton = button
			local press = self.down and self.down.press
			if button == "LeftButton" and press and press.reserve then self.release = press.reserve() end
		end)
		b:HookScript("OnLeave", b.Disarm)
		b:HookScript("OnHide", b.Disarm)
		b:SetScript("PreClick", function(self, button)
			-- the terms read again as the release comes: a verb whose terms changed is laid anew and
			-- disarmed by RowPressSurface
			if WC.Mouse() and not InCombatLockdown() then tool:Draw() end
			self:Position()
			local down = self.downButton == button and self.down
			if InCombatLockdown() then return end
			self:SetAttribute("macrotext1", nil)
			if down and self:IsVisible() and valid() and S.Same(down, marker.action) then
				if button == "RightButton" and marker.entry then return tool:VerbMenu(marker.entry, marker) end
				if button ~= "LeftButton" then return end
				local action = marker.action
				if action.press and action.press.ready and not action.press.ready() then
					return WC.Say("Waiting for the auction house. Press again when ready.")
				end
				if action.confirmed then tool.confirming = nil end
				marker.changed = nil
				if not action.macro then tool.clicked = action end
				self:SetAttribute("macrotext1", action.macro or ("/run WCToolClick(%q)"):format(tool.name))
			end
		end)
		b:SetScript("PostClick", function(self)
			self:Disarm()
			tool.clicked = nil
			if not InCombatLockdown() then self:SetAttribute("macrotext1", nil) end
			tool:Later()
		end)
		local x0, y0, w0, h0, l0, v0, bw0, bh0, k0, level0, layer0
		function b:Position()
			if InCombatLockdown() then return end
			if not valid() then return self:Hide() end
			local x, y, w, h = viewport:GetRect()
			local l, v, bw, bh = marker:GetRect()
			if not x or not l or v + bh <= y or v >= y + h then return self:Hide() end
			local k = viewport:GetEffectiveScale() / UIParent:GetEffectiveScale()
			local level, layer = marker:GetFrameLevel() + 4, viewport:GetFrameStrata()
			if x ~= x0 or y ~= y0 or w ~= w0 or h ~= h0 or l ~= l0 or v ~= v0 or bw ~= bw0 or bh ~= bh0
				or k ~= k0 or level ~= level0 or layer ~= layer0 then
				self:Disarm()
				x0, y0, w0, h0, l0, v0, bw0, bh0, k0, level0, layer0 = x, y, w, h, l, v, bw, bh, k, level, layer
				clip:SetScale(k)
				clip:SetFrameStrata(layer)
				clip:SetFrameLevel(level)
				clip:ClearAllPoints()
				clip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
				clip:SetSize(w, h)
				self:ClearAllPoints()
				self:SetPoint("BOTTOMLEFT", clip, "BOTTOMLEFT", l - x, v - y)
				self:SetSize(bw, bh)
			end
			if not self:IsShown() then self:Show() end
		end
		marker:HookScript("OnHide", function()
			b:Disarm()
			if not InCombatLockdown() then b:Hide() end
		end)
		marker:HookScript("OnUpdate", function() b:Position() end)
	end
	local label = marker.action.label
	-- The marker owns the size. SetLabel would resize the secure surface.
	if not marker.entry and surface:GetText() ~= label then surface:SetText(label) end
	surface:Position()
end

function WC.RowAction(it, press, of)
	local a = S.Terms(it, press, of)
	a.press = press
	a.disabled = WC.Row.Cant(it) or press.wait and "Waiting" or not press.reserve and press.ready and not press.ready() and "Waiting for the auction house"
	a.secure = press.secure or press.hold or press.macro
	a.run = press.fn and function() press.fn(it) end
	return a
end

-- a verb laid on a marker (a command's row, a verb's button) of tool's page: a secure one's surface over
-- it, armed only by a press begun with the terms it shows; anything else none
function WC.RowPressSurface(tool, marker, action, viewport, owner)
	local page, old = tool:Top(), marker.action
	local same = marker.page == page and marker.owner == owner
	if not (same and S.Same(old, action)) then
		marker.changed = same and old and action and old.label == action.label
			and (marker.down or marker.surface and marker.surface.down) or nil
		marker.down = nil
		if marker.surface then marker.surface:Disarm() end
	end
	marker.page, marker.owner, marker.action = page, owner, action
	if action and action.secure and (not action.confirm or action.confirmed) and not action.disabled then
		macroSurface(tool, marker, viewport)
	elseif marker.surface and not InCombatLockdown() then
		marker.surface:Hide()
	end
end

local function verbButton(parent, owner)
	local b = S.Button(parent)
	WC.MarkIgnored(b)
	b:SetMotionScriptsWhileDisabled(true)
	b:HookScript("OnMouseDown", function(self, button)
		self.pressed = true
		self.down = button == "LeftButton" and self:IsEnabled() and self.action
	end)
	b:HookScript("OnEnter", function(self)
		local why = self.action and self.action.disabled
		if self.inHead and type(why) == "string" then
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:SetText(why, 1, 1, 1, 1, true)
			GameTooltip:Show()
		end
	end)
	b:HookScript("OnLeave", function(self)
		self.down = nil
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
	end)
	b:HookScript("OnHide", function(self) self.down = nil end)
	b:SetScript("OnClick", function(self, button)
		if button and button ~= "LeftButton" or not WC.Mouse() then return end
		-- Native Button:Click can invoke a plain verb without physical mouse edges.
		-- Snapshot that activation before the same release-time redraw.
		if not self.pressed and self.action then self.down = self.action end
		self.pressed = nil
		owner:Draw()
		local down, a = self.down, self.action
		self.down = nil
		if a and self:IsVisible() and self.page == owner:Top() and S.Same(down, a)
			and (not a.secure or a.confirm and not a.confirmed) and not a.disabled and not WC.Row.Fight(a) then
			self.changed = nil
			owner:Act(a, self.owner)
		end
	end)
	return b
end

local function buttonAt(buttons, i, parent, owner, action)
	local b = buttons[i] or verbButton(parent, owner)
	buttons[i] = b
	b:ClearAllPoints()
	b:SetLabel(action.label, action.also)
	b:SetEnabled(not action.disabled and not WC.Row.Fight(action))
	b:Show()
	return b
end

function WC.PageHeader(head, opts)
	local h = { buttons = {} }
	local back = WC.ChildFrame("Button", head, true)
	WC.MarkIgnored(back)
	local arrow = back:CreateTexture(nil, "ARTWORK")
	arrow:SetSize(24, 24)
	arrow:SetPoint("LEFT")
	arrow:SetAtlas("common-icon-backarrow")
	arrow:SetVertexColor(unpack(S.BRONZE_LIT))
	back:SetScript("OnClick", opts.back)
	local caption = S.Font(back, S.FONT.caption)
	caption:SetPoint("LEFT", arrow, "RIGHT", 2, S.HeadLine(S.SIZE.caption))
	caption:SetWordWrap(false)
	h.back, h.backText, h.trail = back, caption, S.Trail(head, opts.pick, opts.trail)
	if opts.indicators then h.indicators = S.HeadIndicators(head, opts.indicators) end
	h.state = S.Font(head, S.FONT.row)
	h.age = S.Font(head, S.FONT.caption)
	for _, f in ipairs({h.state, h.age}) do f:SetJustifyH("RIGHT"); f:SetWordWrap(false) end
	h.progress = S.Progress(head)
	h.progress:SetHeight(18)
	h.progress:Hide()
	local buttons = h.buttons
	function h:Draw(names, words, age, statusWidth, verbs, backText)
		local x = opts.inset or 0
		if self.indicators then x = x + self.indicators:Draw() end
		back:ClearAllPoints()
		back:SetPoint("LEFT", head, "LEFT", x + (opts.backOffset or -6), 0)
		caption:SetShown(backText ~= nil)
		caption:SetWidth(0)
		caption:SetText(backText or "")
		-- Keep the original Compendium cross-trail label cap.
		local title = math.min(140, caption:GetStringWidth())
		caption:SetWidth(title)
		local bw = (opts.backGap or 24) + (backText and title + 2 or 0)
		back:SetSize(24 + (backText and title + 2 or 0), 24)
		back:SetShown(#names > 1)
		if #names > 1 then x = x + bw end
		local taken = opts.edge or 0
		verbs = WC.Mouse() and verbs or nil
		for i, a in ipairs(verbs or {}) do
			local b = buttonAt(buttons, i, head, opts.owner, a)
			b.inHead = true
			b:SetPoint("RIGHT", head, "RIGHT", -taken, 0)
			WC.RowPressSurface(opts.owner, b, a, head, head)
			taken = taken + b:GetWidth() + GAP
		end
		S.HideUnused(buttons, #(verbs or {}))
		-- Nav.Fold reduces a deep trail to its first crumb, fold and title.
		-- Limit the status by that geometry, independent of its current words.
		local available = head:GetWidth() - x - taken - GAP
		local minimum = self.trail:MinWidth(math.min(#names, 3))
		local slot = math.min(statusWidth == true and STATUS_W or statusWidth or 0, math.max(0, available - minimum))
		self.state:SetWidth(0)
		self.state:SetText(words or "")
		local sw = math.min(slot, self.state:GetStringWidth())
		self.state:SetWidth(math.max(1, sw))
		self.state:ClearAllPoints()
		self.state:SetPoint("RIGHT", head, "RIGHT", -taken, S.HeadLine(S.SIZE.row))
		local left = sw > 0 and sw + GAP or 0
		for _, f in ipairs({self.age, self.progress}) do
			f:ClearAllPoints()
			f:SetPoint("RIGHT", head, "RIGHT", -(taken + left), f == self.age and S.HeadLine(S.SIZE.caption) or 0)
			f:SetWidth(math.max(1, slot - left))
		end
		self.age:SetText(age or "")
		local room = math.max(1, available - slot)
		self.trail:Lay(WC.Nav.Fold(names, function(texts) return self.trail:Fits(texts, room) end), x, room)
	end
	return h
end

-- Monotonic single-bar multi-stage wait controller for a PageHeader's progress bar.
-- A wait spanning stages 1..N anchors at the first pending stage `from`, advancing
-- strictly forward across stage handoffs. On completion during a settling draw
-- (`drawn == true`), calls `progress:End(onEnded)` for the same owner, or hides
-- immediately if the player navigated away.
-- Defer showing the bar on unmeasured waits shorter than ONSET so warm 1-2 frame
-- page transitions never flash a bar + fade-out.
local WAIT_ONSET = 0.15
function WC.PageWait(progress, onEnded)
	local wait = {}
	local waitKey, ended
	local text = progress.text
	text:SetWordWrap(false)
	local function fit()
		local w = wait.current
		if not (w and w.shown) then return end
		local width = progress:GetWidth()
		text:SetWidth(0)
		text:SetText(w.words)
		if w.percent and text:GetStringWidth() > width then text:SetText(w.percent) end
		text:SetWidth(math.max(1, width))
	end
	progress:SetScript("OnSizeChanged", fit)
	function wait:Update(owner, done, total, words, stage, stages, drawn, withPct)
		if done == nil then
			local w = self.current
			if drawn and w then
				self.current, waitKey = nil, nil
				if w.shown and w.place == owner then
					ended = owner
					progress:End(function()
						ended = nil
						if onEnded then onEnded() end
					end)
				elseif w.shown then
					progress:Hide()
				end
			elseif drawn and ended and ended ~= owner then
				ended = nil
				progress:Hide()
			end
			return false
		end
		stage, stages = stage or 1, stages or 1
		local now = GetTime and GetTime() or 0
		local w = self.current
		if not (w and w.place == owner) then
			if ended or (w and w.shown) then progress:Hide() end
			w = { place = owner, from = stage, f = 0, at = now, shown = false }
			self.current, ended, waitKey = w, nil, nil
		end
		local measured = total ~= nil and total > 0
		local share = measured and math.max(0, math.min(done, total) / total) or 0
		local raw = (stage - w.from + share) / math.max(1, stages - w.from + 1)
		w.f = math.max(w.f or 0, math.max(0, math.min(1, raw)))
		w.percent = withPct and measured and ("%d%%"):format(math.min(99, math.floor(100 * w.f))) or nil
		w.words = words and w.percent and words .. "  " .. w.percent or words or ("%d%%"):format(math.floor(100 * w.f))
		if not w.shown and not measured and (now - w.at) < WAIT_ONSET then
			return true
		end
		w.shown = true
		local key = w.f .. " " .. w.words
		if key ~= waitKey then
			waitKey = key
			progress:Set(w.f, 1, w.words)
			fit()
		end
		progress:Show()
		return true
	end
	function wait:Cancel()
		self.current, waitKey, ended = nil, nil, nil
		progress:Hide()
	end
	function wait:Active() return self.current ~= nil end
	function wait:Shown() return (self.current ~= nil and self.current.shown == true) or progress:IsShown() end
	return wait
end

function WC.VerbDock(parent, owner, opts)
	local host = WC.ScrollHost(parent, { step = BUTTON_H + GAP })
	local dock, shelf = host.scroll, host.content
	local rule = S.QuietRule(dock, "ARTWORK")
	rule:SetPoint("TOPLEFT", dock, "TOPLEFT")
	rule:SetPoint("TOPRIGHT", dock, "TOPRIGHT")
	dock:ClearAllPoints()
	local buttons, note = {}, S.Font(shelf, S.FONT.caption)
	local d = { frame = dock, buttons = buttons, height = 0 }
	function d:Reserve(rows)
		self.height = rows > 0 and math.min(2, rows) * (BUTTON_H + GAP) + GAP or 0
		return self.height
	end
	-- Wrapped docks use the same button font and padding as the painted row.
	function d:Rows(verbs, width)
		if #verbs < 2 then return #verbs end
		if not self.measure then
			self.measure = S.Button(shelf)
			self.measure:Hide()
		end
		local room = host:Width(width) - GAP
		for _, a in ipairs(verbs) do
			self.measure:SetLabel(a.label, a.also)
			room = room - self.measure:GetWidth() - GAP
			if room < 0 then return 2 end
		end
		return 1
	end
	function owner:Act(a, ident)
		if a.confirm and not a.confirmed then
			self.confirming = { place = self:Top(), ident = ident, action = a }
			return self:Draw()
		end
		self.confirming = nil
		a.run()
		self:Later()
	end
	function d:Lay(verbs, ident, width)
		rule:Fit()
		local asked = owner.confirming
		if asked then
			local match
			for _, a in ipairs(verbs) do
				if asked.place == owner:Top() and asked.ident == ident and S.Same(asked.action, a) and not a.disabled then match = a break end
			end
			if match then
				verbs = { setmetatable({ confirmed = true }, { __index = match }), { label = "Cancel", run = function() owner.confirming = nil end } }
			else owner.confirming, asked = nil, nil end
		end
		local room = math.max(1, host:Width(width) - 2 * GAP)
		local x, y = GAP, GAP
		note:SetShown(asked ~= nil)
		if asked then
			note:ClearAllPoints()
			note:SetPoint("TOPLEFT", GAP, -y)
			note:SetWidth(room)
			note:SetText(asked.action.confirm)
			y = y + note:GetStringHeight() + GAP
		end
		for i, a in ipairs(verbs) do
			local b = buttonAt(buttons, i, shelf, owner, a)
			local w = math.min(room, b:GetWidth())
			if i > 1 and (not opts.wrap or x + w > room + GAP) then x, y = GAP, y + BUTTON_H + GAP end
			b:SetWidth(w)
			b:SetPoint("TOPLEFT", shelf, "TOPLEFT", x, -y)
			WC.RowPressSurface(owner, b, a, dock, ident)
			local why = type(a.disabled) == "string" and a.disabled or b.changed and "Terms changed" or a.context
			if why and not opts.wrap then
				b.why = b.why or S.Font(shelf, S.FONT.caption)
				b.why:SetPoint("LEFT", b, "RIGHT", GAP, 0)
				b.why:SetJustifyH("LEFT")
				b.why:SetWordWrap(false)
				b.why:SetWidth(math.max(1, room - w - GAP))
				b.why:SetText(why)
			end
			if b.why then b.why:SetShown(why ~= nil) end
			x = x + w + GAP
		end
		for i = #verbs + 1, buttons.used or 0 do
			buttons[i]:Hide()
			if buttons[i].why then buttons[i].why:Hide() end
		end
		buttons.used = #verbs
		local height = y + BUTTON_H + GAP
		shelf:SetHeight(height)
		dock:SetHeight(math.max(1, self.height))
		dock:SetShown(self.height > 0)
		host:Overflow()
		local changed = self.ident ~= ident or self.place ~= owner:Top()
		self.ident, self.place = ident, owner:Top()
		dock:SetVerticalScroll(changed and 0 or math.min(dock:GetVerticalScroll(), math.max(0, height - self.height)))
	end
	return d
end

function WC.PaintListRow(row, it, opts)
	row:SetLines(it.name or "", it.detail)
	row:SetIcon(it.icon, it.atlas and true or nil, it.iconSize, it.tint)
	if row.icon then row.icon:SetAlpha(it.iconAlpha or 1) end
	row:SetRight(it.right)
	row:SetSpine(it.spine)
	row:SetState(it.state)
	row:SetChevron(it.kind == "door" and not it.slab)
	row:SetBar(it.bar)
	row:SetMark(type(it.mark) == "table" and it.mark or it.mark and S.GOLD)
	row:SetHint(it.tone == "hint" or it.tone == "dim" or it.tone == "unseen" or it.hint)
	local dim = WC.Row.IsDim(it)
	row:SetDim(dim)
	row:SetChosen(opts.lit and not dim)
	row.noHover = opts.widget or WC.Row.PointerLit(it)
	S.HoverRefresh(row)
	row:SetInert(not WC.Row.IsStop(it))
	row:SetHold(opts.hold and opts.hold.ident == it.ident and opts.hold or nil, it.action and it.action.wait and not opts.landed, opts.landed)
	local a = WC.Mouse() and it.kind == "command" and not dim and WC.Row.Action(it)
	WC.RowPressSurface(opts.owner, row, a and WC.RowAction(it, a, it.ident) or nil, opts.viewport)
end
