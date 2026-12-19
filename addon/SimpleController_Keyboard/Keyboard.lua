-- dev-load: never (the controller input frames and auction buyer are installed once at login)
-- Simple Controller: Keyboard, an addon of the suite: it needs the core,
-- SimpleController, for its notices (Say). Saved: SimpleControllerKeyboardDB. Other
-- addons use it through SimpleControllerKeyboard (below): Toggle, Edit (a box of
-- theirs, told when the keyboard closes), Search, Links, People, OnClosed (told the box
-- at every close: a box another addon focused lets go then), SetBuyer, Writable.
--
-- The controller keyboard: its key (Keybindings > Simple Controller), pressed with a
-- text box focused, or the controller's cursor on one (which it then focuses, no box
-- having focus), opens it by that box (under it, or over it where there is no room
-- under), in a fight too, chat included. A focused box
-- keeps its focus: taking it from addon code runs Blizzard's closing of chat
-- tainted, and putting it back opens chat from addon code, which has cost the A and
-- B buttons.
--
-- While it is open a catcher takes the pad buttons it uses (the rest go on to the
-- game out of a fight, USED): the d-pad moves the highlight,
-- cross presses the key, circle closes it (what is written stays), the keys in HOTKEYS press theirs from
-- anywhere, and Delete held clears the line. EnableGamePadButton is protected but
-- Show and Hide of a plain frame are not, so it is enabled once and only shown.
-- The sticks' tilts are not buttons and stay the player's; L3 and R3, clicks, are Shift and Symbols.
--
-- A trigger held shows its shortcuts on the d-pad and face buttons; one pressed opens
-- what it offers (Links.lua), in one of two ways. A page takes the keys' place: eight
-- entries on the d-pad and face buttons, each picked by its own button, L1 and R1 to turn,
-- a trigger to go back; it opens on page 1 every time. A search puts a list over the
-- keys that the line's last word narrows as it is typed: its best four laid out as the
-- face buttons are (the player, 2026-12-03: a linear list picked by face buttons was not
-- intuitive), and L1 or R1 held lights them, that face button picking (the player,
-- 2026-11-30); L1 or R1 let go with nothing picked takes its
-- suggestion, as without a list. Circle closes it. What is picked goes into the line
-- with a space before it (a channel or command at its start, a search's pick in place of
-- what narrowed it), and Delete takes a link out whole.
--
-- Each key writes into the box. It opens only by a box known safe (Boxes.lua), never
-- one Blizzard forbids to addons or protects (itself or a frame it is in). Two auction boxes are never written to, the keyboard
-- doing their job itself, the words in its own top row: the search (our text there
-- made the player's Search run tainted, and the cursor then failed in the auction house
-- until a reload, 2026-11-23), where Market queues Search when installed. The standalone
-- keyboard sends it directly. Blizzard displays the results. The second box
-- is a commodity's buy quantity (our text there made the purchase
-- run tainted and the house refused it, 2026-11-25), where Done asks the house's price
-- for that many (StartCommoditiesPurchase, on the player's press), the row shows it,
-- and Done again buys (ConfirmCommoditiesPurchase); typing again or closing lets the
-- price go. Every other box shows what is typed itself. Should Blizzard
-- still block an action of ours, the keyboard says which, and what box it last wrote
-- into.
--
-- A focused box or the catcher swallows the key's binding, so the key is read from
-- the pad's state, by the buttons the binding names. With no box focused the key is
-- Blizzard's own Open Chat (a non-priority override, set out of a fight): its binding
-- opens the chat box securely, and the box focused under the still-held key opens the
-- keyboard on the same press.

local _, KB = ...

BINDING_NAME_SIMPLECONTROLLER_KEYBOARD = "Controller keyboard"

-- a letter key, the gutter between keys, the letters' and the wide keys' type sizes
local KEY_W, KEY_H, GUTTER, LETTER_SIZE, WIDE_SIZE = 50, 38, 6, 20, 14
local KEY_GLYPH = 24 -- a pad button's picture on a key (KB.Glyph)
local PITCH_X, PITCH_Y = KEY_W + GUTTER, KEY_H + GUTTER
local ROWS = { "1234567890", "qwertyuiop", "asdfghjkl'", "zxcvbnm-.," }
-- the Symbols key's layer, for one key press as Shift is
local SYMBOLS = { "1234567890", "@#$%^&*()=", "/\\:;+[]{}'", "<>~`|!?-.," }
local SHIFTED = { ["'"] = '"', ["-"] = "_", ["."] = "!", [","] = "?" }
local FALLBACK_MAX = 255
local GAP = 8 -- between the box and the keyboard
local RIM = 6 -- the keyboard's rim (Style.lua, KB.Dialog)
local ROW_H, WORDS_H = 36, 44 -- a row over or under the keys (suggestions, the triggers' prompt); the auction words'
-- a search's list: its heading, then its best RESULT_ROWS on the face buttons' diamond
-- (KB.SLOTS' first four), three rows tall
local HEAD_H, RESULT_ROW, RESULT_PITCH, RESULT_ROWS = 30, 28, 32, 4
local REFUSED = "AddOns can't write to this text box."
local REPEAT_FIRST, REPEAT_NEXT, CLEAR_AFTER = 0.3, 0.09, 0.6
local MOVES = { PADDLEFT = { 0, -1 }, PADDRIGHT = { 0, 1 }, PADDUP = { -1, 0 }, PADDDOWN = { 1, 0 } }
-- Done is circle, which closes the keyboard; L1 and R1 take the suggestions (Words.lua)
local HOTKEYS = { Shift = "PADLSTICK", Symbols = "PADRSTICK", Space = "PAD4", Delete = "PAD3" }
-- each trigger held shows its shortcuts, a pad button each. What a fight needs is on R2's
-- face buttons, all under the right hand while the left steers (the player, 2026-11-30:
-- "panic reloads are very real"); the d-pads and L2 hold what waits for the fight's end.
local LAYERS = {
	PADRTRIGGER = { { "PAD1", "Commands" }, { "PAD2", "Channel" }, { "PAD3", "Recent" }, { "PAD4", "Phrases" },
		{ "PADDUP", "Names" }, { "PADDDOWN", "Chat" }, { "PADDLEFT", "Items" }, { "PADDRIGHT", "Quests" } },
	PADLTRIGGER = { { "PADDUP", "Emotes" }, { "PADDLEFT", "Professions" } },
}
local CHAT_ONLY = { Channel = true, Commands = true, Emotes = true }
-- the modifier names a gamepad binding is written with, and the setting naming the
-- button that is each
local EMULATED = { SHIFT = "GamePadEmulateShift", CTRL = "GamePadEmulateCtrl", ALT = "GamePadEmulateAlt" }

local frame, target, text, shifted, symbols, wrote
local finishing -- SimpleControllerKeyboard.Edit's caller, told once the keyboard closes
local closedWatchers = {} -- SimpleControllerKeyboard.OnClosed's: each told the box at every close
local own -- "search" or "buy": a box the keyboard does the job of, never writing into it
local buyer, quote -- Market owns the transaction when installed. Otherwise the keyboard is standalone.
local letters, grid, doneKey, symbolsKey = {}, {}, nil, nil
local layers = {} -- each trigger's shortcuts, shown in the keys' place while it is held; off for the auction boxes
local function hideLayers() for _, l in pairs(layers) do l:Hide() end end
local hotkeyed = {} -- pad button -> the key it presses
local SUGGEST = { "PADLSHOULDER", "PADRSHOULDER" } -- drawn left to right: the best on L1
local suggested, suggestions = {}, {}
local row, col, lit = 3, 5, nil
-- what a shortcut opened: a page ({ kind, list, page }) or a search ({ kind, list, from:
-- where in the line its words start, typed, shown: what they find, at: the row lit })
local paged, found
local column, columnUsed -- the search column whose shoulder is held; whether a row was picked by it
local stack, restack

local function say(message) SimpleController.Say(message, "Keyboard") end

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

local function light()
	local key = grid[row][col]
	if key == lit then return end
	if lit then lit:SetLit(false) end
	key:SetLit(true)
	lit = key
end

-- a shoulder held lights the diamond's entries, their buttons' pictures full; let go,
-- the pictures stay dim to show where each sits
local function paintRows()
	for _, b in ipairs(frame.results.rows) do
		local on = column ~= nil and b.entry ~= nil
		b.glyph:SetShown(b.entry ~= nil)
		b.glyph:SetAlpha(on and 1 or 0.4)
		b:SetLit(on)
	end
end

-- a search's list for the words typed since it opened
local function refreshFound()
	if not found then return end
	if #text < found.from then found.from = #text end
	local typed = text:sub(found.from + 1)
	found.typed, found.shown = typed, KB.Find(found.kind, found.list, typed)
	local results = frame.results
	for i, b in ipairs(results.rows) do
		local entry = found.shown[i]
		b.entry = entry
		b.icon:SetTexture(entry and entry.icon or nil)
		if entry then
			b:SetText(KB.RowText(entry))
			b:SetEnabled(true)
			b:Show()
		elseif i == 1 then
			b:SetText(("Nothing for \"%s\"."):format(typed))
			b:SetEnabled(false)
			b:Show()
		else
			b:Hide()
		end
	end
	local more = #found.shown - #results.rows
	results.title:SetText(found.kind .. (typed ~= "" and ("  |cffc8b48c%s|r"):format(typed) or ""))
	results.more:SetText(more > 0 and ("%d more: keep typing"):format(more) or "")
	paintRows()
end

local function draw()
	local priced = quote and quote.total and ("|cffc8b48c   %d for %s|r"):format(quote.n, money(quote.total))
	frame.words.text:SetText(text .. "|cffc8b48c_|r" .. (priced or ""))
	suggested = own ~= "buy" and KB.Complete(text:match("[%w']*$"), #SUGGEST) or {}
	for i, label in ipairs(suggestions) do
		label:SetText(suggested[i] or "")
		label.glyphs[1]:SetAlpha(suggested[i] and 1 or 0.35)
	end
	for _, key in ipairs(letters) do key:SetText(face(key)) end
	symbolsKey:SetText(symbols and "Letters" or "Symbols")
	refreshFound()
	if not lit then light() end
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
	local q = quote
	if not q or q.state == "sent" and not buyer then return end
	quote = nil
	if buyer then buyer.cancel(q) else C_AuctionHouse.CancelCommoditiesPurchase() end
end

-- the page or search open goes; the keys take the highlight back
local function closeFlyouts()
	if paged then
		paged = nil
		frame.page:Hide()
	end
	column = nil
	if found then
		found = nil
		restack()
		light()
	end
end

local function close()
	local finish = finishing
	finishing = nil
	letGo()
	closeFlyouts()
	hideLayers()
	held, own = nil, nil
	catcher:Hide()
	frame:Hide()
	local was = target
	target = nil
	if finish then finish() end
	for _, fn in ipairs(closedWatchers) do pcall(fn, was) end
end

local function search()
	if not AuctionHouseFrame.BrowseResultsFrame:IsVisible() then
		say("Open the auction house's Buy tab, then press Search.")
		return
	end
	if buyer then buyer.search(text)
	else
		local order = Enum.AuctionHouseSortOrder
		C_AuctionHouse.SendBrowseQuery({
			searchString = text,
			sorts = {
				{ sortOrder = order.Price, reverseSort = false },
				{ sortOrder = order.Name, reverseSort = false },
			},
			filters = {}, itemClassFilters = {},
		})
	end
	target:ClearFocus() -- the box lets go after a search, as Blizzard's Search does
	close()
end

-- a box of ours does its job on the Done key alone: circle never searches or buys
local function doneLabel(word)
	doneKey:SetText(word)
	doneKey:SetGlyph(not own and "PAD2" or nil, KEY_GLYPH)
end

local function buy()
	if quote then
		if quote.state ~= "priced" then return end
		if buyer then
			if not buyer.buy(quote.id, quote.n, quote) then return end
		else
			quote.state = "sent"
			C_AuctionHouse.ConfirmCommoditiesPurchase(quote.id, quote.n)
		end
		target:ClearFocus() -- the box lets go after the buy, as Blizzard's Buy does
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
	if buyer then
		quote = buyer.buy(id, n)
		if not quote then return end
	else
		quote = { id = id, n = n, state = "asking" }
		C_AuctionHouse.StartCommoditiesPurchase(id, n)
	end
	doneLabel("Pricing")
end

local function done()
	if own == "search" then return search() end
	if own == "buy" then return buy() end
	close()
end

local function refreshQuote()
	if not quote then return end
	if quote.state == "ended" then quote = nil end
	doneLabel(not quote and "Price" or quote.total and "Buy" or "Pricing")
	draw()
end

local house = CreateFrame("Frame")
for _, ev in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED",
	"COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_CLOSED" }) do
	house:RegisterEvent(ev)
end
house:SetScript("OnEvent", function(_, ev, _, total)
	if not quote then return end
	local name = C_Item.GetItemNameByID(quote.id) or ("item " .. quote.id)
	if ev == "COMMODITY_PRICE_UPDATED" and quote.state ~= "sent" then
		quote.total, quote.state = total, "priced"
		refreshQuote()
	elseif ev == "COMMODITY_PURCHASE_SUCCEEDED" and quote.state == "sent" then
		say(("Bought %s x%d for %s; it comes by mail."):format(name, quote.n, money(quote.total)))
		quote = nil
	elseif ev == "AUCTION_HOUSE_CLOSED" or ev == "COMMODITY_PRICE_UNAVAILABLE" and quote.state ~= "sent"
		or ev == "COMMODITY_PURCHASE_FAILED" and quote.state == "sent" then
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

-- The line becomes `new`, in the box too, then shows what the box holds: chat takes
-- a channel or command out of it as it is set ("/g hi" becomes "hi" to the guild), a
-- number box refuses letters.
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
		target:SetText(text) -- a box the player chose, on their press
		wrote = target
		KB.Wrote(target)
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
	closeFlyouts()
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
-- an entry that makes the line whole (a phrase, an emote, a command taking nothing after it) closes the keyboard once in:
-- the next cross is the chat's send (ChatSend.lua), which the catcher would otherwise take
local function picked(entry, replaces)
	if entry.prefix then
		local line = text:sub(1, #text - replaces):gsub("^%s+", "")
		if #entry.prefix + #line > limit() then
			say("That would make the line too long.")
			return
		end
		closeFlyouts()
		local gap = (line == "" or entry.prefix:sub(-1) == " ") and "" or " "
		edit(entry.prefix .. gap .. line)
	else
		insert(entry.put, replaces)
	end
	if entry.whole then close() end
end


local function pageCount() return math.max(1, math.ceil(#paged.list / KB.PAGE)) end
local function showPage()
	local first, page = (paged.page - 1) * KB.PAGE, frame.page
	for i, slot in ipairs(KB.SLOTS) do
		local b, entry = page.buttons[slot], paged.list[first + i]
		b.entry = entry
		if entry then
			b:SetText(entry.label)
			b:SetEnabled(not entry.off)
			b:SetLit(false) -- paints it, dim while off
			b:Show()
		else
			b:Hide()
		end
	end
	local n = pageCount()
	page.title:SetText(n > 1 and ("%s  %d / %d"):format(paged.kind, paged.page, n) or paged.kind)
	for _, g in ipairs(page.turn) do g:SetAlpha(n > 1 and 1 or 0.35) end
end

-- a pad button while a page is open: L1 and R1 turn it, the rest pick what is on them
local function pageKey(key)
	if key == "PADLSHOULDER" or key == "PADRSHOULDER" then
		paged.page = (paged.page + (key == "PADRSHOULDER" and 1 or -1) - 1) % pageCount() + 1
		showPage()
		return
	end
	local b = frame.page.buttons[key]
	local entry = b and b:IsShown() and b.entry
	if entry and not entry.off then
		KB.Picked(paged.kind, entry)
		picked(entry, 0)
	end
end

local function shortcut(kind)
	hideLayers()
	if CHAT_ONLY[kind] and target ~= chatBox() then
		say(kind .. " are for the chat box.")
		return
	end
	local list, why = KB.Entries(kind)
	if not list then
		say(why)
		return
	end
	closeFlyouts()
	if KB.PAGED[kind] then
		paged = { kind = kind, list = list, page = 1 }
		showPage()
		frame.page:Show()
	else
		-- the word already being written is the search's start
		found = { kind = kind, list = list, from = #text - #text:match("[%w']*$") }
		restack()
		refreshFound()
	end
end

local function pickFound(i)
	local entry = found.shown[i]
	if not entry then return end
	KB.Picked(found.kind, entry)
	picked(entry, #found.typed)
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

local function step(dir) move(dir) end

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

-- The pad buttons the keyboard answers; every other one (a paddle's auto run, a rail
-- button's mount: the player's own bindings, overrides included) goes on to the game,
-- out of a fight. Whether the catcher may let a press through is set per press, which
-- is not to be tried in a fight untested: there every button stays caught (2026-12-01).
local USED = { PAD1 = true, PAD2 = true, PAD3 = true, PAD4 = true, PADDUP = true, PADDDOWN = true,
	PADDLEFT = true, PADDRIGHT = true, PADLSHOULDER = true, PADRSHOULDER = true, PADLTRIGGER = true,
	PADRTRIGGER = true, PADLSTICK = true, PADRSTICK = true }
local function passOn(key)
	local bound = boundButtons()
	local pass = not USED[key] and not (bound and tContains(bound, key))
	if not InCombatLockdown() then catcher:SetPropagateKeyboardInput(pass) end
	return pass
end

local function startCatching()
	catcher:SetScript("OnGamePadButtonDown", function(_, key)
		if passOn(key) then return end
		local bound = boundButtons()
		if bound and tContains(bound, key) then return end -- the key's own press, read from the pad
		local shown
		for trigger, l in pairs(layers) do
			if l:IsShown() then shown = trigger end
		end
		if LAYERS[key] then
			if not own then
				if paged then closeFlyouts() end
				hideLayers()
				layers[key]:Show()
			end
		elseif shown then
			for _, s in ipairs(LAYERS[shown]) do
				if s[1] == key then shortcut(s[2]) end
			end
		elseif paged then
			pageKey(key)
		elseif found and tIndexOf(SUGGEST, key) then
			-- a shoulder: the diamond's entries take the face buttons while it is held
			column, columnUsed = tIndexOf(SUGGEST, key), false
			paintRows()
		elseif column and tIndexOf(KB.SLOTS, key) and tIndexOf(KB.SLOTS, key) <= RESULT_ROWS then
			columnUsed = true
			pickFound(tIndexOf(KB.SLOTS, key))
		elseif key == "PAD1" then
			grid[row][col]:Click()
		elseif key == "PAD2" then
			if found then closeFlyouts() else close() end
		elseif tIndexOf(SUGGEST, key) then
			take(tIndexOf(SUGGEST, key))
		elseif MOVES[key] then
			step(MOVES[key])
			held, nextAt = key, GetTime() + REPEAT_FIRST
		elseif hotkeyed[key] then
			hotkeyed[key]:Click()
			if key == HOTKEYS.Delete then held, nextAt = key, GetTime() + CLEAR_AFTER end
		end
	end)
	catcher:SetScript("OnGamePadButtonUp", function(_, key)
		if passOn(key) then return end
		if key == held then held = nil end
		if layers[key] then layers[key]:Hide() end
		if column and key == SUGGEST[column] then
			local i, used = column, columnUsed
			column = nil
			if found then paintRows() end
			if not used then take(i) end
		end
	end)
	catcher:SetPropagateKeyboardInput(false)
	catcher:EnableGamePadButton(true)
end
catcher:SetScript("OnUpdate", function()
	if not held or GetTime() < nextAt then return end
	if held == HOTKEYS.Delete then
		held = nil
		edit("")
	else
		step(MOVES[held])
		nextAt = GetTime() + REPEAT_NEXT
	end
end)

-- One panel, its rows stacked between the rim and rules running into it (KB.Rule): the
-- auction words over the suggestions, the letters in their well, the band of wide
-- keys, then the triggers' prompt. `shown` the rows open() wants, top to bottom; the
-- panel's height is theirs.
function stack(shown)
	for _, s in ipairs({ frame.words, frame.suggest, frame.results, frame.board, frame.band, frame.hint }) do s:Hide() end
	for _, rule in ipairs(frame.rules) do rule:Hide() end
	local y = -RIM
	for i, s in ipairs(shown) do
		s:ClearAllPoints()
		s:SetPoint("TOPLEFT", RIM, y)
		s:SetPoint("TOPRIGHT", -RIM, y)
		s:Show()
		if i > 1 then
			-- the rule on the seam, rim to rim
			local rule = frame.rules[i - 1]
			rule:ClearAllPoints()
			rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, y + KB.RULE / 2)
			rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, y + KB.RULE / 2)
			rule:Show()
		end
		y = y - s:GetHeight()
	end
	frame:SetHeight(-y + RIM)
end

-- the rows open() chose (frame.base), a search's list under the suggestions while one is open
function restack()
	if not frame.base then return end
	local rows = {}
	for _, s in ipairs(frame.base) do
		rows[#rows + 1] = s
		if s == frame.suggest and found then rows[#rows + 1] = frame.results end
	end
	stack(rows)
end

-- Words in a row after pad buttons' pictures (KB.Glyph, GLYPH tall): `side` where in
-- the row (LEFT or RIGHT, `x` in from that edge, the pictures on the outside; or
-- CENTER, pictures and words centred together). Returns the words; .glyphs the pictures.
local GLYPH = 26
local function glyphLine(row, keys, object, colour, side, x)
	local text = row:CreateFontString(nil, "OVERLAY", object)
	text:SetTextColor(unpack(colour))
	text:SetWordWrap(false)
	text:SetJustifyH(side == "RIGHT" and "RIGHT" or "LEFT")
	local pics = {}
	for i, key in ipairs(keys) do pics[i] = KB.Glyph(row, key, GLYPH) end
	text.glyphs = pics
	if side == "RIGHT" then
		-- right to left: the pictures from the edge, then the words
		for i = #pics, 1, -1 do
			if i == #pics then pics[i]:SetPoint("RIGHT", row, "RIGHT", -x, 0)
			else pics[i]:SetPoint("RIGHT", pics[i + 1], "LEFT", -2, 0) end
		end
		text:SetPoint("RIGHT", pics[1], "LEFT", -6, 0)
		return text
	end
	if side == "LEFT" then
		pics[1]:SetPoint("LEFT", row, "LEFT", x, 0)
	else
		-- the words' middle half the pictures' width right of the row's
		local w = 6 + 2 * (#pics - 1)
		for _, p in ipairs(pics) do w = w + p:GetWidth() end
		text:SetPoint("CENTER", row, "CENTER", w / 2, 0)
		pics[#pics]:SetPoint("RIGHT", text, "LEFT", -6, 0)
		for i = #pics - 1, 1, -1 do pics[i]:SetPoint("RIGHT", pics[i + 1], "LEFT", -2, 0) end
		return text
	end
	for i = 2, #pics do pics[i]:SetPoint("LEFT", pics[i - 1], "RIGHT", 2, 0) end
	text:SetPoint("LEFT", pics[#pics], "RIGHT", 6, 0)
	return text
end

local function build()
	frame = CreateFrame("Frame", "SimpleControllerKeyboardFrame", UIParent)
	-- SIDE from the rim to a key, PAD from a rule (or the rim) to a key above or below:
	-- the gutters round the keys, GUTTER between them
	local SIDE, PAD = 10, 10
	local width = 2 * (RIM + SIDE) + 10 * KEY_W + 9 * GUTTER
	frame:SetWidth(width)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetClampedToScreen(true)
	frame:Hide()
	KB.Dialog(frame)
	local function section(h)
		local s = CreateFrame("Frame", nil, frame)
		s:SetHeight(h)
		return s
	end
	frame.rules = {}
	for i = 1, 4 do
		local rule = CreateFrame("Frame", nil, frame)
		rule:SetHeight(KB.RULE)
		rule:SetFrameLevel(frame:GetFrameLevel() + 5)
		KB.Rule(rule)
		frame.rules[i] = rule
	end
	-- the auction boxes' words: the boxes the keyboard never writes into
	local words = section(WORDS_H)
	words.text = words:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	words.text:SetJustifyH("LEFT")
	words.text:SetWordWrap(false)
	words.text:SetPoint("LEFT", SIDE + 4, 0)
	words.text:SetPoint("RIGHT", -SIDE - 4, 0)
	frame.words = words
	-- the suggestions, the best on the left by L1, the next on the right by R1; the
	-- row stays while there are none, the bumpers' pictures dim
	local suggest = section(ROW_H)
	frame.suggest = suggest
	for i = 1, #SUGGEST do
		local label = glyphLine(suggest, { SUGGEST[i] }, "GameFontHighlightLarge", KB.HEAD, i == 1 and "LEFT" or "RIGHT", SIDE)
		label:SetWidth(width / 2 - RIM - SIDE - GLYPH - 16)
		suggestions[i] = label
	end
	-- a search's list: its heading (what it is, the words narrowing it, how to get in and
	-- out), then a row each, on the panel's stone
	local results = section(HEAD_H + 3 * RESULT_PITCH + PAD - (RESULT_PITCH - RESULT_ROW))
	frame.results = results
	local head = CreateFrame("Frame", nil, results)
	head:SetPoint("TOPLEFT")
	head:SetPoint("TOPRIGHT")
	head:SetHeight(HEAD_H)
	results.title = head:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
	results.title:SetTextColor(unpack(KB.HEAD))
	results.title:SetPoint("LEFT", SIDE + 4, 0)
	local closeWord = glyphLine(head, { "PAD2" }, "GameFontHighlightMedium", KB.BRONZE, "RIGHT", SIDE)
	closeWord:SetText("Close")
	local chooseWord = glyphLine(head, SUGGEST, "GameFontHighlightMedium", KB.BRONZE, "RIGHT",
		SIDE + GLYPH + 6 + closeWord:GetStringWidth() + 18)
	chooseWord:SetText("Hold to choose")
	results.more = head:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	results.more:SetPoint("LEFT", results.title, "RIGHT", 12, 0)
	results.rows = {}
	-- the best four where their face buttons sit on the pad (KB.SLOTS: cross the best, at
	-- the foot): square and circle side by side, triangle over, cross under; each with its
	-- button's picture, then its icon and words
	local colW = (width - 2 * (RIM + SIDE) - GUTTER) / 2
	local SPOTS = { { 0, 2 }, { 1, 1 }, { -1, 1 }, { 0, 0 } } -- x: half-columns from the middle; y: row
	for i = 1, RESULT_ROWS do
		local spot = SPOTS[i]
		local b = KB.Button(results, WIDE_SIZE)
		b:SetSize(colW, RESULT_ROW)
		b:SetPoint("TOP", results, "TOP", spot[1] * (colW + GUTTER) / 2, -HEAD_H - spot[2] * RESULT_PITCH)
		b.glyph = KB.Glyph(b, KB.SLOTS[i], RESULT_ROW - 6)
		b.glyph:SetPoint("LEFT", 4, 0)
		b.glyph:Hide()
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetSize(RESULT_ROW - 8, RESULT_ROW - 8)
		b.icon:SetPoint("LEFT", RESULT_ROW, 0)
		local word = b:GetFontString()
		word:ClearAllPoints()
		word:SetPoint("LEFT", 2 * RESULT_ROW + 2, 0)
		word:SetWidth(colW - 2 * RESULT_ROW - 10)
		word:SetJustifyH("LEFT")
		word:SetWordWrap(false)
		results.rows[i] = b
	end
	-- the letters, on a well of the light stone between two rules; while a trigger is
	-- held its shortcuts take their place
	local board = section(2 * PAD + #ROWS * KEY_H + (#ROWS - 1) * GUTTER)
	frame.board = board
	local well = board:CreateTexture(nil, "BACKGROUND", nil, -7)
	KB.Stone(well, "light")
	well:SetAllPoints()
	local keys = CreateFrame("Frame", nil, board)
	keys:SetAllPoints()
	-- the wide keys, their own band on the panel's stone under the well, each two
	-- letters wide
	local band = section(2 * PAD + KEY_H)
	frame.band = band

	local function key(parent, label, x, y, w, size, onClick)
		local b = KB.Button(parent, size)
		b:SetSize(w, KEY_H)
		b:SetText(label)
		b:SetPoint("TOPLEFT", x, y)
		b:SetScript("OnClick", onClick)
		return b
	end

	for r, chars in ipairs(ROWS) do
		grid[r] = {}
		for i = 1, #chars do
			local c = chars:sub(i, i)
			local b = key(keys, c, SIDE + (i - 1) * PITCH_X, -PAD - (r - 1) * PITCH_Y, KEY_W, LETTER_SIZE,
				function(self) press(face(self)) end)
			b.char, b.symbol = c, SYMBOLS[r]:sub(i, i)
			letters[#letters + 1] = b
			grid[r][i] = b
		end
	end
	local bottom = {}
	grid[#ROWS + 1] = bottom
	local function wide(label, first, cells, onClick)
		local pad = HOTKEYS[label]
		local b = key(band, label, SIDE + PITCH_X * (first - 1), -PAD, PITCH_X * cells - GUTTER, WIDE_SIZE, onClick)
		if pad then
			b:SetGlyph(pad, KEY_GLYPH)
			hotkeyed[pad] = b
		end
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
	-- the foot: what the triggers do
	local hint = section(ROW_H)
	glyphLine(hint, { "PADLTRIGGER", "PADRTRIGGER" }, "GameFontHighlightMedium", KB.BRONZE, "CENTER"):SetText("Shortcuts")
	frame.hint = hint
	-- while a trigger is held, its shortcuts in the letters' place, laid out as the pad
	-- is: the d-pad's diamond on the left, the face buttons' on the right
	local cellW, apart = 130, 24
	local half = cellW + GUTTER / 2 + apart / 2
	local side = cellW / 2 + GUTTER / 2
	local SPOT = { PADDLEFT = { -half - side, 0 }, PADDUP = { -half, 1 }, PADDRIGHT = { -half + side, 0 },
		PADDDOWN = { -half, -1 }, PAD3 = { half - side, 0 }, PAD4 = { half, 1 }, PAD2 = { half + side, 0 },
		PAD1 = { half, -1 } }
	for trigger, shortcuts in pairs(LAYERS) do
		local layer = CreateFrame("Frame", nil, board)
		layer:SetAllPoints()
		layer:Hide()
		layer:SetScript("OnShow", function() keys:Hide() end)
		layer:SetScript("OnHide", function() keys:Show() end)
		for _, s in ipairs(shortcuts) do
			local b = KB.Button(layer, WIDE_SIZE)
			b:SetSize(cellW, KEY_H)
			b:SetText(s[2])
			b:SetGlyph(s[1], KEY_GLYPH)
			local spot = SPOT[s[1]]
			b:SetPoint("CENTER", layer, "CENTER", spot[1], spot[2] * PITCH_Y)
		end
		layers[trigger] = layer
	end
	-- a shortcut's page, in the keys' place as the triggers' shortcuts are: its name, L1
	-- and R1 either side to turn it, its eight on the two diamonds under
	local DROP = 12
	local page = CreateFrame("Frame", nil, board)
	page:SetAllPoints()
	page:Hide()
	page:SetScript("OnShow", function() keys:Hide() end)
	page:SetScript("OnHide", function() keys:Show() end)
	page.title = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightMedium")
	page.title:SetTextColor(unpack(KB.HEAD))
	page.title:SetPoint("TOP", 0, -14)
	page.turn = { KB.Glyph(page, "PADLSHOULDER", GLYPH), KB.Glyph(page, "PADRSHOULDER", GLYPH) }
	page.turn[1]:SetPoint("RIGHT", page.title, "LEFT", -10, 0)
	page.turn[2]:SetPoint("LEFT", page.title, "RIGHT", 10, 0)
	page.buttons = {}
	for _, slot in ipairs(KB.SLOTS) do
		local b = KB.Button(page, WIDE_SIZE)
		b:SetSize(cellW, KEY_H)
		b:SetGlyph(slot, KEY_GLYPH)
		b:GetFontString():SetWidth(cellW - KEY_GLYPH - 20)
		b:GetFontString():SetWordWrap(false)
		local spot = SPOT[slot]
		b:SetPoint("CENTER", page, "CENTER", spot[1], spot[2] * PITCH_Y - DROP)
		page.buttons[slot] = b
	end
	frame.page = page
end

-- A bag search can be the first use of the keyboard, mid-fight.
SimpleController.AfterCombat(function()
	build()
	startCatching()
end)

local function forbidden(obj)
	return obj ~= nil and obj.IsForbidden and obj:IsForbidden() == true
end

-- `said`: words already in the line, with the highlight on Done (Search)
local function open(box, said)
	if forbidden(box) then
		say(("%s (forbidden)"):format(REFUSED))
		return
	end
	-- a protected box (or one inside a protected frame), or one not known safe
	-- (Boxes.lua): our text in it runs its code as ours. The auction boxes the
	-- keyboard does the job of are never written to.
	if not ownOf(box) and not SimpleControllerKeyboard.Writable(box) then
		local why = box:IsProtected() and "protected" or KB.Unsafe(box) and "measured unsafe" or "not on the safe list"
		say(("%s (%s: %s)"):format(REFUSED, KB.PathOf(box), why))
		return
	end
	if not frame then
		say("The keyboard is ready after this fight: the UI loaded during it.")
		return
	end
	closeFlyouts()
	target, shifted, symbols = box, false, false
	letGo()
	own = ownOf(box)
	text = said or (own == "search" and "") or box:GetText() or ""
	doneLabel(own == "search" and "Search" or own == "buy" and "Price" or "Done")
	if said then row, col = #ROWS + 1, 9 else row, col = 3, 5 end
	light()
	draw()
	-- the auction boxes' words in the panel's top row (the buy box's, a number, has no
	-- suggestions); the triggers' shortcuts, and their prompt, are not for them
	frame.base = own == "search" and { frame.words, frame.suggest, frame.board, frame.band }
		or own == "buy" and { frame.words, frame.board, frame.band }
		or { frame.suggest, frame.board, frame.band, frame.hint }
	restack()
	-- by the box, never over it: under it, or over it where there is no room under
	-- (chat, at the screen's foot); the screen's edges keep it on
	local scale = box:GetEffectiveScale() / frame:GetEffectiveScale()
	local below = (box:GetBottom() or 0) * scale
	frame:ClearAllPoints()
	if below >= frame:GetHeight() + GAP then
		frame:SetPoint("TOP", box, "BOTTOM", 0, -GAP)
	else
		frame:SetPoint("BOTTOM", box, "TOP", 0, GAP)
	end
	frame:Show()
	catcher:Show()
end

-- the text box the keyboard would serve now
local function focusedBox()
	local box = GetCurrentKeyBoardFocus()
	if box and not forbidden(box) and box.IsObjectType and box:IsObjectType("EditBox") and box:IsVisible() then
		return box
	end
end

-- Other addons may open it too:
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
		return not forbidden(box) and not box:IsProtected() and not KB.Unsafe(box) and (KB.Testing() or KB.Safe(box))
	end,
	REFUSED = REFUSED,
	Search = function(words) open(auctionBox(), words) end,
	-- links seen in chat, newest first, through reloads (ChatLinks.lua): link, data,
	-- kind ("item", "trade"...), label ("[Name]"), from, where, at
	Links = KB.ChatLinks,
	-- who can be named now (People.lua), group first: name, from, also (other names they go by)
	People = function() return KB.People() end,
	SetBuyer = function(owner)
		house:UnregisterAllEvents()
		buyer = owner
		return refreshQuote
	end,
	-- fn(box) told each time the keyboard closes, with the box it served: a box of another addon's,
	-- focused by its owner, lets go of the focus then (a focused box keeps the pad's buttons)
	OnClosed = function(fn) closedWatchers[#closedWatchers + 1] = fn end,
}

-- With no box focused, the keyboard's key opens chat (Blizzard's Open Chat, a
-- non-priority override; the chat box then opens the keyboard), but only in play: while
-- the controller's cursor is out (a menu, group targeting) the key is the keyboard's
-- alone. The override follows the cursor out of a fight only (SetOverrideBinding is
-- refused in one); a fight keeps what it was as the fight began. Never a protected
-- child of SmartNavigation: that made the cursor protected, and its own SetPoint to a
-- button was then refused ("Cannot anchor protected frames to regions", 2026-11-29).
-- SmartNavigation becomes forbidden while anchored to a forbidden button
-- (e.g. TradeFrame's money input), so IsShown() throws; its Lua state still
-- tells whether it is active.
local function navShown()
	if not SmartNavigation then return false end
	if forbidden(SmartNavigation) then
		return SmartNavigation.activeInfo ~= nil or SmartNavigation.bindingActive == true
	end
	return SmartNavigation:IsShown()
end

local chatOwner, chatKey = CreateFrame("Frame"), nil
chatOwner:SetScript("OnUpdate", function()
	if InCombatLockdown() then return end
	local key = not navShown() and GetBindingKey("SIMPLECONTROLLER_KEYBOARD") or nil
	if key == chatKey then return end
	ClearOverrideBindings(chatOwner)
	if key then SetOverrideBinding(chatOwner, false, key, "OPENCHAT") end
	chatKey = key
end)

-- the text box the controller's cursor is on, unfocused: the key focuses it
local function cursorBox()
	if focusedBox() or not navShown() then return end
	local b = SmartNavigation:GetCurrentButton()
	if b and not forbidden(b) and b.IsObjectType and b:IsObjectType("EditBox") and b:IsVisible() then return b end
end

local wasDown = false
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	local box = focusedBox()
	if target and box ~= target then close() end -- the box went: the pad must not stay taken
	local under = cursorBox()
	if not (box or under or wasDown) then return end
	local bound, isDown = boundButtons(), false
	if bound then
		local down = padDown()
		isDown = true
		for _, button in ipairs(bound) do isDown = isDown and down[button] == true end
	end
	if isDown and not wasDown then
		if under then
			if not SimpleControllerKeyboard.Writable(under) then
				say(("%s (%s)"):format(REFUSED, KB.PathOf(under)))
			else
				under:SetFocus() -- the box the player's cursor is on, no box focused, on their press
				open(under)
			end
		else
			SimpleControllerKeyboard.Toggle()
		end
	end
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
