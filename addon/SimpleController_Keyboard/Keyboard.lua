-- The controller keyboard: its key (Keybindings > Simple Controller), pressed with a
-- text box focused, opens it by that box, in a fight too, chat included. The box
-- keeps its focus: taking it from addon code runs Blizzard's closing of chat
-- tainted, and putting it back opens chat from addon code, which has cost the A and
-- B buttons.
--
-- While it is open a catcher takes every pad button: the d-pad moves the highlight,
-- cross presses the key, circle closes it (what is written stays), the keys in HOTKEYS press theirs from
-- anywhere, and Delete held clears the line. EnableGamePadButton is protected but
-- Show and Hide of a plain frame are not, so it is enabled once and only shown.
-- Sticks are not buttons and stay the player's.
--
-- R2 held shows the shortcuts on the d-pad and face buttons; one pressed opens its
-- flyout (Links.lua): links seen in chat (ChatLinks.lua), what is worn and carried,
-- quests, professions, names (People.lua), phrases (Phrases.lua), and for the chat box
-- its channels and commands. What is picked goes into the line with a space before
-- it (a channel or command at its start), and Delete takes a link out whole.
--
-- Each key writes into the box. Boxes it must not
-- write into: one Blizzard forbids to addons, or protects (itself or a frame it is in),
-- is never opened by; one Blizzard locks
-- against addon text (SetSecurityDisableSetText) refuses the first key, and the
-- keyboard closes saying so. Two auction boxes are never written to, the keyboard
-- doing their job itself, the words on a strip of its own: the search (our text there
-- made the player's Search run tainted, and the cursor then failed in the auction house
-- until a reload, 2026-11-23), where Search asks the game directly and Blizzard's list
-- shows the results; and a commodity's buy quantity (our text there made the purchase
-- run tainted and the house refused it, 2026-11-25), where Done asks the house's price
-- for that many (StartCommoditiesPurchase, on the player's press), the strip shows it,
-- and Done again buys (ConfirmCommoditiesPurchase); typing again or closing lets the
-- price go. Every other box shows what is typed itself. Should Blizzard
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
-- Done is circle, which closes the keyboard; R1 and L1 take the suggestions (Words.lua)
local HOTKEYS = { Shift = "PADLTRIGGER", Space = "PAD4", Delete = "PAD3" }
local SHORTCUT = "PADRTRIGGER"
-- in the order they are drawn: the d-pad's, then the face buttons'
local SHORTCUTS = { { "PADDLEFT", "Channel" }, { "PADDUP", "Names" }, { "PADDRIGHT", "Phrases" }, { "PADDDOWN", "Chat" },
	{ "PAD3", "Items" }, { "PAD4", "Quests" }, { "PAD2", "Professions" }, { "PAD1", "Commands" } }
local CHAT_ONLY = { Channel = true, Commands = true }
-- the modifier names a gamepad binding is written with, and the setting naming the
-- button that is each
local EMULATED = { SHIFT = "GamePadEmulateShift", CTRL = "GamePadEmulateCtrl", ALT = "GamePadEmulateAlt" }

local frame, target, text, shifted, symbols, wrote
local finishing -- SimpleControllerKeyboard.Edit's caller, told once the keyboard closes
local own -- "search" or "buy": a box the keyboard does the job of, never writing into it
local quote -- { id, n, total, bought } while a buy is priced, or confirmed and unanswered
local letters, grid, doneKey, symbolsKey = {}, {}, nil, nil
local layer, shortcutHint -- the shortcuts shown while R2 is held; off for the auction boxes
local hotkeyed = {} -- pad button -> the key it presses
local SUGGEST = { "PADRSHOULDER", "PADLSHOULDER" } -- the best, the next
local suggested, suggestions = {}, {}
local row, col, lit = 3, 5, nil

local function say(message) SimpleController.Say(message, "Keyboard") end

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
local function buyDisplay()
	local buy = AuctionHouseFrame and AuctionHouseFrame.CommoditiesBuyFrame
	return buy and buy.BuyDisplay
end
local function ownOf(box)
	if box == auctionBox() then return "search" end
	local display = buyDisplay()
	if display and display.QuantityInput and box == display.QuantityInput.InputBox then return "buy" end
end
local function money(c) return C_CurrencyInfo.GetCoinTextureString(c) end

-- what a key types now; a pipe is the game's escape character, so it is doubled,
-- as the game's own box does for a typed one
local function face(key)
	local c = symbols and key.symbol or key.char
	local out = shifted and (SHIFTED[c] or c:upper()) or c
	return (out:gsub("|", "||"))
end

local function draw()
	local priced = quote and quote.total and ("|cffc8b48c   %d for %s|r"):format(quote.n, money(quote.total))
	frame.words.text:SetText(text .. "|cffc8b48c_|r" .. (priced or ""))
	suggested = own ~= "buy" and KB.Complete(text:match("[%w']*$"), #SUGGEST) or {}
	for i, label in ipairs(suggestions) do
		label:SetText(suggested[i] and (glyph(SUGGEST[i]) .. " " .. suggested[i]) or "")
	end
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

-- the price asked and not bought goes back to the house
local function letGo()
	if quote and not quote.bought then
		quote = nil
		C_AuctionHouse.CancelCommoditiesPurchase()
	end
end

local function close()
	local finish = finishing
	finishing = nil
	letGo()
	KB.CloseLinks()
	if layer then layer:Hide() end
	held, own = nil, nil
	catcher:Hide()
	frame:Hide()
	target = nil
	if finish then finish() end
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

-- a box of ours does its job on the Done key alone: circle never searches or buys
local function doneLabel(word) doneKey:SetText(own and word or glyph("PAD2") .. " " .. word) end

local function buy()
	if quote then
		if not quote.total then return end -- the house has not priced it yet
		quote.bought = true
		C_AuctionHouse.ConfirmCommoditiesPurchase(quote.id, quote.n)
		target:ClearFocus() -- rules: ok the box lets go after the buy, as Blizzard's Buy does
		close()
		return
	end
	local n = tonumber(text)
	local display = buyDisplay()
	local id = display and display:GetItemID()
	if not (n and n > 0 and id) then
		say("Type how many to buy.")
		return
	end
	quote = { id = id, n = n }
	C_AuctionHouse.StartCommoditiesPurchase(id, n)
	doneLabel("Pricing")
end

local function done()
	if own == "search" then return search() end
	if own == "buy" then return buy() end
	close()
end

-- told each purchase made here (itemID, quantity, total paid): the game's own
-- COMMODITY_PURCHASED never fires on this client
local boughtWatchers = {}

local house = CreateFrame("Frame")
for _, ev in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED",
	"COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_CLOSED" }) do
	house:RegisterEvent(ev)
end
house:SetScript("OnEvent", function(_, ev, _, total)
	if not quote then return end
	local name = C_Item.GetItemNameByID(quote.id) or ("item " .. quote.id)
	if ev == "COMMODITY_PRICE_UPDATED" and not quote.bought then
		quote.total = total
		doneLabel("Buy")
		draw()
	elseif ev == "COMMODITY_PURCHASE_SUCCEEDED" and quote.bought then
		for _, fn in ipairs(boughtWatchers) do pcall(fn, quote.id, quote.n, quote.total) end
		say(("Bought %s x%d for %s; it comes by mail."):format(name, quote.n, money(quote.total)))
		quote = nil
	elseif ev ~= "COMMODITY_PRICE_UPDATED" then
		if ev == "COMMODITY_PRICE_UNAVAILABLE" then say(("Not %d %s listed any more."):format(quote.n, name)) end
		if ev == "COMMODITY_PURCHASE_FAILED" then say(("Buying %s x%d failed."):format(name, quote.n)) end
		quote = nil
		if target and own == "buy" then
			doneLabel("Price")
			draw()
		end
	end
end)

local function chatBox()
	local get = ChatEdit_GetActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow)
	return get and get()
end

-- The line becomes `new`, in the box too, then shows what the box holds: chat
-- takes a slash command out of it ("/g hi" is read only when a space is typed or on
-- send, so the same parse runs here), a number box refuses letters. A box that
-- refuses every change is locked against addons.
local function edit(new)
	if own == "buy" then
		new = new:gsub("%D", "")
		if quote and new ~= text then
			letGo()
			doneLabel("Price")
		end
	end
	text = new
	if not own then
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

-- `replaces`: how many letters at the line's end it takes the place of (a name
-- narrowed by its first letters)
local function insert(put, replaces)
	local line = text:sub(1, #text - (replaces or 0))
	local typed = (line == "" or line:sub(-1) == " ") and put or " " .. put
	if #line + #typed > limit() then
		say("That would make the line too long.")
		return
	end
	KB.CloseLinks()
	shifted, symbols = false, false
	edit(line .. typed)
end

-- the suggestion on SUGGEST[i] in place of the word being written, and a space
local function take(i)
	local word = suggested[i]
	if not word then return end
	local new = text:sub(1, #text - #text:match("[%w']*$")) .. word .. " "
	if #new > limit() then return end
	shifted, symbols = false, false
	edit(new)
end

-- a flyout's pick: a channel or command goes at the line's start, anything else at
-- its end; either takes the place of the word that narrowed the list
local function picked(entry, replaces)
	if not entry.prefix then return insert(entry.put, replaces) end
	local line = text:sub(1, #text - replaces):gsub("^%s+", "")
	if #entry.prefix + #line > limit() then
		say("That would make the line too long.")
		return
	end
	KB.CloseLinks()
	edit(entry.prefix .. line)
end

local function shortcut(kind)
	layer:Hide()
	if CHAT_ONLY[kind] and target ~= chatBox() then
		say(kind .. " are for the chat box.")
		return
	end
	KB.OpenLinks(kind, frame, picked, text:match("[%w']*$"))
end

-- one character, or a whole link at the line's end (|c..|H..|h[..]|h|r): a typed
-- pipe is doubled, so a link's codes are the single ones
local function deleteOne()
	if text:find("[^|]|h|r$") or text:find("[^|]|h$") then
		local from
		for at in text:gmatch("()|H") do
			if text:sub(at - 1, at - 1) ~= "|" then from = at end
		end
		if from then
			from = text:sub(1, from - 1):match("()|c[^|]*$") or from
			return edit(text:sub(1, from - 1))
		end
	end
	edit(text:sub(1, text:sub(-2) == "||" and -3 or -2))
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
		if key == SHORTCUT then
			if not own then layer:Show() end
		elseif layer:IsShown() then
			for _, s in ipairs(SHORTCUTS) do
				if s[1] == key then shortcut(s[2]) end
			end
		elseif KB.LinksOpen() then
			KB.LinksKey(key, MOVES[key])
		elseif key == "PAD1" then
			grid[row][col]:Click()
		elseif key == "PAD2" then
			close()
		elseif tIndexOf(SUGGEST, key) then
			take(tIndexOf(SUGGEST, key))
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
		if key == SHORTCUT then layer:Hide() end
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
	frame:SetSize(width, PITCH_Y * 6 + 76)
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
	-- the suggestions, over the keys: the best on the left
	for i = 1, #SUGGEST do
		local label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		label:SetPoint("TOPLEFT", left + (i - 1) * PITCH_X * 5, -30)
		label:SetWidth(PITCH_X * 5 - 6)
		label:SetJustifyH("LEFT")
		label:SetWordWrap(false)
		suggestions[i] = label
	end
	local top = -24 - PITCH_Y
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
	wide("Delete", 7, 2, deleteOne)
	doneKey = wide("Done", 9, 2, done)
	-- under the keys, what R2 does; while it is held, the shortcuts over the keys
	shortcutHint = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	shortcutHint:SetPoint("TOPLEFT", left, y - PITCH_Y + 2)
	shortcutHint:SetText(glyph(SHORTCUT) .. " Shortcuts")
	layer = CreateFrame("Frame", nil, frame)
	layer:SetPoint("TOPLEFT", 8, -8)
	layer:SetPoint("BOTTOMRIGHT", -8, 8)
	layer:SetFrameLevel(frame:GetFrameLevel() + 20)
	layer:EnableMouse(true)
	layer:Hide()
	KB.Dialog(layer)
	local cellW = PITCH_X * 5 - 6
	for i, s in ipairs(SHORTCUTS) do
		local b = KB.Button(layer)
		b:SetSize(cellW, KEY_H + 8)
		b:SetText(glyph(s[1]) .. " " .. s[2])
		local column, line = math.floor((i - 1) / 4), (i - 1) % 4
		b:SetPoint("TOPLEFT", frame, "TOPLEFT", left + column * PITCH_X * 5, -32 - line * (KEY_H + 18))
	end
end

-- `said`: words already in the line, with the highlight on Done (Search)
local function open(box, said)
	if box:IsForbidden() then
		say(REFUSED)
		return
	end
	-- a protected box (or one inside a protected frame), or one not known safe
	-- (Boxes.lua): our text in it runs its code as ours. The auction boxes the
	-- keyboard does the job of are never written to.
	if not ownOf(box) and not SimpleControllerKeyboard.Writable(box) then
		say(REFUSED)
		return
	end
	if not catching then
		say("The keyboard is ready after this fight: the UI loaded during it.")
		return
	end
	if not frame then build() end
	target, shifted, symbols = box, false, false
	letGo()
	own = ownOf(box)
	local isAuction = own ~= nil
	text = said or (own == "search" and "") or box:GetText() or ""
	doneLabel(own == "search" and "Search" or own == "buy" and "Price" or "Done")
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
	shortcutHint:SetShown(not isAuction)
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
-- Toggle opens it by the focused box, or closes it; dictation into the auction
-- search waits on it for Search.
SimpleControllerKeyboard = {
	Toggle = function()
		local box = focusedBox()
		if target then close() elseif box then open(box) end
	end,
	-- opens by another addon's box (focused, and named safe in Boxes.lua) and calls
	-- finish() once the keyboard closes, however it closes: what is written is kept
	Edit = function(box, finish)
		if target then close() end
		open(box)
		if target == box then finishing = finish end
	end,
	IsAuctionBox = function(box) return box == auctionBox() end,
	-- whether addon text may go into `box` (Boxes.lua): for dictation too
	Writable = function(box)
		return not box:IsForbidden() and not box:IsProtected() and not KB.Unsafe(box) and (KB.Testing() or KB.Safe(box))
	end,
	REFUSED = REFUSED,
	Search = function(words) open(auctionBox(), words) end,
	-- links seen in chat, newest first, through reloads (ChatLinks.lua): link, data,
	-- kind ("item", "trade"...), label ("[Name]"), from, where, at
	Links = function(kind) return KB.ChatLinks(kind) end,
	-- who can be named now (People.lua), group first: name, from, also (other names they go by)
	People = function() return KB.People() end,
	OnBought = function(fn) boughtWatchers[#boughtWatchers + 1] = fn end,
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
