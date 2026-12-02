-- The keyboard's shortcuts (R2 held, then a d-pad or face button): each opens a flyout
-- beside the keyboard holding everything of its kind at once (no paging): Chat (links
-- seen in chat, newest first, with who posted them), Items (what is worn, then the
-- bags), Quests (the quest log), Professions, Names (People.lua), Phrases (Phrases.lua),
-- Channel (where the chat line goes) and Commands. The word being written narrows it,
-- and what is picked most comes first. The d-pad moves over it, cross puts it in the
-- line, circle closes it; the keyboard stays open either way.
--
-- A link is text with escape codes; written into the chat box it is sent as a link
-- (measured 2026-11-27). A profession's link is built from the character, the
-- profession's spell and its skill line, as Blizzard's own reads
-- (trade:<guid>:<spell>:<line>): C_TradeSkillUI.GetTradeSkillListLink gives one only
-- with the profession's window open. Built, it opened the recipe list (2026-11-27).
local _, KB = ...

local CELL, ROW_W, ROW_H, COLS_ICON, COLS_TEXT = 40, 230, 30, 10, 2

local panel, title, cells, grid, row, col, lit, pick = nil, nil, {}, {}, 1, 1, nil, nil

local function items()
	local list, seen = {}, {}
	local function add(link, icon, quality, rowStart)
		if not link or seen[link] then return end
		seen[link] = true
		list[#list + 1] = { put = link, icon = icon, quality = quality, newRow = rowStart }
	end
	for slot = 1, 19 do
		add(GetInventoryItemLink("player", slot), GetInventoryItemTexture("player", slot), GetInventoryItemQuality("player", slot))
	end
	local first = true
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.hyperlink and not seen[info.hyperlink] then
				add(info.hyperlink, info.iconFileID, info.quality, first)
				first = false
			end
		end
	end
	return list
end

local function quests()
	local list = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader and not info.isHidden then
			local link = GetQuestLink(info.questID)
			if link then list[#list + 1] = { put = link, name = info.title } end
		end
	end
	return list
end

local function professions()
	local list, guid = {}, UnitGUID("player")
	for _, index in pairs({ GetProfessions() }) do
		local name, icon, _, _, _, offset, line = GetProfessionInfo(index)
		local spell = C_SpellBook.GetSpellBookItemInfo(offset + 1, Enum.SpellBookSpellBank.Player)
		if spell and spell.spellID and line then
			list[#list + 1] = {
				put = ("|cffffd000|Htrade:%s:%d:%d|h[%s]|h|r"):format(guid, spell.spellID, line, name),
				name = name, icon = icon,
			}
		end
	end
	return list
end

local function chat()
	local list = {}
	for _, e in ipairs(KB.ChatLinks()) do
		list[#list + 1] = { put = e.link, name = ("%s  %s"):format(e.label, (e.from:match("^[^%-]+") or e.from)) }
	end
	return list
end

local function names()
	local list = {}
	for _, p in ipairs(KB.People()) do
		list[#list + 1] = { put = p.name, name = ("%s  |cff9d9d9d%s|r"):format(p.name, p.from), match = p.name }
	end
	return list
end

local function phrases()
	local list = {}
	for _, text in ipairs(KB.Phrases()) do list[#list + 1] = { put = text, name = text } end
	return list
end

-- where the line goes: what the chat box can send to now; a pick puts its command at
-- the line's start, which the chat box takes out as it switches (Keyboard.lua's edit)
local function channels()
	local list = {}
	local function add(name, prefix) list[#list + 1] = { put = prefix, prefix = prefix, name = name } end
	add("Say", "/s ")
	add("Yell", "/y ")
	if IsInGroup(LE_PARTY_CATEGORY_HOME) then add("Party", "/p ") end
	if IsInRaid(LE_PARTY_CATEGORY_HOME) then add("Raid", "/raid ") end
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then add("Instance", "/i ") end
	if IsInGuild() then add("Guild", "/g ") end
	for i = 1, Constants.ChatFrameConstants.MaxChatChannels do
		local id, name = GetChannelName(i)
		if id and id > 0 and name then add(("%d. %s"):format(id, (name:gsub("%s*%-.*$", ""))), ("/%d "):format(id)) end
	end
	if ChatFrameUtil and ChatFrameUtil.GetLastTellTarget and ChatFrameUtil.GetLastTellTarget() then add("Reply", "/r ") end
	for _, p in ipairs(KB.People()) do
		if p.from == "whispers" then add("Whisper " .. p.name, "/w " .. p.name .. " ") end
	end
	return list
end

-- commands a line can start with, the player sending it; none of the game's secure
-- ones (/cast, /target...), which our text in the box must never reach
local COMMANDS = { "/roll", "/who", "/invite", "/afk", "/dnd", "/played", "/wave", "/hello", "/bye", "/thank",
	"/bow", "/cheer", "/laugh", "/dance", "/salute", "/sit" }
local function commands()
	local list = {}
	for _, c in ipairs(COMMANDS) do list[#list + 1] = { put = c .. " ", prefix = c .. " ", name = c } end
	return list
end

local KINDS = { Chat = chat, Items = items, Quests = quests, Professions = professions, Names = names,
	Phrases = phrases, Channel = channels, Commands = commands }
local EMPTY = { Chat = "No links seen in chat yet.", Names = "Nobody: no alt, and nobody online." }

-- the words an entry is found by: its name, else a link's [Name]
local function words(entry)
	return (entry.match or entry.name or entry.put:match("|h%[(.-)%]|h") or entry.put):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end

-- only the entries with a word starting with `typed`
local function narrow(list, typed)
	if typed == "" then return list end
	local low, out = typed:lower(), {}
	for _, entry in ipairs(list) do
		for part in words(entry):gmatch("[^%s%-/%.%[%]]+") do
			if part:lower():sub(1, #low) == low then
				out[#out + 1] = entry
				break
			end
		end
	end
	return out
end

-- what the player picked in each kind, counted through reloads: the most picked first,
-- on a row of their own; the rest in the list's own order
local function picks(kind)
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	local db = SimpleControllerKeyboardDB
	db.picks = db.picks or {}
	db.picks[kind] = db.picks[kind] or {}
	return db.picks[kind]
end
local function favouritesFirst(kind, list)
	local counts, top, rest = picks(kind), {}, {}
	for i, entry in ipairs(list) do
		local n = counts[entry.put]
		if n then top[#top + 1] = { entry = entry, n = n, i = i } else rest[#rest + 1] = entry end
	end
	if #top == 0 then return list end
	table.sort(top, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.i < b.i end)
	local out = {}
	for _, t in ipairs(top) do out[#out + 1] = t.entry end
	for i, entry in ipairs(rest) do
		if i == 1 then entry.newRow = true end
		out[#out + 1] = entry
	end
	return out
end

local function light()
	local cell = grid[row] and grid[row][col]
	if cell == lit then return end
	if lit then lit:SetLit(false) end
	if cell then
		cell:SetLit(true)
		title:SetText(cell.entry.put)
	end
	lit = cell
end

-- an item's square: its icon in Blizzard's item frame, tinted by its quality
local function iconCell()
	local b = CreateFrame("Button", nil, panel)
	b:SetSize(CELL - 4, CELL - 4)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetAllPoints()
	b.border = b:CreateTexture(nil, "OVERLAY")
	b.border:SetTexture([[Interface\Common\WhiteIconFrame]])
	b.border:SetAllPoints()
	b.glow = b:CreateTexture(nil, "HIGHLIGHT")
	b.glow:SetTexture([[Interface\Buttons\ButtonHilight-Square]])
	b.glow:SetBlendMode("ADD")
	b.glow:SetAllPoints()
	function b:SetLit(on) if on then self:LockHighlight() else self:UnlockHighlight() end end
	function b:Fill(entry)
		self.icon:SetTexture(entry.icon)
		local r, g, bl = C_Item.GetItemQualityColor(entry.quality or 1)
		self.border:SetVertexColor(r, g, bl)
	end
	return b
end

local function textCell()
	local b = KB.Button(panel)
	b:SetSize(ROW_W - 8, ROW_H - 6)
	b:GetFontString():SetPoint("LEFT", 10, 0)
	b:GetFontString():SetPoint("RIGHT", -10, 0)
	b:GetFontString():SetWordWrap(false)
	function b:Fill(entry) self:SetText(entry.name) end
	return b
end

local function build()
	panel = CreateFrame("Frame", "SimpleControllerKeyboardLinks", UIParent)
	panel:SetFrameStrata("FULLSCREEN_DIALOG")
	panel:SetClampedToScreen(true)
	panel:Hide()
	KB.Dialog(panel)
	title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOPLEFT", 24, -20)
	title:SetPoint("TOPRIGHT", -24, -20)
	title:SetJustifyH("LEFT")
	title:SetWordWrap(false)
	cells.icon, cells.text = {}, {}
end

local function close()
	if panel then panel:Hide() end
	pick = nil
end

-- `kind` a key of KINDS, by the keyboard `beside`; `onPick(entry, replaces)` on cross;
-- `typed` the word being written: the list narrows to it, and a pick takes its place
function KB.OpenLinks(kind, beside, onPick, typed)
	if not panel then build() end
	typed = typed or ""
	local list = narrow(KINDS[kind](), typed)
	if #list == 0 then
		SimpleController.Say(typed ~= "" and ("Nothing in %s starts with \"%s\"."):format(kind, typed)
			or EMPTY[kind] or ("No %s to link."):format(kind:lower()), "Keyboard")
		return
	end
	list = favouritesFirst(kind, list)
	for _, pool in pairs(cells) do for _, c in ipairs(pool) do c:Hide() end end
	if lit then lit:SetLit(false) end
	lit, grid, row, col, pick = nil, {}, 1, 1, onPick
	local icons = kind == "Items"
	local pool, cols = icons and cells.icon or cells.text, icons and COLS_ICON or COLS_TEXT
	local w, h = icons and CELL or ROW_W, icons and CELL or ROW_H
	local r, c = 1, 0
	for i, entry in ipairs(list) do
		if c == cols or (entry.newRow and c > 0) then r, c = r + 1, 0 end
		c = c + 1
		local cell = pool[i] or (icons and iconCell() or textCell())
		pool[i] = cell
		cell.entry = entry
		cell:Fill(entry)
		cell:ClearAllPoints()
		cell:SetPoint("TOPLEFT", 22 + (c - 1) * w, -44 - (r - 1) * h)
		cell:SetScript("OnClick", function()
			if not pick then return end
			local counts = picks(kind)
			counts[entry.put] = (counts[entry.put] or 0) + 1
			pick(entry, #typed)
		end)
		cell:Show()
		grid[r] = grid[r] or {}
		grid[r][c] = cell
	end
	local wide = 0
	for _, cellsInRow in ipairs(grid) do wide = math.max(wide, #cellsInRow) end
	panel:SetSize(math.max(wide * w, 240) + 44, #grid * h + 64)
	panel:ClearAllPoints()
	-- beside the keyboard, never over it: to its right, else its left
	local right = (UIParent:GetRight() or 0) - (beside:GetRight() or 0)
	if right >= panel:GetWidth() then
		panel:SetPoint("BOTTOMLEFT", beside, "BOTTOMRIGHT", 4, 0)
	else
		panel:SetPoint("BOTTOMRIGHT", beside, "BOTTOMLEFT", -4, 0)
	end
	panel:Show()
	light()
end

function KB.LinksOpen() return panel ~= nil and panel:IsShown() end
KB.CloseLinks = close

-- a pad button while the flyout is open; rows may be short, so a column past a
-- row's end lands on its last cell
function KB.LinksKey(key, step)
	if key == "PAD1" then
		if lit then lit:Click() end
	elseif key == "PAD2" then
		close()
	elseif step then
		row = (row + step[1] - 1) % #grid + 1
		local n = #grid[row]
		col = step[2] ~= 0 and (col + step[2] - 1) % n + 1 or math.min(col, n)
		light()
	end
end
