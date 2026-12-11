-- Mouse controls for a tool page. A door or a command is lit while the pointer is on it, its pane
-- shown, and one click goes in or acts; neither is ever selected. A thing selects on click, stays
-- lit and shows its named actions at the foot of its pane. Fields edit in place. Page verbs appear
-- in the header and the context menu.
-- A secure button sits over each protected action. It checks the visible target and
-- its terms on release and clears its macro immediately after the click.
local S = WC.Style
local PAGE = {} -- the owner of the header's verbs: the place, whichever thing is selected

-- The secure surface a macro verb is clicked through: a clipped button of its own over the verb's
-- button, placed in screen units, so neither its parent nor its anchor protects the page. Every page of
-- rows presses through it (a tool page, the agent's panel: WC.RowSurface). tool: the page, named
-- (WC.RowOwner) with Top(), Draw(), Later(), Hover(marker, on) and VerbMenu(entry, marker); marker:
-- the row or button, with action (WC.RowAction), page (the place it was laid for) and token.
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
			return m:IsVisible() and m.action and m.action.secure and not m.action.disabled and m.page == tool:Top()
				and WC.Mouse() and not InCombatLockdown()
		end
		function b:Disarm() self.down, self.downButton = nil, nil end
		b:HookScript("OnMouseDown", function(self, button)
			self.down = valid() and (marker.token or true) or nil
			self.downButton = button
		end)
		b:HookScript("OnLeave", b.Disarm)
		b:HookScript("OnHide", b.Disarm)
		b:SetScript("PreClick", function(self, button)
			-- the terms read again as the release comes: a verb whose terms changed is laid anew and
			-- disarmed (set, below)
			if WC.Mouse() and not InCombatLockdown() then tool:Draw() end
			self:Position()
			local down = self.downButton == button and self.down
			self:Disarm()
			if InCombatLockdown() then return end
			self:SetAttribute("macrotext1", nil)
			if down and self:IsVisible() and valid() and (marker.token or true) == down then
				if button == "RightButton" and marker.entry then return tool:VerbMenu(marker.entry, marker) end
				if button ~= "LeftButton" then return end
				local action = marker.action
				if action.before then action.before() end
				marker.changed = nil
				if not action.macro then tool.clicked = action end
				self:SetAttribute("macrotext1", action.macro or ("/run WCToolClick(%q)"):format(tool.name))
			end
		end)
		b:SetScript("PostClick", function(self)
			self.down = nil
			tool.clicked = nil
			if not InCombatLockdown() then self:SetAttribute("macrotext1", nil) end
			tool:Later()
		end)
		function b:Position()
			if InCombatLockdown() then return end
			if not valid() then return self:Hide() end
			local x, y, w, h = viewport:GetRect()
			local l, v, bw, bh = marker:GetRect()
			if not x or not l or v + bh <= y or v >= y + h then return self:Hide() end
			local k = viewport:GetEffectiveScale() / UIParent:GetEffectiveScale()
			local level, layer = marker:GetFrameLevel() + 4, viewport:GetFrameStrata()
			local at = table.concat({ x, y, w, h, l, v, bw, bh, k, level, layer }, ":")
			if at ~= self.at then
				self.down, self.at = nil, at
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
			self:Show()
		end
		marker:HookScript("OnHide", function()
			b:Disarm()
			if not InCombatLockdown() then b:Hide() end
		end)
		marker:HookScript("OnUpdate", function() b:Position() end)
	end
	local label = marker.action.label
	if not marker.entry and surface:GetText() ~= label then
		surface:SetLabel(label)
		surface.at = nil
	end
	surface:Position()
end

WC.RowSurface = macroSurface

-- a verb's action; of, what it is the verb of (its row's identity, a menu command's own key), begins
-- its token
local function rowAction(it, press, of)
	local cant = WC.RowRules.CantOf(it) or it.wait and "Waiting" or press.ready and not press.ready() and "Waiting for the auction house"
	return { label = press.words, press = press, disabled = cant, secure = press.secure or press.hold or press.macro,
		token = table.concat({ of, press.words, tostring(press.expect or ""), press.macro or "", tostring(it.mouseToken or "") }, "|"),
		macro = press.macro, before = press.before and function() press.before(it) end,
		run = press.fn and function() press.fn(it) end }
end
WC.RowAction = rowAction

-- a verb laid on a marker (a command's row, a verb's button) of tool's page: a secure one's surface over
-- it, armed only by a press begun with the terms it shows; anything else none
function WC.RowPressSurface(tool, marker, action, viewport)
	if action and action.secure and not action.disabled then
		if marker.surface and (marker.page ~= tool:Top() or marker.token ~= action.token) then marker.surface:Disarm() end
		marker.page, marker.token, marker.action = tool:Top(), action.token, action
		macroSurface(tool, marker, viewport)
	elseif marker.surface then
		marker.action = nil
		marker.surface:Disarm()
		if not InCombatLockdown() then marker.surface:Hide() end
	end
end

function WC.ToolMouse(tool, p)
	local body, detail, head = tool.body, tool.detail, tool.head
	function tool:CommandSurface(row, item, viewport)
		local press = item.kind == "command" and WC.Mouse() and self.PressOf(item)
		WC.RowPressSurface(self, row, press and rowAction(item, press, item.ident) or nil, viewport)
	end
	-- a verb's button: acts on its release only when its press began on it with the same terms, on
	-- the same place and thing (a refresh, a scroll or a changed price between them: nothing)
	local function verbButton(parent)
		local b = S.Button(parent)
		WC.MarkIgnored(b)
		b:HookScript("OnMouseDown", function(self, button)
			self.down = button == "LeftButton" and self:IsEnabled() and (self.token or true) or nil
		end)
		-- a verb that cannot act now keeps its name, greyed; why is its tooltip (a header has no room
		-- beside it: "Not here" stood where Scan's name belonged, the player, 2026-12-08)
		b:SetMotionScriptsWhileDisabled(true)
		b:HookScript("OnEnter", function(self)
			local why = self.action and type(self.action.disabled) == "string" and self.action.disabled
			if why and self.inHead then
				GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
				GameTooltip:SetText(why, 1, 1, 1, 1, true)
				GameTooltip:Show()
				self.tipShown = true
			end
		end)
		b:HookScript("OnLeave", function(self)
			self.down = nil
			if self.tipShown then self.tipShown = nil; GameTooltip:Hide() end
		end)
		b:HookScript("OnHide", function(self) self.down = nil end)
		b:SetScript("OnClick", function(self, button)
			-- the terms read again as the release comes: a verb whose terms changed since its press
			-- is laid anew and disarmed (set)
			if self.down and WC.Mouse() then tool:Draw() end
			local down, a = self.down, self.action
			self.down = nil
			if button ~= "LeftButton" or not a or a.secure or a.disabled or not WC.Mouse() then return end
			if down ~= (self.token or true) or self.page ~= tool:Top() or (self.owner ~= PAGE and self.owner ~= tool.verbsOf) then return end
			self.changed = nil
			tool:Act(a, self.owner)
		end)
		return b
	end
	-- a verb laid on a button; a press on it whose terms changed before its release is let go, and
	-- the button says so until it is pressed again or is another thing's
	local function set(b, a, owner)
		local same = b.page == tool:Top() and b.owner == owner
		if not same or b.token ~= a.token or b.label ~= a.label then
			b.changed = same and b.label == a.label and (b.down ~= nil or (b.surface and b.surface.down ~= nil)) or nil
			b.down = nil
			if b.surface then b.surface:Disarm() end
		end
		b.page, b.owner, b.token, b.label, b.action = tool:Top(), owner, a.token, a.label, a
		b:SetLabel(a.label)
		b:SetEnabled(not a.disabled and not WC.CombatOff(a))
		b:Show()
	end

	-- A destructive menu entry asks for its named confirmation in the pane.
	function tool:Act(a, owner)
		if a.confirm and not a.confirmed then
			self.confirming = { ident = owner, label = a.label, terms = a.confirm, token = a.token }
			return self:Draw()
		end
		self.confirming = nil
		a.run()
		self:Later()
	end

	-- The page's verbs at the right end of the header band.
	local heads = {}
	function tool:HeadVerbs()
		local verbs = WC.Mouse() and self.pageVerbs or {}
		local x = 0
		for i, v in ipairs(verbs) do
			local b = heads[i] or verbButton(head)
			b.inHead = true
			heads[i] = b
			set(b, v, PAGE)
			b:ClearAllPoints()
			b:SetPoint("RIGHT", head, "RIGHT", -(S.HEAD_END + x), 0)
			x = x + b:GetWidth() + 6
		end
		for i = #verbs + 1, #heads do heads[i]:Hide() end
		return x > 0 and x + 6 or 0
	end

	-- The dock: the selected thing's verbs, a column of named buttons at the bottom of the panel,
	-- under what the panel reads (a long list of them scrolls within half the panel). A child of the
	-- body, not of the panel: the panel's foot is raised over it.
	local dock = CreateFrame("ScrollFrame", nil, body)
	local shelf = CreateFrame("Frame", nil, dock)
	shelf:SetSize(1, 1)
	dock:SetScrollChild(shelf)
	local rail = CreateFrame("Frame", nil, dock)
	rail:SetPoint("TOPRIGHT")
	rail:SetPoint("BOTTOMRIGHT")
	rail:SetWidth(WC.ScrollBar.ROOM)
	WC.MarkIgnored((WC.ScrollBar.Build(rail, dock, 0, dock:GetFrameLevel() + 2)))
	dock:EnableMouseWheel(true)
	dock:SetScript("OnMouseWheel", function(self, d)
		self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - d * 36)))
	end)
	dock:Hide()
	local note = S.Font(shelf, S.FONT.caption)
	note:SetJustifyH("LEFT")
	note:SetWordWrap(true)
	local buttons = {}
	local lastIdent, lastPlace
	-- tool:Verbs(verbs, ident): the dock for the thing whose row is `ident` (nil: the place's own: a
	-- form's Post). Open first for a thing with an inside; a confirmation asked stands in their place.
	function tool:Verbs(verbs, ident)
		local it = self:Chosen()
		if it and it.ident == ident and it.kind == "thing" and it.go and self.layout ~= "full" then
			local inside = it.go
			table.insert(verbs, 1, { label = "Open", run = function() self:Push(inside) end })
		end
		local asked = self.confirming
		local confirm
		if asked and asked.ident == ident then
			for _, a in ipairs(verbs) do
				if a.label == asked.label and a.confirm == asked.terms and a.token == asked.token and not a.disabled then confirm = a break end
			end
		end
		if confirm then
			confirm.confirmed = true
			verbs = { confirm, { label = "Cancel", run = function() self.confirming = nil end } }
		else
			self.confirming, asked = nil, nil
		end
		self.verbsOf, self.verbs = ident, verbs
		local changed = lastIdent ~= ident or lastPlace ~= self:Top()
		lastIdent, lastPlace = ident, self:Top()
		-- the dock the pane's width, its buttons 8 in from both its sides (the room a button's glow under
		-- the pointer takes inside the dock's clip)
		local width = math.max(1, self.detailWidth)
		local y = 4
		if asked then
			note:SetWidth(width - 16)
			note:ClearAllPoints()
			note:SetPoint("TOPLEFT", 8, -y)
			note:SetText(asked.terms)
			note:Show()
			y = y + note:GetStringHeight() + 8
		else
			note:Hide()
		end
		local n = 0
		for _, a in ipairs(verbs) do
			n = n + 1
			local b = buttons[n] or verbButton(shelf)
			buttons[n] = b
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", 8, -y)
			set(b, a, ident)
			local why = type(a.disabled) == "string" and a.disabled or b.changed and "Terms changed" or a.context
			if why then
				local f = b.why or S.Font(shelf, S.FONT.caption)
				b.why = f
				f:ClearAllPoints()
				f:SetPoint("LEFT", b, "RIGHT", 6, 0)
				f:SetJustifyH("LEFT")
				f:SetWordWrap(false)
				f:SetHeight(20)
				f:SetText(why)
			end
			if b.why then b.why:SetShown(why ~= nil) end
			y = y + b:GetHeight() + 8
		end
		for i = n + 1, #buttons do
			buttons[i]:Hide()
			if buttons[i].why then buttons[i].why:Hide() end
		end
		local high = (n > 0 or asked) and math.min(y, math.max(1, math.floor(body:GetHeight() / 2))) or 0
		local room = math.max(1, width - (y > high and WC.ScrollBar.ROOM or 0) - 16)
		for i = 1, n do
			local b = buttons[i]
			b:SetWidth(math.min(room, b:GetWidth()))
			if b.why then b.why:SetWidth(math.max(1, room - b:GetWidth() - 6)) end
		end
		dock:ClearAllPoints()
		dock:SetPoint("BOTTOMLEFT", body, "BOTTOMRIGHT", -self.detailWidth, 0)
		dock:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
		dock:SetHeight(math.max(1, high))
		dock:SetShown(high > 0)
		rail:SetShown(y > high and high >= 64)
		shelf:SetSize(width, y)
		dock:SetVerticalScroll(changed and 0 or math.min(dock:GetVerticalScroll(), math.max(0, y - high)))
		for i = 1, n do
			if buttons[i].action.secure then macroSurface(self, buttons[i], dock)
			elseif buttons[i].surface and not InCombatLockdown() then buttons[i].surface:Hide() end
		end
		-- the panel's foot over the dock: what it reads never runs under the buttons
		self.verbHeight = high > 0 and high + 6 or 0
		detail:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, self.verbHeight + (self.formHeight or 0))
	end
	function tool:HideVerbs()
		self.verbsOf, self.verbs, self.verbHeight = nil, nil, nil
		dock:Hide()
	end

	local function extra(it, m)
		if m.command then
			local a = rowAction(m.command, m.command.press, m.command.key)
			a.hold, a.confirm = m.command.press.hold, a.label .. " ? " .. it.name
			return a
		end
		return { label = m[1], run = function() m[2](it) end, hold = m.hold,
			confirm = m.hold and ("%s: %s?"):format(m[1], it.name or "") or nil }
	end
	function tool:More(it)
		local entries = {}
		for _, m in ipairs(it and it.menu or {}) do entries[#entries + 1] = extra(it, m) end
		for _, v in ipairs(self.pageVerbs or {}) do entries[#entries + 1] = v end
		return entries
	end
	-- the row's own verbs, where its panel names none
	function tool:RowVerbs(it)
		local verbs = {}
		local press = it.press
		if press and press.words then
			verbs[#verbs + 1] = rowAction(it, press, it.ident)
		elseif self.CantOf(it) then
			-- a press that cannot act now: why, where its button would stand (the controller's legend says
			-- it where cross's word would)
			verbs[#verbs + 1] = { label = self.CantOf(it), disabled = true, run = function() end }
		end
		local sq = it.square
		if sq then verbs[#verbs + 1] = { label = sq.words, run = function() sq.fn(it) end } end
		for _, m in ipairs(it.menu or {}) do
			if not m.form then verbs[#verbs + 1] = extra(it, m) end
		end
		return verbs
	end

	-- a right click on a row (a thing already selected and drawn; a door or command never selected):
	-- its verbs that do not spend, then the page's, as a menu
	function tool:VerbMenu(it, owner)
		if not owner then return end
		local function current()
			local now = it.kind == "thing" and self:Chosen() or owner.entry
			return self:More(now and now.ident == it.ident and now or nil)
		end
		local entries = current()
		if #entries == 0 then return end
		local page, ident = self:Top(), it.ident
		if WC.InCombat() and WC.ShowMenu then
			local list = {}
			for i, v in ipairs(entries) do
				-- Mouse mode retains native named click confirmation via self:Act (no drawer hold).
				list[#list + 1] = { v.label, function()
					self:Draw()
					local now = current()[i]
					if self:Top() == page and owner.entry and owner.entry.ident == ident and (it.kind ~= "thing" or self.chosen == ident)
						and p:IsVisible() and WC.Mouse() and now and now.label == v.label and now.token == v.token and not now.disabled then
						self:Act(now, ident)
					end
				end, secure = v.secure, noCombat = v.noCombat, off = function() return WC.CombatOff(v) or v.disabled end }
			end
			return WC.ShowMenu(list, owner)
		end
		MenuUtil.CreateContextMenu(owner, function(_, m)
			m:CreateTitle(it.name or "")
			for i, v in ipairs(entries) do
				local button = m:CreateButton(v.label, function()
					self:Draw()
					local now = current()[i]
					if self:Top() == page and owner.entry and owner.entry.ident == ident and (it.kind ~= "thing" or self.chosen == ident)
						and p:IsVisible() and WC.Mouse() and now and now.label == v.label and now.token == v.token and not now.disabled then
						self:Act(now, ident)
					end
				end)
				if v.disabled then button:SetEnabled(false) end
			end
		end)
	end

	-- Lay the selected thing's dock first. Its real height anchors the form and
	-- chart on the same draw, even when a changed selection has more buttons.
	function tool:BeginPanel(shown)
		if not WC.Mouse() or self.layout == "full" then
			self.confirming = nil
			return self:HideVerbs()
		end
		local verbs = shown and shown.kind == "thing" and self:RowVerbs(shown) or {}
		self:Verbs(verbs, shown and shown.ident)
	end
end
