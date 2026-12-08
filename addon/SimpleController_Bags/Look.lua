do
-- The bags window: sections (Sections.lua), opened by Blizzard's own bag path
-- (Open.lua). A protected window on Blizzard's GamepadBaseDialogTemplate, so the
-- controller focuses, walks and presses it in a fight too, and the focus button goes
-- to gameplay and back. Each slot is Blizzard's ContainerFrameItemButtonTemplate, made
-- protected, under a per-bag holder whose ID is the bag (the template reads bag and slot
-- through GetID: never the bagid attribute, whose handler would store our value for
-- their click), so a press runs Blizzard's own click code. Each slot's wrapped OnEnter
-- binds, on the window: cross to its left click (pick up, put down, swap), square to
-- its right click (use, sell at a vendor), triangle to our menu (Menu.lua), circle to
-- close. Our data about a slot lives in `meta`, never on the button; we draw through
-- the template's regions (icon, Count, IconBorder, Cooldown). Over the grid, the bag
-- row (Blizzard's controller bags' bag buttons): on a bag its slots light up, square
-- collapses or expands it (per character; the keyring starts collapsed), cross picks it up or puts what is held in it. In a fight
-- nothing is laid out again (protected frames do not move then): the slots are painted.
local COLS, SIZE, GAP = 8, 37, 5
-- every slot a bag draws, the backpack's locked ones too (ContainerFrame_GetContainerNumSlots)
local function bagSlots(bag) return (ContainerFrame_GetContainerNumSlots(bag)) or 0 end
-- the bags Blizzard's controller bags show, in their order: the backpack, each bag
-- slot (the reagent bag's too), the keyring while it is shown
local function bagList()
	local t = {}
	for bag = BACKPACK_CONTAINER, ENDING_BAG_INDEX do t[#t + 1] = bag end
	if STARTING_BAG_INDEX == KEYRING_CONTAINER then t[#t + 1] = KEYRING_CONTAINER end
	return t
end
-- every bag's size, as one value: what a layout was built from
local function sizes()
	local t = {}
	for _, bag in ipairs(bagList()) do t[#t + 1] = bagSlots(bag) end
	return table.concat(t, ",")
end
-- the bags collapsed (their slots out of the grid), per character; the keyring
-- starts collapsed, as Blizzard's does
local function collapsed()
	SimpleControllerBagsDB = SimpleControllerBagsDB or {}
	local all = SimpleControllerBagsDB.collapsed or {}
	SimpleControllerBagsDB.collapsed = all
	local who = UnitGUID("player")
	if not who then return { [KEYRING_CONTAINER] = true } end
	all[who] = all[who] or { [KEYRING_CONTAINER] = true }
	return all[who]
end
local EDGE, TITLE_H, LEGEND_H, GAP_V = 18, 20, 24, 8
local B = SimpleControllerBags

-- a legend entry: the pad's glyph and its words, Blizzard's own template
local function prompt(parent, key, text)
	local p = CreateFrame("Frame", nil, parent, "InputPromptOneIconWithTextTemplate")
	p:SetPromptInputIconKey(1, key)
	p:SetPromptText(text)
	p:RefreshInputPromptSize()
	return p
end

local function build()
	if B.frame and B.frame.ready then return end
	local f = CreateFrame("Frame", "SimpleControllerBagsFrame", UIParent,
		"GamepadBaseDialogTemplate, SecureHandlerBaseTemplate, BackdropTemplate")
	B.frame = f
	f:SetFrameStrata("MEDIUM") -- Blizzard's bags' own: the controller's pointer and focus hints draw above it
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	-- where Blizzard's bags sit (UpdateContainerFrameAnchors): bottom right, 85 up
	f.home = { "BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -4, CONTAINER_OFFSET_Y or 85 }
	f:SetPoint(unpack(f.home))
	f:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 },
	})
	f:Hide()

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("LEFT", f, "TOPLEFT", EDGE, -(EDGE + TITLE_H / 2))
	f.title = title
	-- the money, at the title's right, as Blizzard's bags show it
	local money = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	money:SetPoint("RIGHT", f, "TOPRIGHT", -EDGE, -(EDGE + TITLE_H / 2))
	f.money = money
	-- the legend: the pad's own glyphs, as Blizzard draws a controller legend,
	-- in rows no wider than the grid (the grid sets the window's width), each
	-- centred under it; placed again whenever a prompt's words change
	f.prompts = {}
	for i, p in ipairs({ { "PAD3", USE or "Use" }, { "PAD1", "Move" }, { "PAD4", "More" },
		{ "PAD2", CLOSE or "Close" } }) do
		local pr = prompt(f, p[1], p[2])
		if i == 1 then f.usePrompt = pr end
		f.prompts[i] = pr
		pr:SetHeight(LEGEND_H)
	end
	function f:PlaceLegend()
		local gridW = COLS * (SIZE + GAP) - GAP
		local rows = { {} }
		for _, pr in ipairs(self.prompts) do
			pr:RefreshInputPromptSize()
			local w = pr:GetWidth()
			if pr.ControlDescText and pr.ControlDescText.GetWidth then
				w = math.max(w, 28 + (pr.ControlDescText.Text and pr.ControlDescText.Text:GetStringWidth() or pr.ControlDescText:GetWidth()))
				pr:SetWidth(w)
			end
			local row = rows[#rows]
			if row.w and row.w + 12 + w > gridW then row = {} rows[#rows + 1] = row end
			row.w = (row.w and row.w + 12 or 0) + w
			row[#row + 1] = pr
		end
		self.legendRows = #rows
		for r, row in ipairs(rows) do
			local x = EDGE + math.floor((gridW - row.w) / 2)
			for _, pr in ipairs(row) do
				pr:ClearAllPoints()
				pr:SetPoint("BOTTOMLEFT", x, EDGE + (#rows - r) * LEGEND_H)
				x = x + pr:GetWidth() + 12
			end
		end
	end
	f:PlaceLegend()

	local hl = CreateFrame("Frame", nil, f)
	hl:SetSize(SIZE + 8, SIZE + 8)
	hl:SetFrameLevel(f:GetFrameLevel() + 20)
	local hlt = hl:CreateTexture(nil, "OVERLAY")
	hlt:SetAllPoints()
	hlt:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	hlt:SetBlendMode("ADD")
	hl:Hide()
	local carry = CreateFrame("Frame", nil, f)
	carry:SetSize(SIZE - 4, SIZE - 4)
	carry:SetFrameLevel(f:GetFrameLevel() + 30)
	carry.icon = carry:CreateTexture(nil, "OVERLAY")
	carry.icon:SetAllPoints()
	carry:Hide()

	-- per bag: the holder (its ID is the bag); per slot: Blizzard's button and our
	-- data about it, kept off the button
	local holders, buttons, meta = {}, {}, {}
	f.order, f.meta = {}, meta
	local function holder(bag)
		if holders[bag] then return holders[bag] end
		local h = CreateFrame("Frame", "SimpleControllerBagsBag" .. bag, f, "SecureFrameTemplate")
		h:SetID(bag)
		h:SetAllPoints()
		holders[bag] = h
		return h
	end
	local function slotButton(bag, slot)
		local key = bag * 100 + slot
		if buttons[key] then return buttons[key] end
		local b = CreateFrame("ItemButton", ("SimpleControllerBagsSlot%d_%d"):format(bag, slot), holder(bag),
			"ContainerFrameItemButtonTemplate, SecureFrameTemplate")
		b:SetID(slot)
		b:SetSize(SIZE, SIZE)
		b:Show()
		meta[b] = { bag = bag, slot = slot }
		SecureHandlerWrapScript(b, "OnEnter", f, [[
			control:SetBindingClick(true, "PAD1", self:GetName(), "LeftButton")
			control:SetBindingClick(true, "PAD3", self:GetName(), "RightButton")
			control:SetBindingClick(true, "PAD4", "SimpleControllerBagsMenuKey")
			control:SetBindingClick(true, "PAD2", "SimpleControllerBagsClose")
		]])
		-- and take them back on leaving, or cross on another window's button (a clam's
		-- loot) still clicks this slot (2026-11-28)
		SecureHandlerWrapScript(b, "OnLeave", f, [[ control:ClearBindings() ]])
		b:HookScript("OnEnter", function(self) f:Mark(self, bag, slot) end)
		b:HookScript("OnLeave", function() f:Mark(nil) end)
		SmartNavigation_MarkFrameFocusable(b) -- rules: ok made out of a fight only (Layout waits a fight out)
		buttons[key] = b
		return b
	end

	-- the bag row: one cell per bag, ours (a protected button, so its wrapped OnEnter
	-- binds the window's keys as a slot's does)
	local cells = {}
	local function cell(bag)
		if cells[bag] then return cells[bag] end
		local c = CreateFrame("Button", "SimpleControllerBagsBagCell" .. (bag < 0 and "K" or bag), f, "SecureFrameTemplate")
		c:SetSize(SIZE, SIZE)
		c:RegisterForClicks("AnyDown")
		c.bag = bag
		c.icon = c:CreateTexture(nil, "ARTWORK")
		c.icon:SetPoint("TOPLEFT", 2, -2)
		c.icon:SetPoint("BOTTOMRIGHT", -2, 2)
		c.frame = c:CreateTexture(nil, "OVERLAY")
		c.frame:SetAllPoints()
		c.count = c:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		c.count:SetPoint("BOTTOMRIGHT", -3, 3)
		SecureHandlerWrapScript(c, "OnEnter", f, [[
			control:SetBindingClick(true, "PAD1", self:GetName(), "LeftButton")
			control:SetBindingClick(true, "PAD3", self:GetName(), "RightButton")
			control:SetBindingClick(true, "PAD4", "SimpleControllerBagsMenuKey")
			control:SetBindingClick(true, "PAD2", "SimpleControllerBagsClose")
		]])
		SecureHandlerWrapScript(c, "OnLeave", f, [[ control:ClearBindings() ]])
		c:SetScript("OnClick", function(self, button)
			if button == "RightButton" then
				local t = collapsed()
				t[bag] = not t[bag] or nil
				if InCombatLockdown() then
					f.collapseOwed = true
					B.Say("The bag folds when the fight ends.")
				else
					f:Layout()
				end
				f:Prompt()
				return
			end
			local inv = bag > 0 and C_Container.ContainerIDToInventoryID(bag)
			if CursorHasItem() then
				if bag == BACKPACK_CONTAINER then PutItemInBackpack()
				elseif bag == KEYRING_CONTAINER then PutKeyInKeyRing()
				elseif inv then PutItemInBag(inv) end
			elseif inv then
				PickupBagFromSlot(inv)
			end
		end)
		c:HookScript("OnEnter", function(self) f:Mark(self) f:Light(bag) end)
		c:HookScript("OnLeave", function() f:Mark(nil) f:Light(nil) end)
		SmartNavigation_MarkFrameFocusable(c) -- rules: ok made in Layout, out of a fight only
		cells[bag] = c
		return c
	end
	local function paintCell(c)
		local bag = c.bag
		if bag == BACKPACK_CONTAINER then
			c.icon:SetTexture("Interface\\Buttons\\Button-Backpack-Up")
		elseif bag == KEYRING_CONTAINER then
			c.icon:SetAtlas("UI-HUD-ActionBar-Keyring-Small")
		else
			c.icon:SetTexture(GetInventoryItemTexture("player", C_Container.ContainerIDToInventoryID(bag))
				or "Interface\\PaperDoll\\UI-PaperDoll-Slot-Bag")
		end
		local size = bagSlots(bag)
		c.frame:SetAtlas((size > 0 and collapsed()[bag]) and "BagSlotFrame_Collapsed_Default" or "BagSlotFrame_Expanded_Default")
		local free = bag ~= KEYRING_CONTAINER and size > 0 and C_Container.GetContainerNumFreeSlots(bag)
		c.count:SetText(free and ("(%d)"):format(free) or "")
	end
	-- the slots of the bag the cursor is on, lit
	local glows = {}
	function f:Light(bag)
		self.lit = bag
		for b, m in pairs(meta) do
			local t = glows[b]
			if not t and m.bag == bag then
				t = b:CreateTexture(nil, "OVERLAY", nil, 6)
				t:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
				t:SetBlendMode("ADD")
				t:SetAllPoints()
				glows[b] = t
			end
			if t then t:SetShown(m.bag == bag) end
		end
		self:Prompt()
	end

	local function region(b, key, global)
		return b[key] or _G[b:GetName() .. global]
	end
	-- the template's own overlays, shown by Blizzard's ContainerFrame updates we
	-- do not run: the store highlight (BattlepayItemTexture, a soft blue outline,
	-- shown by default, on every slot), the quest, upgrade and junk marks.
	-- Hidden through the regions' own methods; paint shows the quest mark and
	-- the verdict's coin again. The new-item glow is the template's own
	-- (UpdateNewItem), left to it.
	local OVERLAYS = { "BattlepayItemTexture", "IconQuestTexture", "UpgradeIcon", "JunkIcon", "SearchOverlay" }
	local function plain(b)
		for _, key in ipairs(OVERLAYS) do
			local r = b[key] or _G[b:GetName() .. key]
			if r and r.Hide then r:Hide() end
		end
	end
	-- a locked item's padlock (Lock.lua), on the slot's corner
	local padlocks = {}
	local function padlock(b, on)
		local t = padlocks[b]
		if not t and on then
			t = b:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetAtlas("QuestSharing-Padlock")
			t:SetSize(20, 24)
			t:SetPoint("TOPRIGHT", b, "TOPRIGHT", 3, 3)
			padlocks[b] = t
		end
		if t then t:SetShown(on) end
	end
	local function paint(b)
		plain(b)
		local m = meta[b]
		padlock(b, B.Lock.At(m.bag, m.slot))
		local info = C_Container.GetContainerItemInfo(m.bag, m.slot)
		-- new since the bags last closed: Blizzard's glow, in the item's quality
		b:UpdateNewItem(info and info.quality)
		-- the section's mark, if it has one: the template's junk coin, recoloured
		local coin = b.JunkIcon or _G[b:GetName() .. "JunkIcon"]
		local tint = info and B.sections.coin
		local r, g, bl
		if tint then r, g, bl = tint(B.sections.of(m.bag, m.slot)) end
		if coin and r then coin:SetVertexColor(r, g, bl) coin:Show() end
		-- not what the search asks for (Search.lua): Blizzard's own dimming
		local dim = b.searchOverlay or _G[b:GetName() .. "SearchOverlay"]
		if dim and info and info.isFiltered then dim:Show() end
		-- the quest mark as Blizzard's bags draw it: the bang on an item that
		-- starts a quest not yet taken, the border on any other quest item
		if info then
			local q = C_Container.GetContainerItemQuestInfo(m.bag, m.slot)
			b:UpdateQuestItem(q.isQuestItem, q.questID, q.isActive)
		end
		local icon = region(b, "icon", "IconTexture")
		local count = region(b, "Count", "Count")
		local border = b.IconBorder
		local cd = region(b, "Cooldown", "Cooldown")
		if info and info.iconFileID then
			if icon then icon:SetTexture(info.iconFileID) icon:SetDesaturated(info.isLocked and true or false) icon:Show() end
			if count then
				local n = info.stackCount or 1
				count:SetText(n > 1 and n or "")
				count:SetShown(n > 1)
			end
			if border then
				local q = info.quality
				if q and q >= 2 then
					local r, g, bl = C_Item.GetItemQualityColor(q)
					border:SetVertexColor(r, g, bl)
					border:Show()
				else
					border:Hide()
				end
			end
			if cd then
				local start, dur, on = C_Container.GetContainerItemCooldown(m.bag, m.slot)
				if on and on ~= 0 and dur and dur > 0 then cd:SetCooldown(start, dur) cd:Show() else cd:Clear() end
			end
		else
			if icon then icon:SetTexture(nil) icon:Hide() end
			if count then count:SetText("") count:Hide() end
			if border then border:Hide() end
			if cd then cd:Clear() end
		end
	end

	function f:Carry()
		local kind, id = GetCursorInfo()
		local b = self.focused
		if kind == "item" and id and b then
			carry.icon:SetTexture(C_Item.GetItemIconByID(id))
			carry:ClearAllPoints()
			carry:SetPoint("CENTER", b, "BOTTOMRIGHT", -4, 4)
			carry:Show()
		else
			carry:Hide()
		end
	end

	function f:Paint()
		for _, b in ipairs(self.order) do paint(b) end
		for _, c in pairs(cells) do if c:IsShown() then paintCell(c) end end
		-- the space in the bags, collapsed ones too; never the keyring's or a locked slot
		local free, total = 0, 0
		for b, m in pairs(meta) do
			if m.bag ~= KEYRING_CONTAINER and m.slot <= bagSlots(m.bag) and not b:IsExtended() then
				total = total + 1
				if not C_Container.GetContainerItemID(m.bag, m.slot) then free = free + 1 end
			end
		end
		local held = ""
		local kind, _, link = GetCursorInfo()
		if kind == "item" and link then held = "   |cffffffffholding|r " .. link end
		self.title:SetText(("Bags   |cffffffff%d free of %d|r%s"):format(free, total, held))
		self.money:SetText(GetMoneyString(GetMoney(), true))
		self:Carry()
	end

	-- Which slots exist and where they sit: drawn by section, apart from where
	-- they are stored. In a fight the order stays, so no slot moves under the
	-- cursor, and is owed until the fight ends.
	local headers = {}
	local function header(n)
		local h = headers[n]
		if not h then
			h = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			h:SetJustifyH("LEFT")
			headers[n] = h
		end
		return h
	end
	local HDR = 16
	function f:Layout()
		if InCombatLockdown() then self.layoutOwed = true self:Paint() return end
		for _, b in pairs(buttons) do b:Hide() end
		for _, h in pairs(headers) do h:Hide() end
		for _, c in pairs(cells) do c:Hide() end
		wipe(self.order)
		self.sizes = sizes()
		self.collapseOwed = nil
		local gridW = COLS * (SIZE + GAP) - GAP
		self.gridX = EDGE
		local folded = collapsed()
		local all = {}
		local rowY = EDGE + TITLE_H + GAP_V
		for i, bag in ipairs(bagList()) do
			local c = cell(bag)
			c:ClearAllPoints()
			c:SetPoint("TOPLEFT", self, "TOPLEFT", self.gridX + (i - 1) * (SIZE + GAP), -rowY)
			c:Show()
			for slot = 1, bagSlots(bag) do
				local b = slotButton(bag, slot)
				-- Blizzard's lock on a slot past the backpack's current size,
				-- asked again at every layout: the size changes (a moment at
				-- login reports none)
				b:UpdateExtended()
				if not folded[bag] then all[#all + 1] = { b = b, bag = bag, slot = slot } end
			end
		end
		local rank, sections = {}, B.sections
		for k, key in ipairs(sections.order) do rank[key] = k end
		for _, e in ipairs(all) do
			e.id = C_Container.GetContainerItemID(e.bag, e.slot) or 0
			-- locked slots last, under their own title, as Blizzard sorts them
			if e.b:IsExtended() then e.key, e.rank = LOCKED or "Locked", 101
			elseif e.id == 0 then e.key, e.rank = "empty", 100
			else
				e.key = sections.of(e.bag, e.slot)
				e.rank = rank[e.key] or 99
			end
		end
		table.sort(all, function(a, b)
			if a.rank ~= b.rank then return a.rank < b.rank end
			if a.id ~= b.id then return a.id < b.id end
			if a.bag ~= b.bag then return a.bag < b.bag end
			return a.slot < b.slot
		end)
		-- place, in rows: each section in order, its last row as short as it is,
		-- then the empty slots and the locked ones (shown, never a stop)
		local rows = {}
		local function run(list)
			for k = 1, #list, COLS do
				local r = {}
				for j = k, math.min(k + COLS - 1, #list) do r[#r + 1] = list[j] end
				rows[#rows + 1] = r
			end
		end
		local free, locked, secs = {}, {}, {}
		for _, e in ipairs(all) do
			e.label = e.key
			if e.key == "empty" then free[#free + 1] = e
			elseif e.b:IsExtended() then locked[#locked + 1] = e
			else
				local sec = secs[#secs]
				if not sec or sec[1].key ~= e.key then sec = {} secs[#secs + 1] = sec end
				sec[#sec + 1] = e
			end
		end
		for _, sec in ipairs(secs) do run(sec) end
		local rest = free
		for _, e in ipairs(locked) do rest[#rest + 1] = e end
		run(rest)
		-- titles where the label changes; room above each titled row
		local titles, prev = {}, nil
		for ri, r in ipairs(rows) do
			for c, e in ipairs(r) do
				if e.label ~= prev then titles[#titles + 1] = { ri = ri, c = c, e = e } r.titled = true end
				prev = e.label
			end
		end
		local y = rowY + SIZE + GAP_V
		for _, r in ipairs(rows) do
			if r.titled then y = y + HDR end
			r.y = y
			y = y + SIZE + GAP
		end
		y = y - GAP
		for _, r in ipairs(rows) do
			for c, e in ipairs(r) do
				local b = e.b
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", self, "TOPLEFT", self.gridX + (c - 1) * (SIZE + GAP), -r.y)
				b:Show()
				self.order[#self.order + 1] = b
				if b:IsExtended() then SmartNavigation_MarkFrameIgnored(b) -- rules: ok guarded by InCombatLockdown at top of Layout
				else SmartNavigation_ClearIgnoreStatus(b) end -- rules: ok guarded by InCombatLockdown at top of Layout
			end
		end
		-- each title as wide as the room to the next title in its row
		for hn, t in ipairs(titles) do
			local nxt = titles[hn + 1]
			local upto = (nxt and nxt.ri == t.ri) and nxt.c or COLS + 1
			local h = header(hn)
			h:ClearAllPoints()
			h:SetPoint("BOTTOMLEFT", self, "TOPLEFT", self.gridX + (t.c - 1) * (SIZE + GAP), -(rows[t.ri].y - 2))
			h:SetWidth((upto - t.c) * (SIZE + GAP) - GAP)
			h:SetWordWrap(false)
			h:SetText(t.e.label == "empty" and (EMPTY or "Empty") or B.sections.title[t.e.label] or t.e.label)
			h:Show()
		end
		self:SetSize(EDGE * 2 + gridW, y + GAP_V + LEGEND_H * self.legendRows + EDGE)
		self:Paint()
	end

	-- the highlight, on the slot the cursor is on (none: hidden), where the carried
	-- item is drawn
	function f:Mark(frame, bag, slot)
		self.focused = bag and buttons[bag * 100 + slot]
		hl:ClearAllPoints()
		if frame then hl:SetPoint("CENTER", frame, "CENTER") hl:Show() else hl:Hide() end
		self:Carry()
	end

	f:RegisterEvent("BAG_UPDATE_DELAYED")
	f:RegisterEvent("ITEM_LOCK_CHANGED")
	f:RegisterEvent("BAG_UPDATE_COOLDOWN")
	f:RegisterEvent("PLAYER_REGEN_ENABLED")
	f:RegisterEvent("PLAYER_MONEY")
	pcall(f.RegisterEvent, f, "CURSOR_CHANGED")
	f:RegisterEvent("MERCHANT_SHOW")
	f:RegisterEvent("MERCHANT_CLOSED")
	f:RegisterEvent("QUEST_ACCEPTED") -- a quest begun from an item: its bang becomes the border
	f:RegisterEvent("INVENTORY_SEARCH_UPDATE")
	-- square: on a bag it folds or unfolds it, at a vendor it sells, else it uses
	local selling
	function f:Prompt()
		local on = self.lit
		local text
		if on then
			text = collapsed()[on] and (CONTEXT_ACTION_LABEL_EXPAND or "Expand") or (CONTEXT_ACTION_LABEL_COLLAPSE or "Collapse")
		else
			text = selling and (SELL or "Sell") or (USE or "Use")
		end
		self.usePrompt:SetPromptText(text)
		self:PlaceLegend()
	end
	f:SetScript("OnEvent", function(self, event)
		if event == "PLAYER_REGEN_ENABLED" and self.collapseOwed then self.layoutOwed = nil self:Layout() return end
		if event == "BAG_UPDATE_DELAYED" or event == "PLAYER_REGEN_ENABLED" then
			-- a bag resized is laid out at once; what is in the slots only while
			-- the bags are closed: open, every slot stays in its cell (a sold item
			-- leaves its cell empty), since the cursor is on a slot and would go
			-- with it. Opening lays them out again, out of a fight.
			if sizes() ~= self.sizes or (not self:IsShown() and (self.layoutOwed
				or not InCombatLockdown())) then self.layoutOwed = nil self:Layout() return end
		end
		if event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED" then selling = event == "MERCHANT_SHOW" self:Prompt() return end
		if self:IsShown() or event == "BAG_UPDATE_DELAYED" then self:Paint() end
	end)
	f:HookScript("OnShow", function(self)
		if InCombatLockdown() then self:Paint() else self:Layout() end
	end)
	-- new things glow for one opening, as Blizzard's bags do (UpdateNewItemList)
	f:HookScript("OnHide", function()
		for bag = 0, NUM_BAG_SLOTS do
			for slot = 1, C_Container.GetContainerNumSlots(bag) do C_NewItems.RemoveNewItem(bag, slot) end
		end
	end)

	SmartNavigation_MarkFrameFocusable(f) -- rules: ok built out of a fight
	f:Layout()
	f.ready = true
	B.Open(f)
end

if InCombatLockdown() then
	local w = CreateFrame("Frame")
	w:RegisterEvent("PLAYER_REGEN_ENABLED")
	w:SetScript("OnEvent", function(self) self:UnregisterAllEvents() build() end)
else
	build()
end

end
