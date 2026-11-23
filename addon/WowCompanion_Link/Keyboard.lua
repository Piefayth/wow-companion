-- The controller keyboard: the Companion button tapped with a text box focused
-- opens it, in a fight too, over any box, chat included. The box keeps its focus:
-- taking it from our code runs Blizzard's closing of chat tainted, and putting it
-- back opens chat from addon code, which has cost the A and B buttons.
--
-- While it is open a catcher takes every pad button: the d-pad moves our
-- highlight, cross presses the key, circle cancels, the keys in HOTKEYS press
-- theirs from anywhere, and Delete held clears the line. EnableGamePadButton is
-- protected but Show and Hide of a plain frame are not, so it is enabled once and
-- only shown. Sticks are not buttons and stay the player's.
--
-- Each key writes into the box; cancelling puts back what it held. The auction
-- search is never written to: our text in that box makes the player's Search run
-- tainted, and the cursor then fails in the auction house until a reload, closing
-- it included (measured again 2026-11-23). The words are drawn over it by a frame
-- of ours; Search asks the game directly, and Blizzard's list shows the results.
-- Each opening there starts an empty line.
--
-- A focused box or the catcher may swallow the button's binding, so the press is
-- read from the pad's state. `owned` is that press: its tap, if the binding
-- delivers one too, is not the Companion window's.

local KEY_W, KEY_H, PITCH_X, PITCH_Y = 44, 28, 50, 36
local ROWS = { "1234567890", "qwertyuiop", "asdfghjkl'", "zxcvbnm-.," }
-- the Symbols key's layer, for one key press as Shift is
local SYMBOLS = { "1234567890", "@#$%^&*()=", "/\\:;+[]{}'", "<>~`|!?-.," }
local SHIFTED = { ["'"] = '"', ["-"] = "_", ["."] = "!", [","] = "?" }
local FALLBACK_MAX = 255
local REPEAT_FIRST, REPEAT_NEXT, CLEAR_AFTER = 0.3, 0.09, 0.6
local MOVES = { PADDLEFT = { 0, -1 }, PADDRIGHT = { 0, 1 }, PADDUP = { -1, 0 }, PADDDOWN = { 1, 0 } }
local HOTKEYS = { Shift = "PADLSHOULDER", Space = "PAD4", Delete = "PAD3", Done = "PADRSHOULDER" }

local frame, target, text, before, shifted, symbols
local letters, grid, doneKey, symbolsKey = {}, {}, nil, nil
local hotkeyed = {} -- pad button -> the key it presses
local row, col, lit = 3, 5, nil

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
		WC.Say("Open the auction house's Buy tab, then press Search.")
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

-- The line becomes `new`, in the box too, then shows what the box holds: chat
-- takes a slash command out of it, a number box refuses letters.
local function edit(new)
	text = new
	if target ~= auctionBox() then
		target:SetText(text) -- rules: ok a box the player chose, on their press
		if target == WC.Chat.ActiveBox() then WC.Chat.Parse(target) end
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

local catching = false
WC.AfterCombat(function()
	catcher:SetScript("OnGamePadButtonDown", function(_, key)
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
end)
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
	frame = CreateFrame("Frame", "WowCompanionKeyboard", UIParent, "BackdropTemplate")
	local width = PITCH_X * 10 + 44
	frame:SetSize(width, PITCH_Y * 5 + 108)
	frame:SetPoint("CENTER", 0, -140)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetClampedToScreen(true)
	frame:Hide()
	WC.Style.Dialog(frame)

	frame.line = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	frame.line:SetPoint("TOPLEFT", 28, -26)
	frame.line:SetPoint("TOPRIGHT", -28, -26)
	frame.line:SetJustifyH("LEFT")
	frame.line:SetWordWrap(false)

	local rule = CreateFrame("Frame", nil, frame)
	rule:SetHeight(16)
	rule:SetPoint("TOPLEFT", 22, -50)
	rule:SetPoint("TOPRIGHT", -22, -50)
	WC.Style.VineLine(rule, "", false, true, true)

	local function key(label, x, y, w, onClick)
		local b = WC.Style.Button(frame)
		b:SetSize(w or KEY_W, KEY_H)
		b:SetText(label)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", onClick)
		return b
	end

	local left = (width - PITCH_X * 10 + (PITCH_X - KEY_W)) / 2
	local top = -76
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
		local b = key(pad and (WowCompanion_Glyph(pad) .. " " .. label) or label, left + PITCH_X * (first - 1), y,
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

-- `said`: dictated words, already in the line with the highlight on Search
local function open(box, said)
	if not catching then
		WC.Say("The keyboard is ready after this fight: the UI loaded during it.")
		return
	end
	if not frame then build() end
	target, shifted, symbols = box, false, false
	before = box:GetText() or ""
	local isAuction = box == auctionBox()
	if isAuction and not over then buildOver(box) end
	text = said or (isAuction and "") or before
	doneKey:SetText(WowCompanion_Glyph(HOTKEYS.Done) .. " " .. (isAuction and "Search" or "Done"))
	if said then row, col = #ROWS + 1, 9 else row, col = 3, 5 end
	light()
	draw()
	frame:Show()
	catcher:Show()
end

-- Dictation into the auction search: the words wait on the keyboard for Search.
WC.Keyboard = {
	IsAuctionBox = function(box) return box == auctionBox() end,
	Search = function(words) open(auctionBox(), words) end,
}

-- the text box the keyboard would serve now
local function focusedBox()
	local box = GetCurrentKeyBoardFocus()
	if box and box.IsObjectType and box:IsObjectType("EditBox") and box:IsVisible() then
		return box
	end
end

local function talkDown()
	local settings = WC.Link.Settings()
	local talk = settings and settings.talk
	return talk and WC.Pad.Down()[talk] or false
end

local owned, wasDown, pressedAt, pressedBox
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	updateOver()
	local box = focusedBox()
	if target and box ~= target then close() end -- the box went: the pad must not stay taken
	if not (box or owned or wasDown) then return end
	local isDown = talkDown()
	if isDown and not wasDown then
		pressedAt, pressedBox = GetTime(), box
		owned = box ~= nil
	elseif wasDown and not isDown then
		if pressedBox and pressedBox == box and GetTime() - pressedAt <= WC.Link.TAP_MAX then
			if target then cancel() else open(box) end
		end
		pressedBox = nil
	end
	wasDown = isDown
end)

WC.Tap.Answer(5, function()
	if owned then
		owned = false
		return true
	end
end)
