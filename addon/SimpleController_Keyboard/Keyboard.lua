-- The controller keyboard: its key (Keybindings > Simple Controller), pressed with a
-- text box focused, opens it over that box, in a fight too, chat included. The box
-- keeps its focus: taking it from addon code runs Blizzard's closing of chat
-- tainted, and putting it back opens chat from addon code, which has cost the A and
-- B buttons.
--
-- While it is open a catcher takes every pad button: the d-pad moves the highlight,
-- cross presses the key, circle cancels, the keys in HOTKEYS press theirs from
-- anywhere, and Delete held clears the line. EnableGamePadButton is protected but
-- Show and Hide of a plain frame are not, so it is enabled once and only shown.
-- Sticks are not buttons and stay the player's.
--
-- Each key writes into the box; cancelling puts back what it held. Boxes it must not
-- write into: one Blizzard forbids to addons is never opened over; one Blizzard locks
-- against addon text (SetSecurityDisableSetText) refuses the first key, and the
-- keyboard closes saying so; the auction search is never written to: our text in
-- that box makes the player's Search run tainted, and the cursor then fails in the
-- auction house until a reload (measured 2026-11-23). There the words are drawn over
-- the box by a frame of ours, Search asks the game directly, and Blizzard's list
-- shows the results. Should Blizzard still block an action of ours, the keyboard says
-- which, and what box it last wrote into.
--
-- A focused box or the catcher swallows the key's binding, so the key is read from
-- the pad's state, by the buttons the binding names.

BINDING_NAME_SIMPLECONTROLLER_KEYBOARD = "Controller keyboard"

local KEY_W, KEY_H, PITCH_X, PITCH_Y = 44, 28, 50, 36
local ROWS = { "1234567890", "qwertyuiop", "asdfghjkl'", "zxcvbnm-.," }
-- the Symbols key's layer, for one key press as Shift is
local SYMBOLS = { "1234567890", "@#$%^&*()=", "/\\:;+[]{}'", "<>~`|!?-.," }
local SHIFTED = { ["'"] = '"', ["-"] = "_", ["."] = "!", [","] = "?" }
local FALLBACK_MAX = 255
local REPEAT_FIRST, REPEAT_NEXT, CLEAR_AFTER = 0.3, 0.09, 0.6
local MOVES = { PADDLEFT = { 0, -1 }, PADDRIGHT = { 0, 1 }, PADDUP = { -1, 0 }, PADDDOWN = { 1, 0 } }
local HOTKEYS = { Shift = "PADLSHOULDER", Space = "PAD4", Delete = "PAD3", Done = "PADRSHOULDER" }
-- the modifier names a gamepad binding is written with, and the setting naming the
-- button that is each
local EMULATED = { SHIFT = "GamePadEmulateShift", CTRL = "GamePadEmulateCtrl", ALT = "GamePadEmulateAlt" }

local frame, target, text, before, shifted, symbols, wrote
local letters, grid, doneKey, symbolsKey = {}, {}, nil, nil
local hotkeyed = {} -- pad button -> the key it presses
local row, col, lit = 3, 5, nil

-- A line in the middle of the screen that fades: chat is Blizzard's frame.
local notice
local function say(message)
	if not notice then
		notice = CreateFrame("Frame", nil, UIParent)
		notice:SetSize(800, 40)
		notice:SetPoint("TOP", 0, -180)
		notice:SetFrameStrata("DIALOG")
		notice.text = notice:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
		notice.text:SetAllPoints()
		local fade = notice:CreateAnimationGroup()
		local out = fade:CreateAnimation("Alpha")
		out:SetFromAlpha(1)
		out:SetToAlpha(0)
		out:SetStartDelay(4)
		out:SetDuration(1)
		fade:SetScript("OnFinished", function() notice:Hide() end)
		notice.fade = fade
	end
	notice.text:SetText(message)
	notice:Show()
	notice.fade:Stop()
	notice.fade:Play()
end

-- a pad button's picture for the active controller, else its name
local function glyph(key)
	local ok, atlas = pcall(InputIconTextureSetUtility.GetNormalActiveInputIconButtonTexture, key)
	if ok and type(atlas) == "string" and C_Texture.GetAtlasInfo(atlas) then
		return CreateAtlasMarkup(atlas, 18, 18)
	end
	return GetBindingText(key)
end

local function auctionBox()
	local house = AuctionHouseFrame
	return house and house.SearchBar and house.SearchBar.SearchBox
end

-- the words over the auction box: being typed, or the last search until
-- Blizzard's box is used or the house closes
local searched = ""
local over, overText, overHide
local function buildOver(box)
	over = CreateFrame("Frame", nil, UIParent)
	over:SetAllPoints(box)
	over:SetFrameStrata(box:GetFrameStrata())
	over:SetFrameLevel(box:GetFrameLevel() + 5)
	over.label = over:CreateFontString(nil, "OVERLAY")
	over.label:SetFontObject(box:GetFontObject())
	over.label:SetPoint("LEFT", (box:GetTextInsets()), 0)
	over.label:SetPoint("RIGHT", -18, 0)
	over.label:SetJustifyH("LEFT")
	over.label:SetWordWrap(false)
	over:Hide()
	-- Blizzard's "Search" prompt, faded by an animation of ours while words cover it
	overHide = over:CreateAnimationGroup()
	overHide:SetToFinalAlpha(true)
	local fade = overHide:CreateAnimation("Alpha")
	fade:SetTarget(box.Instructions)
	fade:SetFromAlpha(0)
	fade:SetToAlpha(0)
	fade:SetDuration(0.001)
	hooksecurefunc(AuctionHouseFrame.SearchBar, "StartSearch", function() searched = "" end)
end
local function updateOver()
	if not over then return end
	local box = auctionBox()
	if not box:IsVisible() then searched = "" end
	local want = ""
	if target == box then
		want = text
	elseif box:IsVisible() and box:GetText() == "" and not box:HasFocus() then
		want = searched
	end
	if want == overText then return end
	overText = want
	over.label:SetText(want)
	if want == "" then
		overHide:Stop()
		over:Hide()
	else
		over:Show()
		overHide:Play()
	end
end

-- what a key types now; a pipe is the game's escape character, so it is doubled,
-- as the game's own box does for a typed one
local function face(key)
	local c = symbols and key.symbol or key.char
	local out = shifted and (SHIFTED[c] or c:upper()) or c
	return (out:gsub("|", "||"))
end

local function draw()
	updateOver()
	frame.line:SetText(text .. "|cffc8b48c_|r")
	for _, key in ipairs(letters) do key:SetText(face(key)) end
	symbolsKey:SetText(symbols and "Letters" or "Symbols")
end

local function light()
	local key = grid[row][col]
	if key == lit then return end
	if lit then lit:UnlockHighlight() end
	key:LockHighlight()
	lit = key
end

local function limit()
	local max = target and target:GetMaxBytes() or 0
	return max > 1 and max - 1 or FALLBACK_MAX
end

local catcher = CreateFrame("Frame", nil, UIParent)
catcher:SetFrameStrata("TOOLTIP")
catcher:SetSize(1, 1)
catcher:SetPoint("CENTER")
catcher:Hide()
local held, nextAt

local function close()
	held = nil
	catcher:Hide()
	frame:Hide()
	target = nil
end

local function cancel()
	if target ~= auctionBox() and target:GetText() ~= before then
		target:SetText(before) -- rules: ok putting back the player's own text
	end
	close()
end

local function search()
	if not AuctionHouseFrame.BrowseResultsFrame:IsVisible() then
		say("Open the auction house's Buy tab, then press Search.")
		return
	end
	local order = Enum.AuctionHouseSortOrder
	C_AuctionHouse.SendBrowseQuery({
		searchString = text,
		sorts = {
			{ sortOrder = order.Price, reverseSort = false },
			{ sortOrder = order.Name, reverseSort = false },
		},
		filters = {},
		itemClassFilters = {},
	})
	searched = text
	target:ClearFocus() -- rules: ok the words show over the box once it has no focus
	close()
end

local function done()
	if target == auctionBox() then return search() end
	close()
end

local function chatBox()
	local get = ChatEdit_GetActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow)
	return get and get()
end

-- The line becomes `new`, in the box too, then shows what the box holds: chat
-- takes a slash command out of it ("/g hi" is read only when a space is typed or on
-- send, so the same parse runs here), a number box refuses letters. A box that
-- refuses every change is locked against addons.
local function edit(new)
	text = new
	if target ~= auctionBox() then
		local had = target:GetText() or ""
		target:SetText(text) -- rules: ok a box the player chose, on their press
		if text ~= had and target:GetText() == had then
			close()
			say("That box only takes typing: Blizzard locks it against addons.")
			return
		end
		wrote = target:GetName() or "a text box"
		if target == chatBox() and text:find("^/%S+ ") and target.ParseText then pcall(target.ParseText, target, 0) end
		text = target:GetText() or ""
	end
	draw()
end

local function press(typed)
	if #text + #typed > limit() then return end
	shifted, symbols = false, false
	edit(text .. typed)
end

-- one step on the grid, wrapping at its edges; a wide key fills several cells and
-- is one stop
local function move(step)
	local from = grid[row][col]
	repeat
		row = (row + step[1] - 1) % #grid + 1
		col = (col + step[2] - 1) % #grid[row] + 1
	until grid[row][col] ~= from
	light()
end

-- the buttons the keyboard's binding names, as the pad reports them
local function boundButtons()
	local key = GetBindingKey("SIMPLECONTROLLER_KEYBOARD")
	if not key then return nil end
	local buttons = {}
	for part in key:gmatch("[^-]+") do
		local emulated = EMULATED[part]
		buttons[#buttons + 1] = emulated and GetCVar(emulated) or part
	end
	return buttons
end

local function padDown()
	local ok, state = pcall(C_GamePad.GetDeviceMappedState)
	if not ok or type(state) ~= "table" or type(state.buttons) ~= "table" then return {} end
	local down = {}
	for index, isDown in pairs(state.buttons) do
		-- a Lua array from 1; ButtonIndexToBinding counts from 0
		local name = isDown and C_GamePad.ButtonIndexToBinding(index - 1)
		if name then down[name] = true end
	end
	return down
end

local catching = false
local function startCatching()
	catcher:SetScript("OnGamePadButtonDown", function(_, key)
		local bound = boundButtons()
		if bound and tContains(bound, key) then return end -- the key's own press, read from the pad
		if key == "PAD1" then
			grid[row][col]:Click()
		elseif key == "PAD2" then
			cancel()
		elseif MOVES[key] then
			move(MOVES[key])
			held, nextAt = key, GetTime() + REPEAT_FIRST
		elseif hotkeyed[key] then
			hotkeyed[key]:Click()
			if key == HOTKEYS.Delete then held, nextAt = key, GetTime() + CLEAR_AFTER end
		end
	end)
	catcher:SetScript("OnGamePadButtonUp", function(_, key)
		if key == held then held = nil end
	end)
	catcher:SetPropagateKeyboardInput(false)
	catcher:EnableGamePadButton(true)
	catching = true
end
if InCombatLockdown() then
	local wait = CreateFrame("Frame")
	wait:RegisterEvent("PLAYER_REGEN_ENABLED")
	wait:SetScript("OnEvent", function(self)
		self:UnregisterAllEvents()
		startCatching()
	end)
else
	startCatching()
end
catcher:SetScript("OnUpdate", function()
	if not held or GetTime() < nextAt then return end
	if held == HOTKEYS.Delete then
		held = nil
		edit("")
	else
		move(MOVES[held])
		nextAt = GetTime() + REPEAT_NEXT
	end
end)

local function build()
	frame = CreateFrame("Frame", "SimpleControllerKeyboardFrame", UIParent, "DialogBorderDarkTemplate")
	local width = PITCH_X * 10 + 44
	frame:SetSize(width, PITCH_Y * 5 + 96)
	frame:SetPoint("CENTER", 0, -140)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetClampedToScreen(true)
	frame:Hide()

	frame.line = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	frame.line:SetPoint("TOPLEFT", 28, -26)
	frame.line:SetPoint("TOPRIGHT", -28, -26)
	frame.line:SetJustifyH("LEFT")
	frame.line:SetWordWrap(false)

	local function key(label, x, y, w, onClick)
		local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		b:SetSize(w or KEY_W, KEY_H)
		b:SetText(label)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", onClick)
		return b
	end

	local left = (width - PITCH_X * 10 + (PITCH_X - KEY_W)) / 2
	local top = -62
	for r, keys in ipairs(ROWS) do
		grid[r] = {}
		for i = 1, #keys do
			local c = keys:sub(i, i)
			local b = key(c, left + (i - 1) * PITCH_X, top - (r - 1) * PITCH_Y, nil, function(self) press(face(self)) end)
			b.char, b.symbol = c, SYMBOLS[r]:sub(i, i)
			letters[#letters + 1] = b
			grid[r][i] = b
		end
	end
	local y = top - #ROWS * PITCH_Y
	local bottom = {}
	grid[#ROWS + 1] = bottom
	local function wide(label, first, cells, onClick)
		local pad = HOTKEYS[label]
		local b = key(pad and (glyph(pad) .. " " .. label) or label, left + PITCH_X * (first - 1), y,
			PITCH_X * cells - 6, onClick)
		if pad then hotkeyed[pad] = b end
		for i = first, first + cells - 1 do bottom[i] = b end
		return b
	end
	wide("Shift", 1, 2, function()
		shifted = not shifted
		draw()
	end)
	symbolsKey = wide("Symbols", 3, 2, function()
		symbols = not symbols
		draw()
	end)
	wide("Space", 5, 2, function() press(" ") end)
	wide("Delete", 7, 2, function() edit(text:sub(1, text:sub(-2) == "||" and -3 or -2)) end)
	doneKey = wide("Done", 9, 2, done)
end

-- `said`: words already in the line, with the highlight on Done (Search)
local function open(box, said)
	if box:IsForbidden() then
		say("Blizzard does not let addons near that box.")
		return
	end
	if not catching then
		say("The keyboard is ready after this fight: the UI loaded during it.")
		return
	end
	if not frame then build() end
	target, shifted, symbols = box, false, false
	before = box:GetText() or ""
	local isAuction = box == auctionBox()
	if isAuction and not over then buildOver(box) end
	text = said or (isAuction and "") or before
	doneKey:SetText(glyph(HOTKEYS.Done) .. " " .. (isAuction and "Search" or "Done"))
	if said then row, col = #ROWS + 1, 9 else row, col = 3, 5 end
	light()
	draw()
	frame:Show()
	catcher:Show()
end

-- the text box the keyboard would serve now
local function focusedBox()
	local box = GetCurrentKeyBoardFocus()
	if box and box.IsObjectType and box:IsObjectType("EditBox") and box:IsVisible() then
		return box
	end
end

-- Other addons open it with their own keys (WoW Companion's talk button tapped):
-- Toggle opens it over the focused box, or cancels it; dictation into the auction
-- search waits on it for Search.
SimpleControllerKeyboard = {
	Toggle = function()
		local box = focusedBox()
		if target then cancel() elseif box then open(box) end
	end,
	IsAuctionBox = function(box) return box == auctionBox() end,
	Search = function(words) open(auctionBox(), words) end,
}

local wasDown = false
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	updateOver()
	local box = focusedBox()
	if target and box ~= target then close() end -- the box went: the pad must not stay taken
	if not (box or wasDown) then return end
	local bound, isDown = boundButtons(), false
	if bound then
		local down = padDown()
		isDown = true
		for _, button in ipairs(bound) do isDown = isDown and down[button] == true end
	end
	if isDown and not wasDown then SimpleControllerKeyboard.Toggle() end
	wasDown = isDown
end)

-- an action Blizzard blocked as ours, said with the box the keyboard last wrote into
local blocked = CreateFrame("Frame")
blocked:RegisterEvent("ADDON_ACTION_BLOCKED")
blocked:RegisterEvent("ADDON_ACTION_FORBIDDEN")
blocked:SetScript("OnEvent", function(_, _, addon, action)
	if addon == "SimpleController_Keyboard" then
		say(("Blizzard blocked %s after the keyboard wrote into %s."):format(tostring(action), wrote or "no box"))
	end
end)
