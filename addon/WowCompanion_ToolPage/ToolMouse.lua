-- Mouse controls for a tool page. A door or a command is lit while the pointer is on it, its pane
-- shown, and one click goes in or acts; neither is ever selected. A thing selects on click, stays
-- lit and shows its named actions at the foot of its pane. Fields edit in place. Page verbs appear
-- in the header and the context menu.
function WC.ToolMouse(tool, p)
	local dock = WC.VerbDock(tool.body, tool, {})
	tool.dock = dock
	local function extra(it, m)
		if m.command then
			local a = WC.RowAction(m.command, m.command.action, m.command.key)
			a.confirm = a.label .. " ? " .. it.name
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
		local press = it.action
		if press and press.words then
			verbs[#verbs + 1] = WC.RowAction(it, press, it.ident)
		elseif WC.Row.Cant(it) then
			-- a press that cannot act now: why, where its button would stand (the controller's legend says
			-- it where cross's word would)
			verbs[#verbs + 1] = { label = WC.Row.Cant(it), disabled = true, run = function() end }
		end
		local sq = it.secondary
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
		local function pick(i, v)
			return function()
				self:Draw()
				local now = current()[i]
				if self:Top() == page and owner.entry and owner.entry.ident == ident and (it.kind ~= "thing" or self.chosen == ident)
					and p:IsVisible() and WC.Mouse() and WC.Style.Same(v, now) and not now.disabled and not WC.Row.Fight(now) then
					self:Act(now, ident)
				end
			end
		end
		if WC.InCombat() and WC.ShowMenu then
			local list = {}
			for i, v in ipairs(entries) do
				list[i] = { v.label, pick(i, v), secure = v.secure, noCombat = v.noCombat,
					off = function() return WC.Row.Fight(v) or v.disabled end }
			end
			return WC.ShowMenu(list, owner)
		end
		MenuUtil.CreateContextMenu(owner, function(_, menu)
			menu:CreateTitle(it.name or "")
			for i, v in ipairs(entries) do
				local button = menu:CreateButton(v.label, pick(i, v))
				if v.disabled then button:SetEnabled(false) end
			end
		end)
	end

	function tool:BeginPanel(shown)
		self.verbs = {}
		self.verbHeight = 0
		if WC.Mouse() and self.layout ~= "full" then
			if shown and shown.kind == "thing" then
				self.verbs = self:RowVerbs(shown)
				if shown.dest and not (shown.action and shown.action.hold) then
					table.insert(self.verbs, 1, { label = "Open", run = function() self:Push(shown.dest.place) end })
				end
			end
			dock.frame:ClearAllPoints()
			dock.frame:SetPoint("BOTTOMLEFT", self.body, "BOTTOMRIGHT", -self.detailWidth, 0)
			dock.frame:SetPoint("BOTTOMRIGHT", self.body, "BOTTOMRIGHT")
			local height = dock:Reserve(self.items.verbRows or 0)
			if height > 0 then self.verbHeight = height + 6 end
			dock:Lay(self.verbs, shown and shown.ident, self.detailWidth)
		else
			self.confirming = nil
			dock.frame:Hide()
		end
		self.detail:SetPoint("BOTTOMRIGHT", self.body, "BOTTOMRIGHT", 0, self.verbHeight)
	end
end
