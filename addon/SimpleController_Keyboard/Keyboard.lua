-- The controller keyboard: its key (Keybindings > Simple Controller), pressed with a
-- text box focused, opens it by that box, in a fight too, chat included. The box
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
-- write into: one Blizzard forbids to addons, or protects (itself or a frame it is in),
-- is never opened by; one Blizzard locks
-- against addon text (SetSecurityDisableSetText) refuses the first key, and the
-- keyboard closes saying so; the auction search is never written to: our text in
-- that box makes the player's Search run tainted, and the cursor then fails in the
-- auction house until a reload (measured 2026-11-23). There, and only there, the words
-- show on a strip of the keyboard's own, Search asks the game directly, and Blizzard's
-- list shows the results; every other box shows what is typed itself. Should Blizzard
-- still block an action of ours, the keyboard says which, and what box it last wrote
-- into.
--
-- A focused box or the catcher swallows the key's binding, so the key is read from
-- the pad's state, by the buttons the binding names.

local _, KB = ...

BINDING_NAME_SIMPLECONTROLLER_KEYBOARD = "Controller keyboard"

local KEY_W, KEY_H, PITCH_X, PITCH_Y = 44, 28, 50, 36
local ROWS = { "1234567890", "qwertyuiop", "asdfghjkl'", "zxcvbnm-.," }
-- the Symbols key's layer, for one key press as Shift is
local SYMBOLS = { "1234567890", "@#$%^&*()=", "/\\:;+[]{}'", "<>~`|!?-.," }
local SHIFTED = { ["'"] = '"', ["-"] = "_", ["."] = "!", [","] = "?" }
local FALLBACK_MAX = 255
local GAP = 8 -- between the box and the keyboard
local REFUSED = "AddOns can't write to this text box."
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

-- A notice: a line in chat, as other addons print theirs (measured with the taint log on,
-- 2026-11-24).
local function say(message)
	DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Simple Controller: Keyboard:|r " .. message) -- rules: ok the player wants chat; measured with the taint log on (2026-11-24)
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

-- what a key types now; a pipe is the game's escape character, so it is doubled,
-- as the game's own box does for a typed one
local function face(key)
	local c = symbols and key.symbol or key.char
	local out = shifted and (SHIFTED[c] or c:upper()) or c
	return (out:gsub("|", "||"))
end

local function draw()
	frame.words.text:SetText(text .. "|cffc8b48c_|r")
	for _, key in ipairs(letters) do key:SetText(face(key)) end
	symbolsKey:SetText(symbols and "Letters" or "Symbols")
end

local function light()
	local key = grid[row][col]
	if key == lit then return end
	if lit then lit:SetLit(false) end
	key:SetLit(true)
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
	target:ClearFocus() -- rules: ok the box lets go after a search, as Blizzard's Search does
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
			say(REFUSED)
			return
		end
		wrote = target
		KB.Wrote(target)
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
	frame = CreateFrame("Frame", "SimpleControllerKeyboardFrame", UIParent)
	local width = PITCH_X * 10 + 44
	frame:SetSize(width, PITCH_Y * 5 + 56)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetClampedToScreen(true)
	frame:Hide()
	KB.Dialog(frame)
	-- the auction search's words: the one box the keyboard never writes into
	local words = CreateFrame("Frame", nil, frame)
	words:SetSize(width, 52)
	KB.Dialog(words)
	words.text = words:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	words.text:SetPoint("LEFT", 28, 0)
	words.text:SetPoint("RIGHT", -28, 0)
	words.text:SetJustifyH("LEFT")
	words.text:SetWordWrap(false)
	frame.words = words


	local function key(label, x, y, w, onClick)
		local b = KB.Button(frame)
		b:SetSize(w or KEY_W, KEY_H)
		b:SetText(label)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", onClick)
		return b
	end

	local left = (width - PITCH_X * 10 + (PITCH_X - KEY_W)) / 2
	local top = -24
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
		say(REFUSED)
		return
	end
	-- a protected box (or one inside a protected frame), or one not known safe
	-- (Boxes.lua): our text in it runs its code as ours. The auction search is never
	-- written to.
	if box ~= auctionBox() and not SimpleControllerKeyboard.Writable(box) then
		say(REFUSED)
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
	text = said or (isAuction and "") or before
	doneKey:SetText(glyph(HOTKEYS.Done) .. " " .. (isAuction and "Search" or "Done"))
	if said then row, col = #ROWS + 1, 9 else row, col = 3, 5 end
	light()
	draw()
	-- by the box, never over it: under it, or over it where there is no room under
	-- (chat, at the screen's foot); the screen's edges keep it on
	local scale = box:GetEffectiveScale() / frame:GetEffectiveScale()
	local below = (box:GetBottom() or 0) * scale
	local words = frame.words
	local need = frame:GetHeight() + GAP + (isAuction and words:GetHeight() + GAP or 0)
	frame:ClearAllPoints()
	words:ClearAllPoints()
	-- the auction search's words on the keyboard's side away from the box
	if below >= need then
		frame:SetPoint("TOP", box, "BOTTOM", 0, -GAP)
		words:SetPoint("TOP", frame, "BOTTOM", 0, -GAP)
	else
		frame:SetPoint("BOTTOM", box, "TOP", 0, GAP)
		words:SetPoint("BOTTOM", frame, "TOP", 0, GAP)
	end
	words:SetShown(isAuction)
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
-- Toggle opens it by the focused box, or cancels it; dictation into the auction
-- search waits on it for Search.
SimpleControllerKeyboard = {
	Toggle = function()
		local box = focusedBox()
		if target then cancel() elseif box then open(box) end
	end,
	IsAuctionBox = function(box) return box == auctionBox() end,
	-- whether addon text may go into `box` (Boxes.lua): for dictation too
	Writable = function(box)
		return not box:IsForbidden() and not box:IsProtected() and (KB.Testing() or KB.Safe(box))
	end,
	REFUSED = REFUSED,
	Search = function(words) open(auctionBox(), words) end,
}

local wasDown = false
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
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
		say(("Blizzard blocked %s after the keyboard wrote into %s."):format(tostring(action), wrote and KB.PathOf(wrote) or "no box"))
		KB.Blocked(wrote, action)
	end
end)
