-- Triangle opens the focused slot's menu. The menu takes pad input while
-- shown. Up and down choose, cross presses, circle or triangle closes.
-- Each MenuEntry{label, when, run} adds room for one line. Split in combat
-- lifts the amount for the player to put down with cross.

local B = SimpleControllerBags
local SC = SimpleController
local ROW_H, PAD_X, TOP, HEAD_H, PAD_B = 22, 12, 12, 38, 12
local menu, head, highlight, at, splitting, chosen
local entries, rows, open = {}, {}, {}

local function addRow(i)
	local row = menu:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row:SetPoint("LEFT", menu, "TOPLEFT", PAD_X + 6, -TOP - HEAD_H - (i - 0.5) * ROW_H)
	row:Hide()
	rows[i] = row
end
function B.MenuEntry(e)
	entries[#entries + 1] = e
	if menu then addRow(#entries) end
end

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

local split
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
	when = function(bag, slot) return not B.Lock.At(bag, slot) end,
	run = function(bag, slot) B.ConfirmDestroy(bag, slot) end }
B.MenuEntry{ label = CONTEXT_ACTION_LABEL_SPLIT_ITEM_STACK or "Split stack",
	when = function(bag, slot)
		local n, locked = count(bag, slot)
		return n > 1 and not locked and emptyFor(itemID(bag, slot)) ~= nil
	end,
	run = function(bag, slot) split(bag, slot) return true end }
B.MenuEntry{ label = function(bag, slot) return B.Lock.ByGUID(bag, slot) and "Unlock" or "Lock" end,
	when = function(bag, slot) return not B.Lock.InSet(bag, slot) end,
	run = function(bag, slot) B.Lock.Toggle(bag, slot) end }

local function draw()
	local n = splitting and 1 or #open
	local w = head.name:GetStringWidth() + 30
	for i = 1, n do
		local words = open[i].label
		if splitting then words = ("|cffffd100<|r  %d  |cffffd100>|r"):format(splitting.n)
		elseif type(words) == "function" then words = words(at.bag, at.slot) end
		local r = rows[i]
		r:SetText(words)
		r:SetFontObject(i == chosen and "GameFontHighlight" or "GameFontNormal")
		r:Show()
		w = math.max(w, r:GetStringWidth() + 6)
	end
	for i = n + 1, #rows do rows[i]:Hide() end
	highlight:ClearAllPoints()
	highlight:SetPoint("LEFT", rows[chosen], "LEFT", -6, 0)
	highlight:SetWidth(w + 28)
	menu:SetSize(w + 2 * PAD_X + 28, TOP + HEAD_H + n * ROW_H + PAD_B)
end
local function drawHead()
	local info = C_Container.GetContainerItemInfo(at.bag, at.slot)
	head.icon:SetTexture(info and info.iconFileID)
	head.name:SetText(info and C_Item.GetItemNameByID(info.itemID) or "")
	local c = info and ITEM_QUALITY_COLORS[info.quality or 1]
	if c then head.name:SetTextColor(c.r, c.g, c.b) end
end

function split(bag, slot)
	splitting = { bag = bag, slot = slot, n = 1, max = count(bag, slot) - 1 }
	chosen = 1
	draw()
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
			draw()
			return true
		elseif pressed == "PAD1" then doSplit() menu:Hide()
		elseif pressed == "PAD2" then splitting = nil chosen = 1 draw()
		elseif pressed == "PAD4" then menu:Hide() end
		return
	end
	if pressed == "PADDUP" or pressed == "PADDDOWN" then
		chosen = (chosen - 1 + (pressed == "PADDUP" and -1 or 1)) % #open + 1
		draw()
		return true
	elseif pressed == "PAD1" then
		if open[chosen].run(at.bag, at.slot) ~= true then menu:Hide() end
	elseif pressed == "PAD2" or pressed == "PAD4" then
		menu:Hide()
	end
end

function B.BuildMenu(bags)
	menu = CreateFrame("Frame", "SimpleControllerBagsMenu", UIParent, "BackdropTemplate")
	menu:SetFrameStrata("TOOLTIP")
	menu:SetClampedToScreen(true)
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
	highlight = menu:CreateTexture(nil, "ARTWORK")
	highlight:SetHeight(ROW_H)
	highlight:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
	highlight:SetBlendMode("ADD")
	for i = 1, #entries do addRow(i) end
	menu:SetPropagateKeyboardInput(false)
	menu:EnableGamePadButton(true)
	menu:SetScript("OnGamePadButtonDown", function(_, pressed)
		if key(pressed) then held, nextAt = pressed, GetTime() + REPEAT_FIRST end
	end)
	menu:SetScript("OnGamePadButtonUp", function(_, pressed) if pressed == held then held = nil end end)
	menu:SetScript("OnUpdate", function()
		if held and GetTime() >= nextAt then
			nextAt = GetTime() + REPEAT
			if not key(held) then held = nil end
		end
	end)

	local button = CreateFrame("Button", "SimpleControllerBagsMenuKey", UIParent)
	button:RegisterForClicks("AnyDown")
	button:SetScript("OnClick", function()
		local b = bags.focused
		at = bags.meta[b]
		if not at or CursorHasItem() or InRepairMode() or not itemID(at.bag, at.slot) then return end
		wipe(open)
		for _, e in ipairs(entries) do
			local ok, shown = true, true
			if e.when then ok, shown = pcall(e.when, at.bag, at.slot) end
			if ok and shown then open[#open + 1] = e end
		end
		chosen, splitting, held = 1, nil, nil
		drawHead()
		draw()
		menu:ClearAllPoints()
		menu:SetPoint("TOPRIGHT", b, "TOPLEFT", -4, 0)
		menu:Show()
	end)
	return menu
end
