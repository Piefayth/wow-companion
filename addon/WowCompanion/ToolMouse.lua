-- Mouse controls for a tool page. A door opens on click. A thing selects on click and
-- shows its named actions at the foot of its pane. Fields edit in place. A command acts
-- from its row. Page verbs appear in the header and the context menu.
-- A secure button sits over each protected action. It checks the visible target and
-- its terms on release and clears its macro immediately after the click.
local S = WC.Style
local gatePress = WC.Press -- Core's gate, taken at load (Engine.lua)
local PAGE = {} -- the owner of the header's verbs: the place, whichever thing is selected

-- The secure surface a macro verb is clicked through: a clipped button of its own over the verb's
-- button, placed in screen units, so neither its parent nor its anchor protects the page.
local function macroSurface(tool, marker, viewport)
	if InCombatLockdown() then return end
	local surface = marker.surface
	if not surface then
		local clip = WC.ChildFrame("Frame", UIParent, true)
		clip:SetClipsChildren(true)
		clip:EnableMouse(false)
		local b = WC.ChildFrame("Button", clip, true, nil, "SecureActionButtonTemplate,SecureHandlerStateTemplate")
		if marker.entry then
			S.RowHover(b)
			S.RowPressed(b)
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

function WC.ToolMouse(tool, p)
	local body, detail, head = tool.body, tool.detail, tool.head
	local function rowAction(it, press)
		local cant = tool.CantOf(it) or it.wait and "Waiting" or press.ready and not press.ready() and "Waiting for the auction house"
		return { label = press.words, disabled = cant, secure = press.secure or press.hold or press.macro,
			token = table.concat({ it.key, press.words, tostring(press.expect or ""), press.macro or "", tostring(it.mouseToken or "") }, "|"),
			macro = press.macro, before = press.before and function() press.before(it) end,
			run = press.fn and function() press.fn(it) end }
	end
	function tool:CommandSurface(row, item, viewport)
		local press = item.kind == "command" and WC.Mouse() and self.PressOf(item)
		if press and (press.secure or press.macro or press.hold) then
			local action = rowAction(item, press)
			if row.surface and (row.page ~= self:Top() or row.token ~= action.token) then row.surface:Disarm() end
			row.page, row.token, row.action = self:Top(), action.token, action
			macroSurface(self, row, viewport)
		elseif row.surface then
			row.action = nil
			row.surface:Disarm()
			if not InCombatLockdown() then row.surface:Hide() end
		end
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
			if down ~= (self.token or true) or self.page ~= tool:Top() or (self.owner ~= PAGE and self.owner ~= tool.verbsKey) then return end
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
		b:SetEnabled(not a.disabled and not (a.secure and InCombatLockdown()))
		b:Show()
	end

	-- a verb acted on: confirmed first when it asks, else run (one that acts at the house inside the
	-- player's press: never a tail call, which the gate refuses)
	function tool:Act(a, owner)
		if a.confirm and not (self.confirming and self.confirming.verb == a) then
			self.confirming = { key = owner, verb = a }
			return self:Draw()
		end
		self.confirming = nil
		if a.token then
			gatePress(a.label, a.run)
		else
			a.run()
		end
		self:Later()
	end

	-- The page's verbs, at the header band's right end: the place's own, its square, its commands
	-- (place.commands). -> the room they take
	local heads = {}
	function tool:HeadVerbs(place)
		local verbs = {}
		if WC.Mouse() then
			for _, v in ipairs(self.pageVerbs) do verbs[#verbs + 1] = v end
			local sq = place.square
			if sq then verbs[#verbs + 1] = { label = sq.words, run = function() sq.fn(nil) end } end
			for _, it in ipairs(place.commands and place.commands(self) or {}) do
				local press = it.press
				if press and press.words then
					local cant = self.CantOf(it)
					verbs[#verbs + 1] = { label = press.words, disabled = cant or it.wait or nil,
						token = table.concat({ it.key, press.words, tostring(press.expect or "") }, "|"),
						run = function()
							local now = self.PressOf(it)
							if now == press and now.fn then now.fn(it) end
						end }
				end
			end
		end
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
	local lastKey, lastPlace
	-- tool:Verbs(verbs, key): the dock for thing `key` (nil: the place's own: a form's Post). Open
	-- first for a thing with an inside; a confirmation asked stands in their place.
	function tool:Verbs(verbs, key)
		self.verbsGiven = true
		local it = self:Chosen()
		if it and it.key == key and it.kind == "thing" and it.go and self.layout ~= "full" then
			local inside = it.go
			table.insert(verbs, 1, { label = "Open", run = function() self:Push(inside) end })
		end
		local asked = self.confirming
		if asked and asked.key ~= key then asked, self.confirming = nil, nil end
		if asked then
			verbs = { asked.verb, { label = "Cancel", run = function() self.confirming = nil end } }
		end
		self.verbsKey, self.verbs = key, verbs
		local changed = lastKey ~= key or lastPlace ~= self:Top()
		lastKey, lastPlace = key, self:Top()
		local width = math.max(1, self.detailWidth - 12)
		local y = 4
		if asked then
			note:SetWidth(width - 16)
			note:ClearAllPoints()
			note:SetPoint("TOPLEFT", 8, -y)
			note:SetText(asked.verb.confirm)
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
			set(b, a, key)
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
		detail:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, high > 0 and high + 6 or 0)
	end
	function tool:HideVerbs()
		self.verbsKey, self.verbs = nil, nil
		dock:Hide()
	end

	-- the row's own verbs, where its panel names none
	function tool:RowVerbs(it)
		local verbs = {}
		local press = it.press
		if press and press.words then
			verbs[#verbs + 1] = rowAction(it, press)
		elseif self.CantOf(it) then
			-- a press that cannot act now: why, where its button would stand (the controller's legend says
			-- it where cross's word would)
			verbs[#verbs + 1] = { label = self.CantOf(it), disabled = true, run = function() end }
		end
		local sq = it.square
		if sq then verbs[#verbs + 1] = { label = sq.words, run = function() sq.fn(it) end } end
		for _, m in ipairs(it.menu or {}) do
			verbs[#verbs + 1] = { label = m[1], run = function() m[2](it) end, confirm = m.hold and ("%s: %s?"):format(m[1], it.name or "") or nil }
		end
		return verbs
	end

	-- a right click on a thing (already selected and drawn): its verbs that do not spend, as a menu
	function tool:VerbMenu(it, owner)
		if not owner then return end
		local function current()
			local entries = {}
			for _, v in ipairs(self.verbsKey == it.key and self.verbs or {}) do
				if not (v.token or v.secure or v.disabled) then entries[#entries + 1] = v end
			end
			for _, v in ipairs(self.pageVerbs) do entries[#entries + 1] = v end
			return entries
		end
		local entries = current()
		if #entries == 0 then return end
		local page, key = self:Top(), it.key
		MenuUtil.CreateContextMenu(owner, function(_, m)
			m:CreateTitle(it.name or "")
			for i, v in ipairs(entries) do
				local button = m:CreateButton(v.label, function()
					self:Draw()
					local now = current()[i]
					if self:Top() == page and owner.entry and owner.entry.key == key and (it.kind ~= "thing" or self.chosen == key)
						and p:IsVisible() and WC.Mouse() and now and now.label == v.label and not now.disabled then
						self:Act(now, key)
					end
				end)
				if v.disabled then button:SetEnabled(false) end
			end
		end)
	end

	-- What a panel reads, over its verbs (the Counter's letters, listings and orders): words that wrap
	-- and money set coin by coin, in a scroll of their own when longer than the panel.
	-- tool:Details(entries, key, chart): entries { text } (words), { field, coins = { g, s, c },
	-- change = fn(i, text) } (money typed), { field, number = { text, change = fn(text) } } (a number
	-- typed), { field, choices = { names, chosen, pick = fn(i) } } (a dropdown), { buttons = { { label,
	-- run }, ... } } (a form's own controls, never a spend), or a verb (one with a label: verbs named
	-- here replace the row's own); chart: fn() drawing tool.chart over them, where the panel is tall
	-- enough.
	local host = WC.ChildFrame("Frame", detail, true)
	host:SetAllPoints()
	local scroll = WC.ChildFrame("ScrollFrame", host, true)
	local content = WC.ChildFrame("Frame", scroll, true)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	local bar = WC.ChildFrame("Frame", scroll, true)
	bar:SetPoint("TOPRIGHT")
	bar:SetPoint("BOTTOMRIGHT")
	bar:SetWidth(WC.ScrollBar.ROOM)
	WC.MarkIgnored((WC.ScrollBar.Build(bar, scroll, 0, scroll:GetFrameLevel() + 2)))
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, d)
		self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - d * 36)))
	end)
	local pool = {}
	-- a field typed cell by cell: a money field's coins (Tab to the next, as Blizzard's MoneyInputFrame
	-- does), or a number's one cell; an edit box over each cell
	local function typedField(number)
		local f
		if number then
			f = S.NumberField(content)
			f.cells = { f }
		else
			f = S.MoneyField(content)
		end
		for i, c in ipairs(f.cells) do
			local index = i
			local b = WC.ChildFrame("EditBox", UIParent, true)
			c.edit = b
			b:SetFontObject(_G[S.FONT.row])
			b:SetJustifyH("RIGHT")
			b:SetAutoFocus(false)
			b:SetPoint("LEFT", c, "LEFT", 4, 0)
			b:SetPoint("RIGHT", c.icon or c, c.icon and "LEFT" or "RIGHT", -4, 0)
			b:SetHeight(24)
			b:SetScript("OnTextChanged", function(self, user)
				if user and f.change then
					f.change(index, self:GetText())
					tool:Later()
				end
			end)
			b:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
			b:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
			b:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
			b:SetScript("OnTabPressed", function(self)
				local cells = f.cells
				local next = cells[(index - 1 + (IsShiftKeyDown() and -1 or 1)) % #cells + 1]
				if next and next.edit:IsShown() then next.edit:SetFocus() end
			end)
			b:SetScript("OnHide", function(self) self:ClearFocus() end)
			b:SetScript("OnEnter", function() c:SetStepped(false, false, true) end)
			b:SetScript("OnLeave", function() c:SetStepped(false, false, false) end)
			b:SetScript("OnUpdate", function(self) if not c:IsVisible() then self:Hide() end end)
			c:HookScript("OnHide", function() b:Hide() end)
			b:Hide()
			c.n:Hide()
			WC.MarkIgnored(b)
		end
		f.onCell = function(i)
			local b = f.cells[i].edit
			if b:IsShown() then b:SetFocus() end
		end
		if number then f.onClick = function() f.onCell(1) end end
		return f
	end
	local function hideTyped(f)
		f:Hide()
		for _, c in ipairs(f.cells) do c.edit:Hide() end
	end
	host:HookScript("OnHide", function()
		for _, cell in ipairs(pool) do
			if cell.coins then hideTyped(cell.coins) end
			if cell.number then hideTyped(cell.number) end
		end
	end)
	-- the typed field's boxes over its cells, at the panel's scale and over it; what they hold their
	-- values, never set while the player is typing in one
	local function showTyped(f, values, changed)
		local eff = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
		local strata, level = scroll:GetFrameStrata(), f:GetFrameLevel() + 4
		for j, c in ipairs(f.cells) do
			local b = c.edit
			b:SetScale(eff)
			b:SetFrameStrata(strata)
			b:SetFrameLevel(level)
			b:Show()
			if changed then b:ClearFocus() end
			local value = tostring(values[j])
			if b:GetText() ~= value and not b:HasFocus() then b:SetText(value) end
		end
	end
	-- a value chosen from a dropdown (its button says the one chosen), and a line of small buttons (a
	-- form's controls: Lower to, Use a price): made as an entry first asks for them
	local function choiceButton()
		local b = S.Button(content)
		WC.MarkIgnored(b)
		b:SetScript("OnClick", function(self)
			local c, page = self.choices, tool:Top()
			if not (c and WC.Mouse()) then return end
			MenuUtil.CreateContextMenu(self, function(_, m)
				for j, words in ipairs(c.names) do
					m:CreateRadio(words, function() return c.chosen == j end, function()
						if tool:Top() == page and WC.Mouse() then
							c.pick(j)
							tool:Later()
						end
					end)
				end
			end)
		end)
		return b
	end
	local function controlButton()
		local b = S.Button(content)
		WC.MarkIgnored(b)
		b:HookScript("OnMouseDown", function(self, button) self.down = button == "LeftButton" and self.control or nil end)
		b:HookScript("OnLeave", function(self) self.down = nil end)
		b:SetScript("OnClick", function(self, button)
			local down = self.down
			self.down = nil
			if button == "LeftButton" and down and down == self.control and WC.Mouse() then
				down.run()
				tool:Later()
			end
		end)
		return b
	end
	host:Hide()
	local readKey, readPlace
	function tool:Details(entries, key, drawChart)
		local verbs
		for _, a in ipairs(entries) do
			if a.label then
				verbs = verbs or {}
				verbs[#verbs + 1] = a
			end
		end
		if verbs then self:Verbs(verbs, key) end
		host:Show()
		self.detailsDrawn = true
		local changed = readKey ~= key or readPlace ~= self:Top()
		readKey, readPlace = key, self:Top()
		local full = math.max(1, self.detailWidth - 12)
		self.itemLines = nil
		self:ShowChart(false)
		self:Lines({})
		local chartHeight = 0
		if drawChart and detail:GetHeight() >= 230 then
			drawChart()
			if self.chart:IsShown() then
				chartHeight = math.min(130, math.floor(detail:GetHeight() / 3))
				self.chart:SetHeight(chartHeight)
				chartHeight = chartHeight + 8
			end
		end
		scroll:ClearAllPoints()
		scroll:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, -chartHeight)
		scroll:SetPoint("BOTTOMRIGHT", detail, "BOTTOMRIGHT", 0, 0)
		scroll:Show()
		local function layout(width)
			local y = 4
			for i = 1, math.max(#pool, #entries) do
				local a = entries[i]
				local cell = pool[i] or {}
				pool[i] = cell
				local words = a and not a.label and (a.text or a.field)
				if type(words) == "string" then
					local f = cell.words or S.Font(content, S.FONT.row)
					cell.words = f
					f:SetJustifyH("LEFT")
					f:SetWordWrap(true)
					f:ClearAllPoints()
					f:SetPoint("TOPLEFT", 2, -y)
					f:SetWidth(width - 2)
					f:SetText(words)
					f:Show()
					y = y + f:GetStringHeight() + 8
				elseif cell.words then
					cell.words:Hide()
				end
				if a and a.coins then
					local f = cell.coins or typedField(false)
					cell.coins, f.change = f, a.change
					local scale = math.min(1, width / f:GetWidth())
					f:SetScale(scale)
					f:ClearAllPoints()
					f:SetPoint("TOPLEFT", 0, -y / scale)
					f:Show()
					showTyped(f, a.coins, changed)
					y = y + 36
				elseif cell.coins then
					hideTyped(cell.coins)
				end
				if a and a.number then
					local f = cell.number or typedField(true)
					cell.number = f
					f.change = function(_, text) a.number.change(text) end
					f:ClearAllPoints()
					f:SetPoint("TOPLEFT", 0, -y)
					f:Show()
					showTyped(f, { a.number.text }, changed)
					y = y + 36
				elseif cell.number then
					hideTyped(cell.number)
				end
				if a and a.choices then
					local b = cell.choice or choiceButton()
					cell.choice, b.choices = b, a.choices
					b:SetLabel(tostring(a.choices.names[a.choices.chosen] or "Choose") .. "  v")
					b:ClearAllPoints()
					b:SetPoint("TOPLEFT", 8, -y)
					b:Show()
					y = y + b:GetHeight() + 8
				elseif cell.choice then
					cell.choice:Hide()
				end
				cell.controls = cell.controls or {}
				local x, n = 8, 0
				for k, c in ipairs(a and a.buttons or {}) do
					local b = cell.controls[k] or controlButton()
					cell.controls[k], n = b, k
					if b.control and b.control.label ~= c.label then b.down = nil end
					b.control = c
					b:SetLabel(c.label)
					b:SetWidth(math.min(b:GetWidth(), width - 16))
					if x > 8 and x + b:GetWidth() > width then x, y = 8, y + b:GetHeight() + 6 end
					b:ClearAllPoints()
					b:SetPoint("TOPLEFT", x, -y)
					b:Show()
					x = x + b:GetWidth() + 6
				end
				if n > 0 then y = y + cell.controls[1]:GetHeight() + 8 end
				for k = n + 1, #cell.controls do cell.controls[k]:Hide() end
			end
			content:SetSize(width, math.max(1, y))
			return y
		end
		local y = layout(full)
		local over = y > scroll:GetHeight()
		bar:SetShown(over)
		if over then y = layout(math.max(1, full - WC.ScrollBar.ROOM)) end
		scroll:SetVerticalScroll(changed and 0 or math.min(scroll:GetVerticalScroll(), math.max(0, y - scroll:GetHeight())))
	end
	-- a draw's panel begun: room kept at its foot for the selected thing's own verbs, so the panel lays
	-- what it reads over them; ended: those verbs laid there unless the panel named its own, and what it
	-- did not draw hidden
	-- (the row's own room only kept for them first: laid before the panel, they took the buttons a press
	-- had begun on from the verbs the panel names, and a press on changed terms went unsaid)
	function tool:BeginPanel(shown)
		self.detailsDrawn, self.verbsGiven, self.panelShown = nil, nil, shown
		if not WC.Mouse() or self.layout == "full" then
			self.confirming, self.rowVerbs = nil, nil
			return self:HideVerbs()
		end
		local verbs = shown and shown.kind == "thing" and self:RowVerbs(shown) or {}
		self.rowVerbs = verbs
		local n = #verbs + ((shown and shown.kind == "thing" and shown.go) and 1 or 0)
		local high = n > 0 and math.min(4 + n * 36, math.max(1, math.floor(body:GetHeight() / 2))) or 0
		detail:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, high > 0 and high + 6 or 0)
	end
	function tool:EndPanel()
		if not self.detailsDrawn then host:Hide() end
		if self.rowVerbs and not self.verbsGiven then
			local shown = self.panelShown
			self:Verbs(self.rowVerbs, shown and shown.key)
		end
	end
end
