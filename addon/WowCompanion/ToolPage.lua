-- A tool's page (Auction's, Errands'): the window's grammar the tools share with the Compendium
-- (player/research/window-information-design-2026-12-04.md, section 1: the trail, the back prompt that
-- names where circle goes, cross in and circle out, square as "Guide me there", headings as labels that
-- are never stops, nothing that opens or closes, a wait that says how far along it is), on the page's
-- parts (Style.ListPage: the rows down the left, the reason for them on the light stone beside).
-- The page is one stop for Blizzard's cursor (held there, WC.HoldCursor, so it never wanders up onto
-- the window's tabs) and walks its own: d-pad up and down along the rows, left and right the row's own
-- sideways value (Selling's price), cross the row's one thing, circle out. One cursor: the chosen row is
-- the one every press reads; a row that leaves gives the choice to the row now at its place
-- (Style.List:Pick), so a press never acts on a row other than the one lit.
--
-- WC.ToolPage(p, home, name) -> tool. p: the tab's page; home: the bottom place; name: the tab's
-- (its secure button, WCToolCross<name>, for presses the game takes only from a hardware press:
-- posting, bidding, cancelling, buying; its macro is /run WCToolPress("<name>")).
-- A place: { id, title (its crumb), items = fn(tool) -> { item, ... }, panel = fn(tool, item)
-- (the right column, through tool:Lines and tool.chart), head = fn(tool) -> the trail's right words,
-- enter = fn(tool) (pushed), leave = fn(tool) (popped or left), empty = words when it has no rows }.
-- A place may also have indent (room left of the rows: a spine) and decorate = fn(tool) (its own drawing
-- over the rows, after they are laid: list.tops, list.labelTops; undecorate = fn(tool) when another
-- place is shown).
-- An item: { key, name, detail, right, icon, atlas (icon is an atlas), label (a run's label over it),
-- dim, go = place (cross pushes it), press = { words, fn, secure, macro (the press is that macro's
-- text: an errand step's own button) }, square = { words, fn },
-- step = fn(dir) (left and right), menu = { { name, fn }, ... } (triangle) }.
-- tool:Push(place), tool:Pop(), tool:Draw() (again after anything it shows changed), tool:Chosen(),
-- tool:Top() the place shown, tool:Lines(lines) the right column's lines: { { text, value, kind } }
-- (from tool.linesTop down when a panel set it: under a picture of its own, Errands' route)
-- (kind "head" a heading, "dim" greyed, "good"/"bad" coloured; value at the right), tool.chart
-- (WC.Chart in the right column, shown by tool:ShowChart(on)).
local S = WC.Style
local LIST, HEAD = 230, 38
local tools = {}

function WC.ToolPage(p, home, name)
	local tool = { nav = WC.Nav.New(home), name = name, items = {} }
	tools[name] = tool
	local page
	local function onWidth() if tool.drawn then tool:Draw() end end
	page = S.ListPage(p, LIST, HEAD, onWidth)
	tool.page, tool.detail = page, page.detail

	-- the right column: an optional chart on top, then lines
	tool.chart = WC.Chart(page.detail)
	tool.chart:SetPoint("TOPLEFT", 0, -34)
	tool.chart:SetPoint("TOPRIGHT", -8, -34)
	tool.chart:SetHeight(110)
	tool.chart:Hide()
	local title = S.Font(page.detail, "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 0, -6)
	title:SetPoint("RIGHT", -8, 0)
	title:SetJustifyH("LEFT")
	title:SetMaxLines(1)
	tool.title = title
	local lines = {}
	function tool:ShowChart(on) self.chart:SetShown(on and true or false) end
	function tool:Title(text) title:SetText(text or "") end
	function tool:Lines(list)
		local y = self.linesTop or (self.chart:IsShown() and -152 or -34)
		for i, l in ipairs(list) do
			local f = lines[i]
			if not f then
				f = { left = S.Font(page.detail, "GameFontHighlightSmall"), right = S.Font(page.detail, "GameFontHighlightSmall") }
				f.left:SetJustifyH("LEFT")
				f.right:SetJustifyH("RIGHT")
				lines[i] = f
			end
			local head = l.kind == "head"
			f.left:SetFontObject(head and "GameFontNormal" or "GameFontHighlightSmall")
			f.left:ClearAllPoints()
			f.left:SetPoint("TOPLEFT", page.detail, "TOPLEFT", head and 0 or 6, y)
			f.right:ClearAllPoints()
			f.right:SetPoint("TOPRIGHT", page.detail, "TOPRIGHT", -8, y)
			f.right:SetText(l.value or "")
			local rw = (l.value and l.value ~= "") and (f.right:GetStringWidth() + 12) or 0
			f.left:SetWidth(math.max(40, page.detail:GetWidth() - 14 - rw))
			f.left:SetText(l.text or "")
			local c = l.kind == "dim" and S.DIM or l.kind == "bad" and { 1, 0.45, 0.4 } or l.kind == "good" and { 0.5, 0.9, 0.5 } or nil
			if c then f.left:SetTextColor(c[1], c[2], c[3]) elseif not head then f.left:SetTextColor(0.95, 0.95, 0.95) end
			f.left:Show()
			f.right:SetShown(rw > 0)
			y = y - math.max(14, f.left:GetStringHeight()) - (head and 8 or 4)
		end
		for i = #list + 1, #lines do lines[i].left:Hide() lines[i].right:Hide() end
	end

	-- the rows
	local list
	local function enter(item)
		tool.chosen = item.key
		tool:Draw()
	end
	local function press(item) tool:Press(item) end
	list = S.List(page.content, enter, press, function() end)
	tool.list = list
	page.list.header:SetText("")
	local empty = S.Font(page.content, "GameFontHighlight")
	empty:SetPoint("TOPLEFT", 14, -10)
	empty:SetPoint("RIGHT", -10, 0)
	empty:SetJustifyH("LEFT")

	function tool:Top() return self.nav:Top().place end
	function tool:Chosen()
		for _, it in ipairs(self.items) do
			if it.key == self.chosen then return it end
		end
	end
	-- the trail: the stack's titles, the parent and the current when it is deep
	local function trail()
		local names = {}
		for i = 1, tool.nav:Depth() do names[i] = tool.nav:Entry(i).place.title end
		return names
	end
	function tool:Push(place)
		local top = self.nav:Top()
		top.cursor = self.chosen
		self.nav:Push(place)
		self.chosen = nil
		list:Reset()
		if place.enter then place.enter(self) end
		self:Draw()
	end
	-- out one place; a place another tab linked from (place.foreign: WC.Companion.Open's from) is
	-- left for that tab: the link's back puts the player where they came from
	function tool:Pop()
		local top = self:Top()
		if not self.nav:Pop() then return false end
		if top.leave then top.leave(self) end
		local under = self:Top()
		if under.foreign then
			self.nav:Pop()
			if under.foreign.back then under.foreign.back() end
		end
		self.chosen = self.nav:Top().cursor
		self:Draw()
		return true
	end
	-- a link from another tab: the place pushed with that tab's place beneath it, named in the trail
	-- and by circle
	function tool:Linked(came, place)
		self:Home()
		if came then
			self:Push({ id = "from:" .. tostring(came.key), title = came.trail and came.trail[#came.trail] or came.tab or "Back",
				foreign = came, items = function() return {} end })
		end
		self:Push(place)
	end
	function tool:Home()
		while self.nav:Depth() > 1 do self:Pop() end
	end
	-- the row's one thing: its press, else the place it goes into
	function tool:Press(item)
		item = item or self:Chosen()
		if not item then return end
		if item.press and item.press.fn then
			item.press.fn(item)
			C_Timer.After(0.2, function() if tool.page.list:IsVisible() then tool:Draw() end end)
		elseif item.go then
			self:Push(item.go)
		end
	end
	-- the row in view: scroll so the chosen row stands inside the cut
	local function inView(i)
		local top = list.tops[i]
		if not top then return end
		local scroll = page.scroll
		local h, at = scroll:GetHeight(), scroll:GetVerticalScroll()
		local y0 = -top.y - (list.labelTops[i] and list.labelTops[i].h or 0)
		local y1 = -top.y + top.h
		if y0 < at then scroll:SetVerticalScroll(math.max(0, y0))
		elseif y1 > at + h then scroll:SetVerticalScroll(math.max(0, y1 - h)) end
	end
	function tool:Move(dy)
		local n = #self.items
		if n == 0 then return end
		local at
		for i, it in ipairs(self.items) do if it.key == self.chosen then at = i end end
		at = math.max(1, math.min(n, (at or 1) + dy))
		self.chosen = self.items[at].key
		self:Draw()
	end
	function tool:Draw()
		if not page.list:IsVisible() then return end
		self.drawn = true
		local place = self:Top()
		local items = place.items(self) or {}
		self.items = items
		local keys = {}
		for i, it in ipairs(items) do keys[i] = it.key end
		local at = list:Pick(keys, self.chosen)
		self.chosen = at and keys[at] or nil
		list.moved = nil
		for i, it in ipairs(items) do
			local row = list:Row(i)
			row.entry = it
			row:SetLines(it.name or "", it.detail)
			row:SetIcon(it.icon, it.atlas and true or nil)
			row:SetRight(it.right)
			row:SetChosen(i == at)
			row:SetAlpha(it.dim and 0.55 or 1)
			if it.label then list:Label(i, it.label) end
		end
		local bottom = list:Lay(#items, 0, 4, place.indent)
		page.content:SetHeight(math.max(1, -bottom + 8))
		empty:SetShown(#items == 0)
		empty:SetText(#items == 0 and (place.empty or "Nothing here.") or "")
		if at then inView(at) end
		-- the trail over the rows: where this is, parent > current
		local names = trail()
		local n = #names
		page.list.header:SetText(n > 1 and (names[n - 1] .. "  >  " .. names[n]) or names[1])
		if self.decorated and self.decorated ~= place and self.decorated.undecorate then self.decorated.undecorate(self) end
		self.decorated = place.decorate and place or nil
		if place.decorate then place.decorate(self) end
		self:ShowChart(false)
		self.linesTop = nil
		self:Title(place.head and place.head(self) or "")
		if place.panel then place.panel(self, at and items[at] or nil) else self:Lines({}) end
	end

	-- the secure button cross presses for what the game takes only from a hardware press
	local button = "WCToolCross" .. name
	local b = CreateFrame("Button", button, UIParent, "SecureActionButtonTemplate")
	b:RegisterForClicks("AnyDown")
	b:SetAttribute("type", "macro")
	b:SetAttribute("macrotext", ("/run WCToolPress(%q)"):format(name))

	WC.MarkFocusable(page.scroll)
	WC.HoldCursor(page.scroll)
	p:HookScript("OnShow", function() tool:Draw() end)
	p:HookScript("OnHide", function()
		local place = tool:Top()
		if place.hidden then place.hidden(tool) end
	end)
	p.pad = {
		move = function(dx, dy)
			-- up is -1, down 1 (WindowKeys' move keys)
			if dy ~= 0 then return tool:Move(dy) end
			local it = tool:Chosen()
			if it and it.step then
				it.step(dx)
				tool:Draw()
			end
		end,
		first = function() return page.scroll end,
		crossButton = function()
			local it = tool:Chosen()
			if not (it and it.press and it.press.secure) then return nil end
			-- the button's macro: the step's own, else the tab's press; set only out of a fight
			local text = it.press.macro or ("/run WCToolPress(%q)"):format(name)
			if b:GetAttribute("macrotext") ~= text then
				if InCombatLockdown() then return nil end
				b:SetAttribute("macrotext", text)
			end
			return button
		end,
		cross = function()
			local it = tool:Chosen()
			if it and not (it.press and it.press.secure) then tool:Press(it) end
		end,
		square = function()
			local it = tool:Chosen()
			if it and it.square then
				it.square.fn(it)
				tool:Draw()
			end
		end,
		squareLabel = function()
			local it = tool:Chosen()
			return it and it.square and it.square.words or nil
		end,
		menu = function()
			local it = tool:Chosen()
			return it and it.menu or nil
		end,
		prompts = function()
			if WC.Mouse() then return {} end
			local out, it = {}, tool:Chosen()
			if it and it.press and it.press.words then out[#out + 1] = { "PAD1", it.press.words }
			elseif it and it.go then out[#out + 1] = { "PAD1", it.go.title } end
			local under = tool.nav:Under()
			if under then out[#out + 1] = { "PAD2", under.place.title } end
			if it and it.step then out[#out + 1] = { "PADDLEFT", it.stepWords or "Change" } end
			return out
		end,
	}
	-- circle: out, while there is a place under this one; at the bottom, Blizzard's close
	local pad = p.pad
	setmetatable(pad, { __index = function(_, k)
		if k == "circle" and tool.nav:Depth() > 1 then return function() tool:Pop() end end
	end })
	return tool
end

-- the secure button's press: the chosen row's, on the tab named
function WCToolPress(name)
	local tool = tools[name]
	local it = tool and tool:Chosen()
	if it and it.press and it.press.secure and it.press.fn then
		it.press.fn(it)
		C_Timer.After(0.2, function() if tool.page.list:IsVisible() then tool:Draw() end end)
	end
end
