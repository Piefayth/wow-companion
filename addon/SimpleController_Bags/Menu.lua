-- The item menu (docs/proposals/bag-menu.md): triangle on a bag item opens ours, in a
-- fight too; nothing of Blizzard's menu is used. Triangle is bound to our button by each
-- slot's wrapped OnEnter (Look.lua); the slot is followed through the bags' Mark. While
-- the menu is open a catcher takes the pad's buttons (measured: it gets them all before
-- the bags, which keep the focus and the pointer); sticks are not buttons and stay the
-- player's. D-pad up and down choose, cross presses, circle or triangle closes.
--
-- Entries: Blizzard's, done with the same calls (ContainerFrame.lua), less Share in
-- chat (the keyboard's Items shortcut links what is carried), then Lock / Unlock (none on a gear set's item: locked while in it), then other
-- addons' (SimpleControllerBags.MenuEntry{ label, when(bag, slot), run(bag, slot) };
-- `label` may be a function of bag and slot). In a fight an addon may not put an item
-- down or delete one, so the entries that would wait for its end; a split there only
-- lifts the amount, which cross puts down.

local B = SimpleControllerBags
local SC = SimpleController
local entries = {}
function B.MenuEntry(e) entries[#entries + 1] = e end

local FEED_PET_SPELL_ID = 6991
local function itemID(bag, slot) return C_Container.GetContainerItemID(bag, slot) end
local function count(bag, slot)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	return info and info.stackCount or 0, info and info.isLocked
end

-- the first empty slot of a bag that takes this item (a bag of a kind takes only its kind)
local function emptyFor(id)
	local family = C_Item.GetItemFamily(id) or 0
	for bag = BACKPACK_CONTAINER, NUM_BAG_SLOTS do
		local free, kind = C_Container.GetContainerNumFreeSlots(bag)
		if free and free > 0 and (not kind or kind == 0 or bit.band(family, kind) ~= 0) then
			for slot = 1, C_Container.GetContainerNumSlots(bag) do
				if not itemID(bag, slot) then return bag, slot end
			end
		end
	end
end

local menu, catcher, rows, at, splitting, chosen
local open -- the entries offered now

local split -- the amount mode
local function close()
	if menu then menu:Hide() catcher:Hide() end
	splitting = nil
end

if UnitClassBase("player") == "HUNTER" then
	B.MenuEntry{ label = CONTEXT_ACTION_LABEL_FEED_TO_PET or "Feed to pet",
		when = function(bag, slot)
			return not InCombatLockdown() and C_Spell.IsSpellUsable(FEED_PET_SPELL_ID) and C_PetInfo.CanPetEatItem(itemID(bag, slot))
		end,
		run = function(bag, slot)
			ClearCursor()
			C_Container.PickupContainerItem(bag, slot)
			if CursorHasItem() then C_Item.DropItemOnUnit("pet") ClearCursor() end
		end }
end
B.MenuEntry{ label = CONTEXT_ACTION_LABEL_BIND_TO_GAMEPAD_ACTION_BAR or "Bind to action bar",
	when = function(bag, slot) return not InCombatLockdown() and C_Item.IsUsableItem(itemID(bag, slot)) end,
	run = function(bag, slot) SC.EditHolding({ func = C_Item.PickupItem, params = { itemID(bag, slot) } }) end }
B.MenuEntry{ label = CONTEXT_ACTION_LABEL_DESTROY_ITEM or "Destroy",
	when = function(bag, slot) return not B.Lock.At(bag, slot) end, -- a locked item is kept (2026-11-30)
	run = function(bag, slot) B.ConfirmDestroy(bag, slot) end }
B.MenuEntry{ label = CONTEXT_ACTION_LABEL_SPLIT_ITEM_STACK or "Split stack",
	when = function(bag, slot)
		local n, locked = count(bag, slot)
		return n > 1 and not locked and emptyFor(itemID(bag, slot)) ~= nil
	end,
	run = function(bag, slot) split(bag, slot) return true end }
B.MenuEntry{ label = function(bag, slot) return B.Lock.At(bag, slot) and "Unlock" or "Lock" end,
	when = function(bag, slot) return not B.Lock.InSet(bag, slot) end,
	run = function(bag, slot) B.Lock.Toggle(bag, slot) end }

-- the bags' own look (the dialog border and dark stone, picked 2026-11-28): the item's
-- icon and name over a divider, then the entries, the chosen one lit
local ROW_H, PAD_X, TOP, HEAD_H, PAD_B = 22, 12, 12, 38, 12
local head
local function build()
	menu = CreateFrame("Frame", "SimpleControllerBagsMenu", UIParent, "BackdropTemplate")
	menu:SetFrameStrata("TOOLTIP")
	menu:Hide()
	menu:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		edgeSize = 24, insets = { left = 8, right = 8, top = 8, bottom = 8 },
	})
	head = { icon = menu:CreateTexture(nil, "ARTWORK"), name = menu:CreateFontString(nil, "OVERLAY", "GameFontNormal") }
	head.icon:SetSize(24, 24)
	head.icon:SetPoint("TOPLEFT", 16, -TOP)
	head.name:SetPoint("LEFT", head.icon, "RIGHT", 6, 0)
	local line = menu:CreateTexture(nil, "ARTWORK")
	line:SetTexture("Interface\\Common\\UI-TooltipDivider-Transparent")
	line:SetHeight(8)
	line:SetPoint("TOPLEFT", 10, -TOP - 30)
	line:SetPoint("TOPRIGHT", -10, -TOP - 30)
	rows = {}
	catcher = CreateFrame("Frame", nil, UIParent)
	catcher:SetFrameStrata("TOOLTIP")
	catcher:SetSize(1, 1)
	catcher:SetPoint("CENTER")
	catcher:Hide()
	catcher:SetPropagateKeyboardInput(false)
end
local function row(i)
	local r = rows[i]
	if r then return r end
	r = CreateFrame("Frame", nil, menu)
	r:SetHeight(ROW_H)
	r:SetPoint("TOPLEFT", PAD_X, -TOP - HEAD_H - (i - 1) * ROW_H)
	r:SetPoint("RIGHT", -PAD_X, 0)
	r.hl = r:CreateTexture(nil, "BACKGROUND")
	r.hl:SetAllPoints()
	r.hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
	r.hl:SetBlendMode("ADD")
	r.text = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	r.text:SetPoint("LEFT", 6, 0)
	rows[i] = r
	return r
end

local function draw(lines)
	local w = head.name:GetStringWidth() + 30
	for i, words in ipairs(lines) do
		local r = row(i)
		r.text:SetText(words)
		r.text:SetFontObject(i == chosen and "GameFontHighlight" or "GameFontNormal")
		r.hl:SetShown(i == chosen)
		r:Show()
		w = math.max(w, r.text:GetStringWidth() + 6)
	end
	for i = #lines + 1, #rows do rows[i]:Hide() end
	menu:SetSize(w + 2 * PAD_X + 28, TOP + HEAD_H + #lines * ROW_H + PAD_B)
end
local function drawHead()
	local info = C_Container.GetContainerItemInfo(at[1], at[2])
	head.icon:SetTexture(info and info.iconFileID)
	head.name:SetText(info and C_Item.GetItemNameByID(info.itemID) or "")
	local c = info and ITEM_QUALITY_COLORS[info.quality or 1]
	if c then head.name:SetTextColor(c.r, c.g, c.b) end
end
local function label(e) return type(e.label) == "function" and e.label(at[1], at[2]) or e.label end
local function drawEntries()
	local lines = {}
	for i, e in ipairs(open) do lines[i] = label(e) end
	draw(lines)
end

-- Split stack: left and right step the amount, held they repeat, up and down step ten;
-- cross splits that many into the first empty slot that takes it, circle goes back
local function drawSplit()
	draw({ ("|cffffd100<|r  %d  |cffffd100>|r"):format(splitting.n) })
end
function split(bag, slot)
	splitting = { bag = bag, slot = slot, n = 1, max = count(bag, slot) - 1 }
	chosen = 1
	drawSplit()
end
local function doSplit()
	local s = splitting
	local id = itemID(s.bag, s.slot)
	local n = count(s.bag, s.slot)
	if not id or n <= s.n then return end
	local toBag, toSlot = emptyFor(id)
	if not toBag then return end
	ClearCursor()
	C_Container.SplitContainerItem(s.bag, s.slot, s.n)
	if InCombatLockdown() then return end
	C_Container.PickupContainerItem(toBag, toSlot)
	if CursorHasItem() then ClearCursor() end
end

local STEP = { PADDLEFT = -1, PADDRIGHT = 1, PADDUP = 10, PADDDOWN = -10 }
local REPEAT_FIRST, REPEAT = 0.4, 0.06
local held, nextAt
local function key(pressed)
	if splitting then
		local d = STEP[pressed]
		if d then
			splitting.n = math.max(1, math.min(splitting.max, splitting.n + d))
			drawSplit()
			return true
		elseif pressed == "PAD1" then doSplit() close()
		elseif pressed == "PAD2" then splitting = nil chosen = 1 drawEntries()
		elseif pressed == "PAD4" then close() end
		return
	end
	if pressed == "PADDUP" or pressed == "PADDDOWN" then
		chosen = (chosen - 1 + (pressed == "PADDUP" and -1 or 1)) % #open + 1
		drawEntries()
		return true
	elseif pressed == "PAD1" then
		local e, bag, slot = open[chosen], at[1], at[2]
		if e.run(bag, slot) ~= true then close() end
	elseif pressed == "PAD2" or pressed == "PAD4" then
		close()
	end
end

local function show()
	open = {}
	for _, e in ipairs(entries) do
		local ok, shown = true, true
		if e.when then ok, shown = pcall(e.when, at[1], at[2]) end
		if ok and shown then open[#open + 1] = e end
	end
	if not menu then build() end
	if not catcher.enabled then
		catcher:EnableGamePadButton(true)
		catcher:SetScript("OnGamePadButtonDown", function(_, pressed)
			if key(pressed) then held, nextAt = pressed, GetTime() + REPEAT_FIRST end
		end)
		catcher:SetScript("OnGamePadButtonUp", function(_, pressed) if pressed == held then held = nil end end)
		catcher:SetScript("OnUpdate", function()
			if held and GetTime() >= nextAt then
				nextAt = GetTime() + REPEAT
				if not key(held) then held = nil end
			end
		end)
		catcher.enabled = true
	end
	chosen, splitting, held = 1, nil, nil
	drawHead()
	drawEntries()
	local b = SmartNavigation and SmartNavigation.currentButton
	menu:ClearAllPoints()
	if b then menu:SetPoint("TOPRIGHT", b, "TOPLEFT", -4, 0) else menu:SetPoint("CENTER") end
	menu:Show()
	catcher:Show()
end

-- triangle on a slot (bound by its wrapped OnEnter)
local button = _G["SimpleControllerBagsMenuKey"] or CreateFrame("Button", "SimpleControllerBagsMenuKey", UIParent)
button:RegisterForClicks("AnyDown")
button:SetScript("OnClick", function()
	if at and not CursorHasItem() and not InRepairMode() and itemID(at[1], at[2]) then show() end
end)

local function follow(_, _, bag, slot)
	local moved = not at or at[1] ~= bag or at[2] ~= slot
	at = bag and { bag, slot } or nil
	if moved and menu and menu:IsShown() then close() end
end
local function onHide() at = nil close() end
B.menuFollow = follow
B.menuHide = onHide
local function hookBags()
	if not B.frame or B.menuHooked then return end
	B.menuHooked = true
	hooksecurefunc(B.frame, "Mark", function(...) return B.menuFollow(...) end)
	B.frame:HookScript("OnHide", function() return B.menuHide() end)
end
-- the bags are built at load, or when a fight at load ends (Look.lua)
if B.frame then
	hookBags()
else
	SimpleController.Events("Bags/Menu", { "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED" }, function(self)
		if not B.frame then return end
		self:UnregisterAllEvents()
		hookBags()
	end)
end
