-- WowCompanion_Agent: the transcript, the player's conversation. Its lines only append; agent
-- code's output goes to the run record, never here (Steps.lua). Its frames, made in fights too,
-- are WC.ChildFrame's (python -I tools/guard.py tools/test_window_frames.py).
-- What this needs from Agent.lua comes
-- through its named functions (WC.Companion.<verb>); what Agent.lua calls here is WC.Transcript.

local K = WC.Kept("Agent/Transcript")

-- The transcript, laid out like a document rather than a chat log: each turn
-- gets a small "Claude 20:45" header, and a reply is rendered from the little
-- markdown it carries. Blank lines are paragraph gaps, "#" lines headings,
-- "- " and "1." lines bullets with a hanging indent, ``` fences code on a
-- dark band, "> " lines a quote beside a thin vine, "---" a vine divider,
-- `code` and **bold** inline colour, ![name](icon:spell:8921) a game icon in
-- the line and [Moonfire](spell:8921) a game link (spell, item, quest) the
-- cursor can stop on; a line that is only ![caption](shot:name:WxH) a picture
-- across the text's width (a screenshot an agent cropped: tools/chatshot.py
-- writes Shots/<name>.tga, padded to powers of two; shown after a reload). A ScrollingMessageFrame
-- cannot do any of that (one font, no hanging indent), so this is a scroll
-- frame of font strings, one per line, stacked top to bottom.
local TURN_GAP, PARA_GAP, LINE_SPACING = 14, 7, 2
local STATUS_GAP, HIT_PAD, DISCLOSURE, BLEED = 10, 4, 16, 2
local QUOTE_IN = 20 -- a quote's text in from the line, its vine in the room
-- The scroll frame is the chat well's transcript rect (Window.lua,
-- docs/ui-layout.md) and the backings fill it edge to edge; the text keeps
-- these margins inside it.
-- the words in from both sides (the right's past the scroll bar's room) on the line the header's
-- title starts on, as a list's words (WC.Style.HEAD_PAD)
local PAD_X, PAD_TOP = WC.Style.HEAD_PAD, 8
-- The chat's words: the game's chat face for the body, as Blizzard's chat, at the window's Body
-- size; its heads ("You 21:10") and notes at the window's Small; a reply's own headings at Title
-- and Body in gold. Fonts of ours copied from the game's, so each keeps its colour and shadow.
local function chatFont(name, from, size)
	local f = K[name] or CreateFont(name)
	K[name] = f
	f:CopyFontObject(from)
	local face, _, flags = f:GetFont()
	f:SetFont(face, size, flags)
	return name
end
local SIZE = WC.Style.SIZE
local BODY_FONT = chatFont("WowCompanionChatBody", ChatFontNormal or GameFontHighlight, SIZE.row)
local NOTE_FONT = chatFont("WowCompanionChatNote", GameFontHighlightSmall, SIZE.caption)
local HEAD_FONT = chatFont("WowCompanionChatHead", GameFontNormalSmall, SIZE.caption)
local H1_FONT = chatFont("WowCompanionChatH1", GameFontNormalLarge, SIZE.title)
local H2_FONT = chatFont("WowCompanionChatH2", GameFontNormal, SIZE.row)

-- Every turn on our own stone (WC.Style.STONE): the replies on the lighter
-- one, the player's on the darker. Owners differ by value, never by hue.
-- Turns parted by the scroll bar's own divider (ScrollBar.lua), which joins its border.
-- owner: whose turn, which picks the stone
local function ownBand(band, owner)
	WC.Style.Stone(band, WC.Style.STONE[owner] and owner or "claude")
end
local function turnBand(content, owner)
	local band = content:CreateTexture(nil, "BACKGROUND", nil, -1)
	ownBand(band, owner)
	return band, WC.ScrollBar.Divider(content)
end

-- A conversation switch empties the transcript and fills it again, so a row's
-- parts are kept when it goes and handed to the next row: frames are never
-- freed, and making them anew at every switch hitched and grew without end.
-- One pool per kind of part, each part reset to what a new one would be.
local function take(pool, make)
	local part = table.remove(pool)
	if part then
		part:Show()
		return part
	end
	return make()
end
local function fontString(t, font, parent)
	local fs = take(parent and parent.strings or t.pool.text, function()
		return (parent or t.paper):CreateFontString(nil, "OVERLAY")
	end)
	fs:SetFontObject(font)
	fs:SetMaxLines(0)
	fs:SetTextColor(_G[font]:GetTextColor())
	return fs
end
local function turnParts(t, owner)
	local band = take(t.pool.turn, function() return t.content:CreateTexture(nil, "BACKGROUND", nil, -1) end)
	ownBand(band, owner)
	return band, take(t.pool.divider, function() return WC.ScrollBar.Divider(t.content) end)
end
local function codeBand(t)
	return take(t.pool.band, function()
		-- the ready check's backing, tiled
		local band = t.paper:CreateTexture(nil, "BACKGROUND")
		band:SetTexture([[Interface\DialogFrame\UI-DialogBox-Background-Dark]], "REPEAT", "REPEAT")
		band:SetHorizTile(true)
		band:SetVertTile(true)
		band:SetAlpha(0.75)
		return band
	end)
end
-- a row leaves the transcript: its parts hidden and kept for the next
local function give(pool, part)
	part:Hide()
	part:ClearAllPoints()
	table.insert(pool, part)
end

local function roll(t, track, distance, limit)
	if t.ledger and t.ledger ~= track then t.ledger:SetPoint("TOPLEFT", 0, 0) end
	t.ledger = track
	if not track then
		t.history:Jump(0)
		return
	end
	local offset = math.min(limit, distance + t.history:Get())
	t.history:Shift(offset-t.history:Get())
	t.history:To(0)
	track:SetPoint("TOPLEFT", 0, -offset)
end

local function closeDrawer(t, live)
	if live.drawer then
		local f = live.drawer
		if t.ledger == f.track then roll(t, nil) end
		for i, fs in ipairs(f.lines) do
			t.motion:Release(fs)
			t.motion:Release(f.times[i])
		end
		t.motion:Release(f.thought)
		f.total, f.shown, f.round, f.full, f.elapsed, f.depth = nil, nil, nil, nil, nil, nil
		f:SetHeight(1)
		f.clip:SetHeight(1)
		f.track:SetHeight(1)
		give(live.line.ink.drawers, f)
		live.drawer = nil
	end
end

local function releaseToggle(live)
	if live.toggle then
		give(live.line.ink.toggles, live.toggle)
		live.toggle, live.line.reserve = nil, nil
	end
end

local function releaseDetails(t, live)
	closeDrawer(t, live)
	releaseToggle(live)
end

local function detachLive(t, live)
	releaseDetails(t, live)
	live.view, live.details, live.line.live, live.line.bounds = nil, nil, nil, nil
end

local function releaseCancel(t, row)
	if row.cancel then
		row.cancel.job = nil
		give(t.pool.cancel, row.cancel)
		row.cancel = nil
	end
end
-- a flowed row's extra lines and its links, given back before it flows again
local function releaseFlow(t, row)
	for _, part in ipairs(row.parts or {}) do
		t.motion:Release(part)
		give(t.pool.text, part)
	end
	for _, b in ipairs(row.links or {}) do b.link = nil give(t.pool.link, b) end
	row.parts, row.links = row.words and {} or nil, row.words and {} or nil
end
local function release(t, row)
	local pool = t.pool
	-- The font string can be reused as soon as the row is released.
	row.released = true
	if row.live then detachLive(t, row.live) end
	if row.part == "body" then
		row.ink:ClearAllPoints()
		row.ink:SetPoint("TOPLEFT")
		row.ink:SetSize(1, 1)
		row.ink:SetClipsChildren(false)
		row.ink:Hide()
	end
	releaseCancel(t, row)
	t.motion:Release(row.fs)
	if row.marker then t.motion:Release(row.marker) end
	releaseFlow(t, row)
	for _, part in ipairs({ { row.fs, row.ink and row.ink.strings or pool.text }, { row.marker, pool.text }, { row.band, pool.band },
		{ row.turn, pool.turn }, { row.divider, pool.divider }, { row.quoteBar, pool.quote },
		{ row.rule, pool.rule }, { row.pic, pool.pic }, { row.picBtn, pool.picBtn } }) do
		if part[1] then
			if part[1] == row.picBtn then part[1].shot = nil end
			give(part[2], part[1])
		end
	end
end

-- a game icon by kind and id, or by the icon's own file id
local function iconOf(kind, id)
	id = tonumber(id)
	if kind == "spell" then return C_Spell.GetSpellTexture(id) end
	if kind == "item" then return WC.ItemIcon(id) end
	if kind == "" then return id end
end
local function iconText(kind, id)
	local icon = iconOf(kind, id)
	return icon and ("|T%s:0|t"):format(icon) or ""
end
-- Arial Narrow (reply) and Friz Quadrata (activity) both lack these
-- marks. Substitute only for display; stream offsets and copies use the source.
local substitutions = {
	["❤"] = "[love]", ["😄"] = ":D", ["😀"] = ":D", ["🙂"] = ":)", ["😊"] = ":)",
	["✓"] = "[ok]", ["✔"] = "[ok]", ["✅"] = "[ok]", ["✗"] = "[failed]", ["❌"] = "[failed]",
	["⚠"] = "[warning]", ["▸"] = ">", ["▾"] = "v", ["\239\184\143"] = "",
}
local function display(text)
	text = text:gsub("[%z\1-\9\11-\31\127]", " ")
	return (text:gsub("[\226-\244][\128-\191]*", substitutions))
end

local function emphasis(text)
	text = text:gsub("%*%*([^*\n]+)%*%*", "|cfff4ecdc%1|r")
	return (text:gsub("`([^`\n]+)`", "|cff9ad5ff%1|r"))
end

local function inline(text)
	text = text:gsub("!%[[^%]]*%]%(icon:(%a+):(%d+)%)", iconText)
	text = text:gsub("!%[[^%]]*%]%(icon:(%d+)%)", function(id) return iconText("", id) end)
	return emphasis(text)
end

-- Game links, [name](kind:id): drawn as the game draws a link in chat (its
-- icon, the name in brackets in its colour), each a button the cursor stops
-- on, its tooltip shown there; an item's opens the item viewer
local LINK = "%[([^%]]+)%]%((%a+):(%d+)%)"
local LINKED = { spell = true, item = true, quest = true }
local function linkColour(kind, id)
	if kind == "spell" then return "71d5ff" end
	if kind == "quest" then return "ffd100" end
	local quality = C_Item.GetItemQualityByID(id)
	if quality then
		local r, g, b = C_Item.GetItemQualityColor(quality)
		if r then return ("%02x%02x%02x"):format(r * 255, g * 255, b * 255) end
	end
	return "ffffff"
end
local function hasLinks(text)
	for _, kind in text:gmatch(LINK) do
		if LINKED[kind] then return true end
	end
end
-- the line as words to flow: plain words, and each link whole
local function words(text)
	local out, at = {}, 1
	local function plain(chunk)
		for word in inline(chunk):gmatch("%S+") do out[#out + 1] = { text = word } end
	end
	while true do
		local s, e, name, kind, id = text:find(LINK, at)
		if not s then break end
		plain(text:sub(at, s - 1))
		if LINKED[kind] then
			id = tonumber(id)
			local icon = kind ~= "quest" and iconText(kind, id) or ""
			out[#out + 1] = { text = ("%s|cff%s[%s]|r"):format(icon ~= "" and icon .. " " or "",
				linkColour(kind, id), name), link = kind .. ":" .. id, kind = kind }
		else
			plain(text:sub(s, e))
		end
		at = e + 1
	end
	plain(text:sub(at))
	return out
end
-- the colour a word leaves open at its end, so a line broken inside **bold**
-- carries it onto the next
local function openColour(open, word)
	for code in word:gmatch("|([cr]%x*)") do
		if code:sub(1, 1) == "c" then open = "|" .. code:sub(1, 9) else open = nil end
	end
	return open
end
-- the links in view, for the window's menu (ConvMenu.lua): the d-pad scrolls
-- the chat, so the cursor never stops on them
local linkButtons = {}
local function chatLink(b)
	local kind, id = b.link:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if kind == "spell" then return C_Spell.GetSpellLink(id) end
	if kind == "item" then return select(2, C_Item.GetItemInfo(id)) end
	if kind == "quest" and GetQuestLink then return GetQuestLink(id) end
end
local function linkMenu(b)
	local list = { { "Link in chat", function()
		local link = chatLink(b)
		if link then WC.Chat.Line(link)
		else WC.Problem("The game has no link for that yet; try again in a moment.") end
	end } }
	if b.kind == "item" then
		list[2] = { "Open in the item viewer", function() WowCompanion_ShowItem(b.link) end,
			off = function() return WC.InCombat() and not (WC.ItemView and WC.ItemView.Ready()) and "Fight" or nil end }
	end
	WC.ConvMenu.Show(list, WC.Companion.window().chatWell)
end
local function linksInView(scroll)
	local top, bottom = scroll:GetTop(), scroll:GetBottom()
	local shown, seen, out = {}, {}, {}
	for _, b in ipairs(linkButtons) do
		if b.link and b:IsVisible() and b:GetTop() <= top and b:GetBottom() >= bottom then shown[#shown + 1] = b end
	end
	table.sort(shown, function(a, b) return a:GetTop() > b:GetTop() end)
	for _, b in ipairs(shown) do
		if not seen[b.link] then
			seen[b.link] = true
			out[#out + 1] = { b.label, function() linkMenu(b) end }
		end
	end
	return out
end
local function shotsOf(t)
	local out, pick = {}, nil
	if not (t and t.rows) then return out, nil end
	local top = t.scroll and t.scroll:GetTop()
	local bottom = t.scroll and t.scroll:GetBottom()
	for _, row in ipairs(t.rows) do
		if row.shot then
			local idx = #out + 1
			out[idx] = row.shot
			if top and bottom and row.pic and row.pic:IsVisible() then
				local pt, pb = row.pic:GetTop(), row.pic:GetBottom()
				if pt and pb and pb <= top and pt >= bottom then pick = idx end
			end
		end
	end
	return out, pick or (#out > 0 and #out or nil)
end
local function picButton(t)
	return take(t.pool.picBtn, function()
		local b = WC.ChildFrame("Button", t.paper, true)
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnEnter", function(self)
			if not self.shot then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
			GameTooltip:SetText("Click to inspect full size")
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		b:SetScript("OnClick", function(self, button)
			if not self.shot then return end
			if button == "RightButton" then return WC.Window.Menu() end
			if WC.ShotView and WC.ShotView.Show then
				local shots = shotsOf(t)
				local at = #shots
				for i, s in ipairs(shots) do
					if s == self.shot then at = i break end
				end
				WC.ShotView.Show(shots, at)
			end
		end)
		WC.MarkIgnored(b)
		return b
	end)
end
local function linkButton(t)
	return take(t.pool.link, function()
		local b = WC.ChildFrame("Button", t.paper, true) -- ignored by the cursor (below)
		linkButtons[#linkButtons + 1] = b
		b:SetScript("OnEnter", function(self)
			if not self.link then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
			GameTooltip:SetHyperlink(self.link)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		-- Right click anywhere in the transcript opens the conversation menu.
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnClick", function(self, button)
			if not self.link then return end
			if button == "RightButton" then return WC.Window.Menu() end
			if self.kind == "item" then WowCompanion_ShowItem(self.link) end
		end)
		WC.MarkIgnored(b)
		return b
	end)
end

local Transcript = {}
Transcript.__index = Transcript

-- A message's state after its header (a cancel leaves a tombstone that says
-- whether it really happened). `grey` dims the
-- message's own lines too
local function markRow(transcript, row, status, grey)
	row.base = row.base or row.fs:GetText()
	row.status = status
	row.fs:SetText(row.base .. (status or ""))
	if grey then
		local found
		for _, r in ipairs(transcript.rows) do
			if r == row then found = true
			elseif found then
				if r.header then break end
				r.fs:SetTextColor(0.45, 0.45, 0.45)
			end
		end
	end
end

-- A small read-only box for copying a message to the OS clipboard (WoW Lua has
-- no clipboard API): pre-selected so Ctrl+C copies and closes it, Esc closes.
if not K.copyFrame then
	local f = CreateFrame("Frame", "WowCompanionCopyFrame", UIParent, "BackdropTemplate")
	f:SetSize(460, 260)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:SetFrameLevel(50)
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = [[Interface\DialogFrame\UI-DialogBox-Background-Dark]],
			edgeFile = [[Interface\DialogFrame\UI-DialogBox-Border]],
			tile = true, tileSize = 32, edgeSize = 24,
			insets = { left = 6, right = 6, top = 6, bottom = 6 },
		})
	end
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", HEAD_FONT)
	title:SetPoint("TOPLEFT", 14, -12)
	title:SetText("Copy message  |cff888888(Ctrl+C to copy, Esc to close)|r")
	local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	closeBtn:SetPoint("TOPRIGHT", -4, -4)
	K.closeBtn = closeBtn
	local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", 14, -34)
	sf:SetPoint("BOTTOMRIGHT", -32, 14)
	local eb = CreateFrame("EditBox", nil, sf)
	eb:SetMultiLine(true)
	eb:SetAutoFocus(false)
	eb:SetFontObject(BODY_FONT)
	eb:SetWidth(408)
	sf:SetScrollChild(eb)
	K.copyFrame, K.copyBox = f, eb
end
local copyFrame, copyBox = K.copyFrame, K.copyBox
local function hideCopy()
	K.copyText = nil
	copyBox:ClearFocus()
	copyFrame:Hide()
end
K.closeBtn:SetScript("OnClick", hideCopy)
copyBox:SetScript("OnEscapePressed", hideCopy)
copyBox:SetScript("OnTextChanged", function(self, userInput)
	if userInput and K.copyText then
		self:SetText(K.copyText)
		self:HighlightText()
	end
end)
copyBox:SetScript("OnKeyDown", function(_, key)
	if IsControlKeyDown() and (key == "C" or key == "X") then C_Timer.After(0, hideCopy) end
end)

local function showCopy(text)
	if not text or text == "" or WC.InCombat() then return end
	K.copyText = text
	local win = WC.Companion and WC.Companion.built and WC.Companion.built()
	if win then
		WC.KeptHook(K, "copyWinHide", win, "OnHide", hideCopy)
	end
	copyFrame:ClearAllPoints()
	if win and win:IsShown() then
		copyFrame:SetPoint("CENTER", win, "CENTER", 0, 0)
	else
		copyFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	copyBox:SetText(text)
	copyFrame:Show()
	copyBox:SetFocus()
	copyBox:HighlightText()
end
WC.Module("TranscriptCopy"):On("COMBAT_CHANGED", function(inCombat)
	if inCombat then hideCopy() end
end)

local function lastMessage(t)
	if not t or not t.rows then return nil end
	for i = #t.rows, 1, -1 do
		local row = t.rows[i]
		if row.raw and #row.raw > 0 then
			return table.concat(row.raw, "\n")
		end
	end
end

-- Collapse an idle ink overlay to the top of content so ScrollFrame:UpdateScrollChildRect
-- never measures stale live/outgoing frame height past the last turn.
local function parkInk(ink)
	if not ink then return end
	ink:ClearAllPoints()
	ink:SetPoint("TOPLEFT")
	ink:SetPoint("TOPRIGHT")
	ink:SetHeight(1)
	ink:SetClipsChildren(false)
	ink:SetAlpha(1)
	if ink.draft then
		ink.draft:ClearAllPoints()
		ink.draft:SetPoint("TOPLEFT")
		ink.draft:SetSize(1, 1)
		ink.draft:SetClipsChildren(false)
		ink.draft:Hide()
	end
end

-- The seam belongs to the last turn. The inlay fills the remaining
-- viewport, including the space revealed as a scrolling page comes to fit.
local HALF_GAP = math.floor(TURN_GAP / 2)
function Transcript:FitContent()
	local extra = self.extra or 0
	local bottom = self.height + extra
	local view = self.scroll:GetHeight() or 0
	local occupied = #self.rows > 0 or extra > 0 or (self.pending or 0) > 0
	local edge = occupied and bottom + HALF_GAP or 0
	-- Size every child of content before Commit calls UpdateScrollChildRect,
	-- otherwise shrinking pages inherit the old child bounding box.
	self.paper:SetHeight(occupied and (self.revealed or self.height + HALF_GAP) or 1)
	if self.live then
		self.ink:SetHeight(self.revealed or self.height + HALF_GAP)
	elseif not (self.outgoing and self.outgoing.line.ink == self.ink) then
		parkInk(self.ink)
	end
	if self.spareInk and not (self.outgoing and self.outgoing.line.ink == self.spareInk) then
		parkInk(self.spareInk)
	end
	if self.jobsGhosts then
		local foot = self.jobsGhosts.foot
		foot:SetShown(extra > 0)
		if extra > 0 then
			local top = self.turnBand and self.height + HALF_GAP or 0
			foot:SetHeight(math.max(1, bottom + HALF_GAP - top))
			foot:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -top)
			foot:SetPoint("TOPRIGHT", self.content, "TOPRIGHT", 0, -top)
		else
			foot:SetHeight(1)
			foot:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, 0)
			foot:SetPoint("TOPRIGHT", self.content, "TOPRIGHT", 0, 0)
		end
	end
	self.scroller:Commit(occupied and edge or bottom)

	self.empty:SetShown(not occupied)
	local gap = view - edge
	local width = (self.scroll:GetWidth() or 0) - WC.ScrollBar.WIDTH
	local close = occupied and width > 0 and gap >= self.seam:GetHeight() / 2
	self.seam:SetShown(close)
	self.shade:SetShown(close)
	if close then
		self.seam:SetPoint("LEFT", self.scroll, "TOPLEFT", 0, -edge)
		self.seam:SetPoint("RIGHT", self.scroll, "TOPRIGHT", 0, -edge)
		self.shade:SetPoint("TOPLEFT", self.scroll, "TOPLEFT", 0, -edge)
		self.shade:SetSize(width, math.min(12, gap))
	end
	local art = self.inlay
	if gap <= 0 or width <= 0 then return art:Hide() end
	-- make_chat_inlay.py draws 960 x 424 in the upper left of a 1024 x 512 texture.
	local visible = math.min(424, gap * 960 / width)
	art:SetSize(width, visible * width / 960)
	art:SetTexCoord(0, 960/1024, (424-visible)/512, 424/512)
	art:Show()
end

-- A job may start before the previous one's ink has faded.
-- Keep each clip with its own pooled children.
local function newInk(content)
	local ink = WC.ChildFrame("Frame", content, true)
	ink:SetPoint("TOPLEFT")
	ink:SetPoint("TOPRIGHT")
	ink:SetHeight(1)
	ink.draft = WC.ChildFrame("Frame", ink, true)
	ink.draft:SetPoint("TOPLEFT")
	ink.draft:SetSize(1, 1)
	ink.draft:Hide()
	ink.strings, ink.draft.strings, ink.drawers, ink.toggles = {}, {}, {}, {}
	return ink
end

local function newTranscript(parent)
	local scroll = CreateFrame("ScrollFrame", nil, parent)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	local t = setmetatable({ scroll = scroll, content = content, rows = {}, height = PAD_TOP,
		pool = { text = {}, band = {}, turn = {}, divider = {}, link = {}, quote = {}, rule = {}, pic = {}, picBtn = {},
			cancel = {} } }, Transcript)
	-- Both text layers share the backing on content. While a reply
	-- commits, the new text ends exactly where the outgoing ink begins.
	t.paper = WC.ChildFrame("Frame", content, true)
	t.paper:SetPoint("TOPLEFT")
	t.paper:SetPoint("TOPRIGHT")
	t.ink = newInk(content)
	t.empty = scroll:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	t.empty:SetPoint("CENTER", scroll, "CENTER", -WC.ScrollBar.WIDTH / 2, 0)
	t.empty:SetTextColor(0.62, 0.59, 0.54)
	t.empty:SetText("No messages yet")
	t.inlay = WC.Style.Unsnapped(scroll:CreateTexture(nil, "BACKGROUND"))
	t.inlay:SetAlpha(0.55)
	t.inlay:SetTexture([[Interface\AddOns\WowCompanion_Agent\Art\Quiet-1]], "CLAMP", "CLAMP")
	t.inlay:SetPoint("BOTTOMLEFT")
	t.inlay:Hide()
	t.seam = WC.ScrollBar.Divider(scroll)
	t.seam:SetFrameLevel(content:GetFrameLevel() + 2)
	t.seam:Hide()
	t.shade = WC.Style.Unsnapped(scroll:CreateTexture(nil, "ARTWORK"))
	t.shade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	t.shade:SetAlpha(0.7)
	t.shade:Hide()
	t.motion = WC.Motion.Group(content, { onCommit = function() t:Paint() end })
	t.progress = t.motion:Track({ curve="carry", value=1 })
	t.history = t.motion:Track({ curve="carry" })
	t.fades = t.motion:Ink()
	t.scroller = t.motion:Scroll(scroll, content)
	scroll:SetScript("OnScrollRangeChanged", function() t.scroller:RangeChanged() end)
	scroll:EnableMouse(true)
	scroll:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" and WC.Mouse() then WC.Window.Menu() end
	end)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = t.scroller:Range()
		local step = IsShiftKeyDown() and range or 48
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * step)))
	end)
	-- wrapping depends on width, so a resize lays everything out again
	scroll:SetScript("OnSizeChanged", function() t:Layout() end)
	scroll:SetScript("OnShow", function()
		if t.holding then return end
		-- Apply the draft accumulated while hidden before measuring the page.
		t.holding = true
		if WC.Jobs then WC.Jobs.Refresh() end
		t.holding = nil
		t:Layout()
	end)
	return t
end

-- the text's width: the turns run the scroll frame's full width, the bar
-- standing over their right end, and the text keeps clear of it
function Transcript:Width()
	local width = self.scroll:GetWidth()
	width = width and width - WC.ScrollBar.ROOM
	return width and width > 60 and width or nil
end

local function revealRow(t, row)
	t.fades:Reveal(row.fs, nil, false, row)
	if row.marker then t.fades:Reveal(row.marker, nil, false, row) end
	for _, part in ipairs(row.parts or {}) do t.fades:Reveal(part, nil, false, row) end
end

-- A single-line status can trade width with its step count without
-- touching any vertical positions or restarting a scroll.
local function fitText(row, width)
	local fs = row.fs
	local room = width - 2 * PAD_X - row.indent
	fs:SetWidth(math.max(1, room - (row.reserve or 0)))
	local height = row.fixed or fs:GetStringHeight()
	local live = row.live
	if live and live.toggle then
		live.toggle:SetSize(room, height + 2 * HIT_PAD)
		live.toggle.label:SetWidth(math.max(1, math.min(room, row.reserve) - DISCLOSURE - 8))
		if live.expanded and live.drawer then
			live.drawer:SetWidth(room)
			live.drawer.track:SetWidth(room)
			height = height + STATUS_GAP + live.drawer.full
		end
	end
	-- The turn already contributes half a gap below its last row.
	if row.part == "line" then height = height + row.gap - HALF_GAP end
	return height
end

-- A turn carries its text, links and controls. Moving it never rewraps it.
local function positionBand(t, row, top)
	row.turnTop = top
	row.turn:SetPoint("TOPLEFT", t.content, "TOPLEFT", 0, -top)
	row.turn:SetPoint("TOPRIGHT", t.content, "TOPRIGHT", 0, -top)
end

-- place one row below the last; returns the new bottom
function Transcript:Place(row, y, width)
	local turnTop = y
	-- A history cut can leave a note at the top of the page.
	if not self.turnBand and not row.turn then row.turn, row.divider = turnParts(self, "claude") end
	y = y + (y > PAD_TOP and row.gap or 0)
	if row.turn then
		local top = self.turnBand and turnTop + HALF_GAP or 0
		row.targetTop = top
		positionBand(self, row, top)
		-- centred on the boundary with the turn above; none above the first
		row.divider:ClearAllPoints()
		row.divider:SetPoint("LEFT", row.turn, "TOPLEFT", 0, 0)
		row.divider:SetPoint("RIGHT", row.turn, "TOPRIGHT", 0, 0)
		self.turnBand, self.turnTop = row.turn, top
	end
	local origin, dy = self.turnBand, y - self.turnTop
	local fs = row.fs
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", origin, "TOPLEFT", PAD_X + row.indent, -dy)
	local height
	if row.words then
		height = self:Flow(row, origin, dy, width - 2 * PAD_X - row.indent)
	else
		height = fitText(row, width)
	end
	if row.rule then
		row.rule:ClearAllPoints()
		row.rule:SetPoint("LEFT", origin, "TOPLEFT", PAD_X, -dy - 8)
		row.rule:SetPoint("RIGHT", origin, "TOPLEFT", width - PAD_X, -dy - 8)
		height = 16
	end
	if row.pic then
		local w = math.min(width - 2 * PAD_X, row.picW)
		height = w * row.picH / row.picW
		row.pic:ClearAllPoints()
		row.pic:SetPoint("TOPLEFT", origin, "TOPLEFT", PAD_X, -dy)
		row.pic:SetSize(w, height)
		if row.picBtn then
			row.picBtn:ClearAllPoints()
			row.picBtn:SetPoint("TOPLEFT", origin, "TOPLEFT", PAD_X, -dy)
			row.picBtn:SetSize(w, height)
		end
	end
	if row.quoteBar then
		-- a quote's first line: its vine starts here and grows with the quote
		row.quoteBar:ClearAllPoints()
		row.quoteBar:SetPoint("TOPLEFT", origin, "TOPLEFT", PAD_X + row.indent - QUOTE_IN + 1, -dy + 1)
		self.quoteBar, self.quoteTop = row.quoteBar, y - 1
	end
	if row.quote and self.quoteBar then
		self.quoteBar:SetHeight(y + height + 2 - self.quoteTop)
	end
	if row.marker then
		row.marker:ClearAllPoints()
		row.marker:SetPoint("TOPRIGHT", fs, "TOPLEFT", -5, 0)
	end
	if row.band then
		row.band:ClearAllPoints()
		row.band:SetPoint("TOPLEFT", origin, "TOPLEFT", PAD_X + row.indent - 6, -dy + 3)
		row.band:SetPoint("TOPRIGHT", origin, "TOPRIGHT", -(PAD_X + WC.ScrollBar.ROOM) + 6, -dy + 3)
		row.band:SetHeight(height + 6)
		height = height + 3
	end
	row.targetY, row.targetBottom = y, y + height
	row.y, row.bottom = row.targetY, row.targetBottom
	if row.part == "body" then
		row.ink:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -y)
		row.ink:SetSize(width, math.max(1, height))
		row.ink:Show()
	end
	if row.enter then
		row.enter = nil
		revealRow(self, row)
	end
	return row.bottom
end

-- A line holding links is broken into lines here, not by the font string, so
-- each link's place is known and its button laid over it: words are measured
-- and packed greedily into width, the first line in the row's own string.
function Transcript:Flow(row, origin, y, width)
	releaseFlow(self, row)
	local fs = row.fs
	local function measure(text) return fs:GetUnboundedStringWidthForText(text) end
	local lines, open = { { text = "", links = {} } }, nil
	for _, word in ipairs(row.words) do
		local line = lines[#lines]
		local joined = line.text == "" and word.text or line.text .. " " .. word.text
		if line.text ~= "" and measure(joined) > width then
			line = { text = open or "", links = {} }
			lines[#lines + 1] = line
			joined = line.text .. word.text
		end
		if word.link then
			local before = line.text == "" and "" or line.text .. " "
			line.links[#line.links + 1] = { word = word, x = measure(before), w = measure(word.text) }
		end
		line.text = joined
		open = openColour(open, word.text)
	end
	fs:SetWidth(width)
	fs:SetText(lines[1].text)
	local lineHeight = fs:GetStringHeight()
	local x0 = PAD_X + row.indent
	for i, line in ipairs(lines) do
		local top = y + (i - 1) * (lineHeight + LINE_SPACING)
		if i > 1 then
			local part = fontString(self, row.font)
			part:SetTextColor(fs:GetTextColor())
			part:SetJustifyH("LEFT")
			part:SetWordWrap(false)
			part:SetPoint("TOPLEFT", origin, "TOPLEFT", x0, -top)
			part:SetWidth(width)
			part:SetText(line.text)
			row.parts[#row.parts + 1] = part
		end
		for _, l in ipairs(line.links) do
			local b = linkButton(self)
			b.link, b.kind, b.label = l.word.link, l.word.kind, l.word.text
			b:SetSize(math.max(l.w, 8), lineHeight + 2)
			b:SetPoint("TOPLEFT", origin, "TOPLEFT", x0 + l.x, -top + 1)
			row.links[#row.links + 1] = b
		end
	end
	return #lines * lineHeight + (#lines - 1) * LINE_SPACING
end

-- Keep the first visible row and its pixel offset across a reflow. A removed
-- work entry leaves its index to the next chronological row.
local function anchor(t)
	local y = t.scroll:GetVerticalScroll()
	if t.scroller:AtEnd() then return { bottom = true } end
	for i, row in ipairs(t.rows) do
		if row.bottom and row.bottom > y then return { row = row, index = i, offset = y - row.y } end
	end
	return { y = y }
end

local function retire(t, old)
	t.outgoing, t.revealed = nil, nil
	t.paper:SetHeight(t.height + HALF_GAP)
	release(t, old.body)
	release(t, old.line)
	local ink = old.line.ink
	parkInk(ink)
	if ink ~= t.ink then t.spareInk = ink end
end

-- Interpolate a single measured edit. The suffix starts at the moving
-- turn boundary, and the headline is the fixed inset above its drawer.
function Transcript:Paint()
	local edit = self.edit
	if self.ledger then
		self.ledger:SetPoint("TOPLEFT", 0, -self.history:Get())
		if self.history:Settled() and self.history:Get() == 0 then self.ledger = nil end
	end
	if not edit then
		if self.scroller:NeedsCommit() then self:FitContent() end
		return
	end
	local p, done = self.progress, self.progress:Settled()
	self.height = p:Blend(edit.start, edit.goal)
	self.extra = p:Blend(edit.extra, edit.pending)
	local boundary = p:Blend(edit.fromEdge, edit.edge)
	edit.boundary = boundary
	local shift = boundary - edit.edge
	local line = edit.row
	if line and line.bounds then
		local depth = p:Blend(edit.depth, edit.targetDepth)
		line.bottom = boundary
		line.bounds(self, line, line.targetY + shift + edit.targetDepth - depth, depth, done)
	end
	for i = edit.tail + 1, #self.rows do
		local row = self.rows[i]
		row.y, row.bottom = row.targetY + shift, row.targetBottom + shift
		if row.turn then positionBand(self, row, row.targetTop + shift) end
	end
	-- Work back from the visible edge. An arriving turn has no backing
	-- or divider until its top enters the document.
	local bottom = self.height + HALF_GAP
	for i = #self.rows, edit.first, -1 do
		local row = self.rows[i]
		if row.turn then
			local height = bottom - row.turnTop
			row.turn:SetShown(height > 0)
			row.divider:SetShown(height > 0 and row.turnTop > 0)
			if height > 0 then
				row.turn:SetHeight(height)
				bottom = row.turnTop
			end
		end
	end
	local old = self.outgoing
	if old then
		self.revealed = p:Blend(edit.reveal, edit.goal)
		local ink = old.line.ink
		ink:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -self.revealed)
		ink:SetPoint("TOPRIGHT", self.content, "TOPRIGHT", 0, -self.revealed)
		ink:SetHeight(math.max(1, self.height + HALF_GAP - self.revealed))
		local y = math.max(edit.body, self.revealed) + old.line.gap
		old.line.fs:SetPoint("TOPLEFT", self.content, "TOPLEFT", PAD_X, -y)
		ink:SetAlpha(p:Blend(edit.alpha, 0))
	end
	if done then
		self.edit = nil
		self.paper:SetClipsChildren(false)
		self.ink:SetClipsChildren(false)
		if old then retire(self, old) end
	end
	self:FitContent()
end

local function commitLayout(t, at, goal, instant, first, tail, top, priorEdge)
	local last, active = t.rows[tail], t.edit
	local edge = last and last.targetBottom or goal
	local live = last and last.live
	local drawer = live and live.drawer
	local depth = drawer and live.expanded and STATUS_GAP + drawer.full or 0
	local priorDepth = drawer and drawer.depth or 0
	local pending = t.pending or 0
	local now = instant and not active or not t.scroll:IsVisible()
	local same = active and active.row == last
	local old = at.outgoing or t.outgoing
	local shift = same and (live or old) and top - active.top or 0
	local progress = t.progress
	if same and active.top == top and active.goal == goal and active.edge == edge
		and active.targetDepth == depth and active.pending == pending then
		active.first, active.tail = math.min(first, active.first), tail
		if now then progress:Jump(1) end
	else
		local start = last and t.height + shift or PAD_TOP
		local edit = { row=last, tail=tail, edge=edge, top=top, start=start, goal=goal,
			first=active and math.min(first, active.first) or first,
			depth=priorDepth, targetDepth=depth, extra=t.extra or 0, pending=pending,
			fromEdge=tail < #t.rows and priorEdge and priorEdge + shift or start }
		if at.outgoing then
			t.outgoing, at.outgoing = old, nil
			old.body.ink:SetShown(old.body.bottom > goal)
			old.body.ink:SetClipsChildren(true)
			edit.body = old.body.bottom
			edit.reveal, edit.alpha = math.min(edit.body, goal), 1
		elseif old then
			edit.body = active.body + shift
			edit.reveal, edit.alpha = t.revealed + shift, old.line.ink:GetAlpha()
		end
		t.edit = edit
		local still = not old and goal == start and depth == priorDepth
			and pending == edit.extra and edit.fromEdge == edge
		progress.duration = (old or depth ~= priorDepth) and .32 or .18
		progress:Restart(goal + pending - start - edit.extra, now or still)
	end
	if at.bottom then
		t.scroller:PinBottom(now)
	else
		local row = at.row
		if row and row.released then row = t.rows[at.index] end
		t.scroller:PinAnchor(function() return row and row.y + at.offset or at.y or goal end)
	end
	if not progress:Settled() then
		t.paper:SetClipsChildren(true)
		t.ink:SetClipsChildren(true)
	end
	t.motion:Flush()
end

local function placeFrom(t, first, width, at, instant)
	local tail = #t.rows
	local active = t.edit
	-- Reflow from the moving turn through any queued turns in the same pass.
	local pivot = t.live and t.live.line or t.outgoing and active.row
	if pivot then
		for i = tail, 1, -1 do
			if t.rows[i] == pivot then
				tail, first = i, math.min(first, i)
				break
			end
		end
	end
	local last = t.rows[tail]
	local priorEdge = active and active.row == last and active.boundary or last and last.bottom
	local prior = t.rows[first - 1]
	local y = prior and prior.targetBottom or PAD_TOP
	t.turnBand = nil
	local start = 1
	for i = first - 1, 1, -1 do
		local row = t.rows[i]
		if row.turn then
			t.turnBand, t.turnTop, start = row.turn, row.targetTop, i
			break
		end
	end
	local top = t.turnTop
	for i = first, #t.rows do
		y = t:Place(t.rows[i], y, width)
		if i == tail then top = t.turnTop end
	end
	if t.outgoing and instant then fitText(t.outgoing.line, width) end
	commitLayout(t, at, y, instant, start, tail, top, priorEdge)
end

-- Hearing a clip edits the same document as typing. It must not settle
-- an unfinished reply to start a second scroll.
function Transcript:SetPending(height)
	if height == (self.pending or 0) then return end
	self.pending = height
	if self.holding then return end
	local first = math.max(1, #self.rows)
	if self.batching then
		self.first = math.min(first, self.first)
		self.batching.pending = true
		return
	end
	local width = self:Width()
	if width then placeFrom(self, first, width, anchor(self)) end
end

function Transcript:Layout(at)
	if self.holding then return end
	if self.batching then self.first = 1 return end
	local width = self:Width()
	if not width then return end
	at = at or anchor(self)
	self.content:SetWidth(self.scroll:GetWidth())
	-- Rewrapping history preserves its position; only new content scrolls in.
	placeFrom(self, 1, width, at, true)
end

-- Rows describe content. The batch measures and moves the whole edit once.
function Transcript:Row(font, text, indent, gap, r, g, b, owner, flow, part)
	local oneLine = part == "head" or part == "line"
	local ink = part == "body" and self.ink.draft or part == "line" and self.ink
	local fs = fontString(self, font, ink)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	fs:SetWordWrap(not oneLine)
	fs:SetNonSpaceWrap(not oneLine)
	fs:SetSpacing(LINE_SPACING)
	if r then fs:SetTextColor(r, g, b) end
	fs:SetText(text)
	local row = { fs = fs, ink = ink, part = part, indent = indent or 0, gap = not owner and self.gap or gap or 0,
		header = owner and true or nil, words = flow, parts = flow and {}, links = flow and {}, font = font }
	if oneLine then
		fs:SetMaxLines(1)
		fs:SetText("Ag")
		row.fixed = fs:GetStringHeight()
		fs:SetText(text)
		if owner then row.reserve = 22 end
	elseif part == "body" then
		row.fixed = 0
	end
	if owner then row.turn, row.divider = turnParts(self, owner) end
	if self.nextPic then
		row.pic, row.picW, row.picH, row.shot, row.picBtn = unpack(self.nextPic)
		self.nextPic = nil
	end
	self.gap = nil
	self.rows[#self.rows + 1] = row
	return row
end

-- a row of markdown text: inline marks drawn, a line with links flowed here
-- (Flow) so its links can be buttons
function Transcript:Text(font, text, indent, gap, r, g, b)
	if not hasLinks(text) then return self:Row(font, inline(text), indent, gap, r, g, b) end
	return self:Row(font, "", indent, gap, r, g, b, nil, words(text))
end

-- one line of a reply or of what you said
function Transcript:Markdown(line, r, g, b)
	if line:match("^%s*```") then
		self.code = not self.code
		self.gap = self.gap or 4
		return
	end
	if self.code then
		local row = self:Row(BODY_FONT, (line:gsub("|", "||")), 14, 0, 0.74, 0.86, 0.74)
		row.band = codeBand(self)
		return
	end
	if line:match("^%s*$") then
		self.gap = PARA_GAP
		self.quoting = nil
		return
	end
	-- a divider: the chat's own vine across the text
	if line:match("^%s*%-%-%-+%s*$") or line:match("^%s*%*%*%*+%s*$") or line:match("^%s*___+%s*$") then
		local row = self:Row(BODY_FONT, "", 0, PARA_GAP)
		row.rule = take(self.pool.rule, function()
			local f = WC.ChildFrame("Frame", self.paper, true)
			f:SetHeight(16)
			WC.Style.VineLine(f, "", false, true, true)
			return f
		end)
		self.gap, self.quoting = PARA_GAP, nil
		return
	end
	-- a picture: a screenshot an agent cropped, at most its own pixels wide
	local caption, name, pw, ph = line:match("^%s*!%[([^%]]*)%]%(shot:([%w_%-]+):(%d+)x(%d+)%)%s*$")
	if name then
		pw, ph = tonumber(pw), tonumber(ph)
		local function pow2(n) local p = 1 while p < n do p = p * 2 end return p end
		local pic = take(self.pool.pic, function() return self.paper:CreateTexture(nil, "ARTWORK") end)
		pic:SetTexture([[Interface\AddOns\WowCompanion_Agent\Shots\]] .. name, "CLAMP", "CLAMP")
		pic:SetTexCoord(0, pw / pow2(pw), 0, ph / pow2(ph))
		local w = pw * WC.Style.Pixel(self.content)
		local shot = { name = name, caption = caption, pw = pw, ph = ph }
		local btn = picButton(self)
		btn.shot = shot
		self.nextPic = { pic, w, w * ph / pw, shot, btn }
		self:Row(BODY_FONT, "", 0, PARA_GAP)
		self.gap = PARA_GAP
		return
	end
	-- a quote: its lines indented beside one thin vine, a little dimmed
	local quoted = line:match("^%s*>%s?(.*)$")
	if quoted then
		if quoted:match("^%s*$") then
			self.gap = PARA_GAP
			return
		end
		local dim = 0.85
		local row = self:Text(BODY_FONT, quoted, QUOTE_IN, self.quoting and 2 or PARA_GAP,
			r and r * dim, g and g * dim, b and b * dim)
		row.quote = true
		if not self.quoting then
			row.quoteBar = take(self.pool.quote, function()
				local f = WC.ChildFrame("Frame", self.paper, true)
				f:SetWidth(16)
				WC.Style.VineLine(f, "Thin", true)
				return f
			end)
		end
		self.quoting = true
		return
	end
	self.quoting = nil
	local hashes, heading = line:match("^(#+)%s+(.+)$")
	if heading then
		self:Row(#hashes == 1 and H1_FONT or H2_FONT, inline(heading), 0,
			PARA_GAP + 2)
		self.gap = 3
		return
	end
	local lead, mark, rest = line:match("^(%s*)([-*])%s+(.+)$")
	if not mark then
		lead, mark, rest = line:match("^(%s*)(%d+[.)])%s+(.+)$")
	end
	if mark then
		local indent = 18 + math.floor(#lead / 2) * 16
		local row = self:Text(BODY_FONT, rest, indent, 3, r, g, b)
		row.marker = fontString(self, BODY_FONT)
		row.marker:SetText((mark == "-" or mark == "*") and "|cffffd100•|r" or ("|cffffd100%s|r"):format(mark))
		return
	end
	self:Text(BODY_FONT, line, 0, 2, r, g, b)
end

local WHO = {
	you = { "You", "|cff9ad5ff", 0.74, 0.84, 0.96 },
	-- a soft warm off-white, not white: near-white on near-black glows
	-- (halation) and tires on a TV
	claude = { "Claude", "|cffffd100", 0.86, 0.83, 0.76 },
}

function Transcript:Add(entry)
	local first = #self.rows + 1
	local who, text = entry.who or "claude", entry.text or ""
	local continued, at, job = entry.continued, entry.at, entry.job
	local voice = WHO[who]
	local edit = not self.batching and not self.holding
	if edit then self:Batch(true) end
	-- Sending starts a fresh follow. Replaying the same entry during
	-- a conversation switch must leave the saved reading anchor alone.
	if who == "you" and not continued and self.batching then
		self.batching.bottom, self.batching.index = true, nil
	end
	if not continued then
		self.code = false
		if voice then
			local stamp = date("%H:%M", at or time())
			local name = entry.engine or voice[1]
			local header = ("%s%s|r  |cff5c6370%s|r"):format(voice[2], name, stamp)
			local row = self:Row(HEAD_FONT, header, 0, TURN_GAP, nil, nil, nil, who)
			-- your own message's header carries its controls (Jobs.lua)
			if who == "you" then row.you, row.job = true, job end
			row.raw = {}
			self.currentTurn = row
			self.gap = 3
		end
	end
	if voice then
		if self.currentTurn and self.currentTurn.raw then
			self.currentTurn.raw[#self.currentTurn.raw + 1] = text
		end
		self:Markdown(display(text), voice[3], voice[4], voice[5])
	else
		-- what a step did ("game") or a PC error about the request ("error"): small notes under the reply
		local row = self:Row(NOTE_FONT, inline(display(text)), 14, continued and 1 or 5,
			who == "error" and 1 or 0.72, who == "error" and 0.47 or 0.74, who == "error" and 0.47 or 0.78)
		row.marker = fontString(self, NOTE_FONT)
		row.marker:SetText(who == "error" and "|cffff7777!|r" or "|cff5c6370›|r")
	end
	-- A saved entry survives a conversation switch. Its frames are pooled.
	for i = first, #self.rows do
		local row = self.rows[i]
		row.entry, row.part = entry, i - first
		if not self.holding and who ~= "you" and not self.batching.unchanged then
			row.enter = true
		end
	end
	if edit then self:Batch(false) end
end

function Transcript:AppendHistory(slot)
	local entries = WowCompanionAgentDB.log or {}
	for i = (self.last or 0) + 1, #entries do
		local entry = entries[i]
		if (entry.slot or "") == slot then self:Add(entry) end
	end
	self.last, self.entry = #entries, entries[#entries]
end

-- The headline divides two regions within the displayed row. Clip the
-- text above it and the step history below it to their available room.
local function activityBounds(t, line, y, depth, settled)
	local live = line.live
	local body, drawer = live.body, live.drawer
	line.y = math.max(y, live.head.bottom + line.gap)
	body.bottom = line.y - line.gap
	line.fs:SetPoint("TOPLEFT", t.content, "TOPLEFT", PAD_X, -line.y)
	body.ink:SetHeight(math.max(1, body.bottom - body.y))
	body.ink:SetClipsChildren(not settled)
	if drawer then
		if not live.expanded and settled then return closeDrawer(t, live) end
		-- Only the aperture changes. The text and its timestamps ride
		-- with the headline, even when the clip is smaller than a line.
		drawer.depth = depth
		local room = depth - STATUS_GAP
		drawer:SetAlpha(math.max(0, math.min(1, (room - 1) / (2 * STATUS_GAP - 1))))
		drawer:SetHeight(math.max(1, room))
		drawer.clip:SetHeight(math.max(1, room - 2 * (STATUS_GAP - BLEED)))
	end
end

function Transcript:AddLive(header, text)
	if self.outgoing and self.outgoing.line.ink == self.ink then
		self.ink, self.spareInk = self.spareInk or newInk(self.content), nil
	end
	local edit = not self.batching and not self.holding
	if edit then self:Batch(true) end
	local head = self:Row(HEAD_FONT, header, 0, TURN_GAP, nil, nil, nil, "claude", nil, "head")
	-- Keep activity below the answer. Expanding it cannot displace the
	-- paragraphs already being read. An empty draft takes no space.
	local body = self:Row(BODY_FONT, "", 0, 0, 0.86, 0.83, 0.76, nil, nil, "body")
	local line = self:Row(NOTE_FONT, text, 0, STATUS_GAP, 0.66, 0.70, 0.76, nil, nil, "line")
	local live = { head = head, line = line, body = body }
	self.live, line.live, line.bounds = live, live, activityBounds
	if edit then self:Batch(false) end
	return live
end

function Transcript:SetCancel(head, job, heard, make)
	if not job then return releaseCancel(self, head) end
	if not head.cancel then
		head.cancel = take(self.pool.cancel, make)
		head.cancel:SetPoint("TOPRIGHT", head.fs, "TOPRIGHT", head.reserve, 2)
	end
	head.cancel.job = job
	head.cancel:SetEnabled(heard)
	head.cancel:Show()
end

local function draftLinks(text)
	return (text:gsub(LINK, function(name, kind, id)
		if not LINKED[kind] then return end
		id = tonumber(id)
		local icon = kind ~= "quest" and iconText(kind, id) or ""
		return ("%s|cff%s[%s]|r"):format(icon ~= "" and icon .. " " or "", linkColour(kind, id), name)
	end))
end

-- Keep completed paragraphs. Only the last line can acquire a closing mark.
local function formatDraft(live, text)
	local start = live.start or 1
	if not live.text or text:sub(1, #live.text) ~= live.text then
		start, live.prefix = 1, ""
	end
	local suffix = text:sub(start)
	local split = suffix:match("^.*()\n")
	local function format(part)
		part = ("\n" .. display(part):gsub("|", "||")):gsub("\n#+ +([^\n]*)", "\n|cffffd100%1|r")
		part = part:gsub("\n[%-%*] +", "\n|cffffd100•|r  ")
		return inline(draftLinks(part:sub(2)))
	end
	if split then
		live.prefix = live.prefix .. format(suffix:sub(1, split))
		suffix = suffix:sub(split + 1)
		start = start + split
	end
	live.text, live.start = text, start
	return live.prefix .. format(suffix)
end

local STEP = {
	"|A:common-icon-forwardarrow:12:12|a  |cfff0e2c9",
	"|A:common-icon-checkmark:12:12|a  |cffc7c9bf",
	"|A:common-icon-redx:12:12|a  |cfff3a79e",
}
local PHASE = {
	[2] = "|cffc6aa7b•|r  |cffc9c1b1",
	[4] = "|cffddbb84•|r  |cffe1d1b6",
	[5] = "|cffacbacc•|r  |cffa2afbd",
	[8] = STEP[3],
}
local function statusText(event, text, tag, phase)
	local color = STEP[event] or PHASE[phase] or "|cffc6aa7b•|r  |cffaebdce"
	return color .. (tag or "") .. display(text):gsub("|", "||") .. "|r"
end

local function note(parent, align)
	local fs = parent:CreateFontString(nil, "OVERLAY", NOTE_FONT)
	fs:SetMaxLines(1)
	fs:SetWordWrap(false)
	fs:SetNonSpaceWrap(false)
	fs:SetJustifyH(align)
	return fs
end

local function detailsButton(t)
	return take(t.ink.toggles, function()
		local b = WC.ChildFrame("Button", t.ink, true)
		WC.MarkIgnored(b)
		b.label = note(b, "RIGHT")
		b.label:SetPoint("RIGHT", -DISCLOSURE, 0)
		b.arrow = b:CreateTexture(nil, "OVERLAY")
		b.arrow:SetSize(12, 12)
		b.arrow:SetPoint("RIGHT")
		b.arrow:SetAtlas("uitools-icon-chevron-right")
		b.arrow:SetVertexColor(unpack(WC.Style.BRONZE))
		WC.Style.Hover(b, nil, nil, 0.23):SetVertexColor(unpack(WC.Style.BRONZE))
		b.label:SetTextColor(0.86, 0.70, 0.45)
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnClick", function(_, button)
			if button == "RightButton" then return WC.Window.Menu() end
			t:ToggleDetails(t.live)
		end)
		return b
	end)
end

local function setDetailsCombat(b, combat)
	WC.Style.Inert(b, combat)
	b:SetEnabled(not combat)
	b:SetAlpha(combat and 0.45 or 1)
end

WC.Module("ActivityDetails"):On("COMBAT_CHANGED", function(combat)
	local window = WC.Companion.built()
	local live = window and window.messages and window.messages.live
	if live and live.toggle then setDetailsCombat(live.toggle, combat) end
end)

-- Same marble and text margins as the reply. Two capped vines separate
-- the ledger from the headline and from the next turn.
local VISIBLE, BUFFER, STEP_GAP = 6, 8, 7
local function drawer(t, pitch)
	return take(t.ink.drawers, function()
		local f = WC.ChildFrame("Frame", t.ink, true)
		for _, edge in ipairs({ "TOP", "BOTTOM" }) do
			local rule = WC.ChildFrame("Frame", f, true)
			rule:SetPoint("LEFT", f, edge .. "LEFT")
			rule:SetPoint("RIGHT", f, edge .. "RIGHT")
			rule:SetHeight(16)
			WC.Style.VineLine(rule, "Thin", false, true, true)
		end
		f.clip = WC.ChildFrame("Frame", f, true)
		f.clip:SetPoint("TOPLEFT", 0, BLEED - STATUS_GAP)
		f.clip:SetPoint("TOPRIGHT", 0, BLEED - STATUS_GAP)
		f.clip:SetClipsChildren(true)
		f.thought = note(f.clip, "LEFT")
		f.thought:SetPoint("TOPLEFT", 0, -BLEED)
		f.thought:SetPoint("TOPRIGHT", 0, -BLEED)
		-- Size this stack to the measured steps, never to the moving clip.
		f.track = WC.ChildFrame("Frame", f.clip, true)
		f.track:SetPoint("TOPLEFT")
		f.lines, f.times = {}, {}
		-- The stream sends newest first. Keep that order in memory,
		-- drawing from the bottom so the extra rows leave above the clip.
		for i = 1, BUFFER do
			local fs, stamp = note(f.track, "LEFT"), note(f.track, "RIGHT")
			local y = BLEED + (i - 1) * pitch
			stamp:SetPoint("BOTTOMRIGHT", 0, y)
			fs:SetPoint("BOTTOMLEFT", 0, y)
			fs:SetPoint("BOTTOMRIGHT", stamp, "BOTTOMLEFT", -STATUS_GAP, 0)
			f.lines[i], f.times[i] = fs, stamp
		end
		return f
	end)
end

-- Advance helper clocks on the existing chat refresh. Never publish a frame
-- or start a layout animation just to change a timestamp.
local function helperTimes(live)
	local v, f = live.view, live.drawer
	if not f or not live.expanded or not v or v.phase >= 6 or v.active_helpers == 0 then return end
	local elapsed = math.floor((GetTime() * 1000 - v.received) / 1000)
	if f.elapsed == elapsed then return end
	f.elapsed = elapsed
	for i, step in ipairs(v.steps) do
		if step.tool == 6 and step.status == 1 then
			f.times[i]:SetText("|cffddbb84" .. (step.secs + elapsed) .. "s|r")
		end
	end
end

local function paintDetails(t, live)
	local v, line = live.details, live.line
	local current = live.view
	local event = current and (current.phase == 3 and 1 or current.tool_event)
	local parallel = event == 1 and current.active_tools > 1 and current.active_helpers == 0
	local tag = parallel and ("(+" .. (current.active_tools - 1) .. ")  ")
	local headline = current and statusText(event, live.detail, tag, current.phase) or display(live.detail)
	if not v then
		line.fs:SetText(headline)
		return releaseDetails(t, live)
	end
	if not live.toggle then
		live.toggle = detailsButton(t)
		live.toggle:EnableMouse(true)
		live.toggle:SetPoint("TOPLEFT", line.fs, "TOPLEFT", 0, HIT_PAD)
		setDetailsCombat(live.toggle, InCombatLockdown())
	end
	local total = v.total_steps
	local label = (live.expanded and "Hide" or "Details") .. (total > 0 and (" (" .. total .. ")") or "")
	live.toggle.label:SetText(label)
	live.toggle.arrow:SetRotation(live.expanded and -math.pi / 2 or 0)
	line.reserve = math.ceil(live.toggle.label:GetUnboundedStringWidthForText(label)) + DISCLOSURE + 8
	local shown = math.min(VISIBLE, #v.steps)
	-- Use the fixed headline for context, not a second copy of a tool
	-- or a note that would change the drawer height on every phase.
	local thought = current and current.thought or ""
	if live.expanded then
		if shown == 0 then
			headline = "|cffcda86aCurrent activity|r"
		elseif event and event > 0 then
			headline = thought ~= "" and statusText(0, thought) or "|cffcda86aRecent steps|r"
		end
		if total > shown then
			headline = "|cff909cad+" .. (total - shown) .. (v.active_tools and v.active_tools > shown and " more" or " earlier") .. "|r    " .. headline
		end
	end
	line.fs:SetText(headline)
	if not live.expanded then return end
	local pitch = line.fixed + STEP_GAP
	if not live.drawer then
		live.drawer = drawer(t, pitch)
		live.drawer:SetPoint("TOPLEFT", line.fs, "BOTTOMLEFT", 0, -STATUS_GAP)
	end
	local f = live.drawer
	if thought == "" then thought = "Waiting for the next step" end
	local before = f.total and f.thought:GetText()
	f.thought:SetShown(shown == 0)
	if shown == 0 then
		f.thought:SetText(statusText(0, thought))
		if f.total then t.fades:Reveal(f.thought, before, false, live) end
	end
	f.track:SetShown(shown > 0)
	local continuing = f.total and f.round == v.round and total >= f.total
	local added = continuing and total - f.total or total
	for i, fs in ipairs(f.lines) do
		local step, stamp = v.steps[i], f.times[i]
		fs:SetShown(step ~= nil)
		stamp:SetShown(step ~= nil)
		if step then
			-- A superseded preview is history, not proof a tool is still running.
			local running = step.status == 1
			local timed = step.secs > 0 and (step.secs .. "s") or "<1s"
			local stale = running and (current ~= v or current.phase >= 6)
			local time = running and (stale and "Last seen" or "Live") or timed
			stamp:SetText((running and not stale and "|cffddbb84" or "|cff909cad") .. time .. "|r")
			local previous = continuing and fs:GetText()
			local text = step.label
			if step.tool == 6 then
				local badge = step.id and ("#" .. step.id) or "Helper"
				text = badge .. "  " .. text .. (step.child and (" · " .. step.child) or "")
			end
			fs:SetText((step.tool == 6 and "    " or "") .. statusText(stale and 0 or step.status, text))
			local key = step.id or total - i
			if not continuing then
				t.motion:Release(fs)
				t.motion:Release(stamp)
			end
			t.motion:Bind(fs, key)
			t.motion:Bind(stamp, key)
			if continuing and step.tool == 6 then
				t.fades:Reveal(fs, previous)
			elseif continuing and i <= added then
				t.fades:Reveal(fs)
				t.fades:Reveal(stamp)
			end
		end
	end
	-- A pinned helper must stay put when a parent tool enters the drawer.
	local displaced = continuing and added - (shown - f.shown) or 0
	if not continuing or current and current.active_helpers > 0 then
		roll(t, nil)
	elseif displaced > 0 and f:IsVisible() then
		roll(t, f.track, displaced * pitch, (BUFFER - shown) * pitch)
	end
	f.total, f.shown, f.round, f.elapsed = total, shown, v.round, nil
	helperTimes(live)
	f.full = 2 * STATUS_GAP + math.max(1, shown) * pitch - STEP_GAP
	f.track:SetHeight(f.full - 2 * (STATUS_GAP - BLEED))
end

local function reflow(t, first, at)
	local width = not t.holding and t:Width()
	if not width then return end
	for i = #t.rows, 1, -1 do
		if t.rows[i] == first then
			if t.batching then
				t.first = math.min(i, t.first)
			else
				placeFrom(t, i, width, at)
			end
			return
		end
	end
end

function Transcript:ToggleDetails(live)
	if not live or live ~= self.live or not live.toggle or InCombatLockdown() then return end
	local at = anchor(self)
	live.expanded = not live.expanded
	-- During a fold, history moves with the headline, never against it.
	if self.ledger and not live.expanded then self.history:Jump(self.history:Get()) end
	if self.ledger and live.expanded then self.history:To(0) end
	paintDetails(self, live)
	reflow(self, live.line, at)
end

function Transcript:SetLive(live, detail, header, text, omitted, view, details)
	if header and header ~= live.heading then
		live.head.fs:SetText(header)
		live.heading = header
	end
	text = text or ""
	local bodyChanged = text ~= live.text or omitted ~= live.omitted
	local activityChanged = details ~= live.details or view ~= live.view or detail ~= live.detail
	if not bodyChanged and not activityChanged then return helperTimes(live) end
	local drawer = live.drawer
	if activityChanged then
		local reserve = live.line.reserve
		local height = drawer and drawer.full
		live.view, live.details, live.detail = view, details, detail
		paintDetails(self, live)
		if not bodyChanged and height == (live.drawer and live.drawer.full) then
			local width = reserve ~= live.line.reserve and not self.holding and self:Width()
			if width then fitText(live.line, width) end
			return
		end
	end
	local at = anchor(self)
	if bodyChanged then
		local before = live.body.fs:GetText()
		live.body.fs:SetText(formatDraft(live, text) .. (omitted and "…" or ""))
		live.body.fixed = text == "" and 0 or nil
		live.body.gap = text == "" and 0 or 3
		if not self.holding then self.fades:Reveal(live.body.fs, before, true, live.body) end
		live.omitted = omitted
	end
	reflow(self, bodyChanged and live.body or live.line, at)
end

function Transcript:EndLive(live, text, answered)
	if self.live ~= live then return end
	local own = not self.batching
	if own then self:Batch(true) end
	local outgoing = answered and not own and self.rows[#self.rows] == live.line
		and live.line.bottom and self.scroll:IsVisible()
	if outgoing then
		if self.outgoing then retire(self, self.outgoing) end
		self.batching.outgoing = live
		-- Its appearance belongs to the outgoing row, but it stops
		-- accepting input before the answer can be used.
		if live.toggle then
			WC.Style.Inert(live.toggle, true)
			live.toggle:SetEnabled(false)
			live.toggle:EnableMouse(false)
		end
		-- The live backing goes straight back into the pool.
		live.body.fs:SetPoint("TOPLEFT", live.body.ink, "TOPLEFT", PAD_X, 0)
		live.body.released, live.line.released = true, true
	end
	self.live = nil
	for i, row in ipairs(self.rows) do
		if row == live.head then
			self.first = math.min(self.first, i)
			local at = self.batching
			local body = table.remove(self.rows, i + 1)
			if not outgoing then release(self, body) end
			if answered then
				at.unchanged, at.removed = live.text == text, true
				local line = table.remove(self.rows, i + 1)
				if not outgoing then release(self, line) end
				release(self, table.remove(self.rows, i))
				-- Mail appends the answer after intervening queued turns.
				if at.row == live.head or at.row == live.line then at.index = i end
				if at.row == live.body then at.index = #self.rows + 2 end
			else
				-- Only the header and outcome remain on a cancelled or failed turn.
				releaseCancel(self, row)
				detachLive(self, live)
				row.reserve = nil
				row.fs:SetText(live.header or row.fs:GetText())
				local line = live.line
				give(line.ink.strings, line.fs)
				line.fs, line.ink = fontString(self, NOTE_FONT), nil
				line.fs:SetJustifyH("LEFT")
				line.fs:SetWordWrap(false)
				line.fs:SetMaxLines(1)
				line.fs:SetText(text)
				if at.row == live.body then at.index = i + 1 end
			end
			break
		end
	end
	if own then self:Batch(false) end
end

function Transcript:Batch(on)
	if on then
		self.batching, self.first = anchor(self), #self.rows + 1
	elseif self.batching then
		local width = self:Width()
		local ok, err = true
		if width and not self.holding and (self.first <= #self.rows or self.batching.removed or self.batching.pending) then
			ok, err = pcall(placeFrom, self, self.first, width, self.batching)
		end
		local outgoing = self.batching.outgoing
		self.batching, self.first = nil, nil
		if outgoing then retire(self, outgoing) end
		if not ok then error(err) end
	end
end

function Transcript:SavePosition(slot)
	local at, live = anchor(self), self.live
	self.positions = self.positions or {}
	local row = at.row
	self.positions[slot] = {
		entry = row and row.entry, part = row and row.part, offset = at.offset,
		lead = live and live.lead, expanded = live and live.expanded,
		y = not at.bottom and self.scroll:GetVerticalScroll() or nil,
	}
end

-- History, the live answer and its drawer share one layout. A returning
-- reader must never follow the temporary end of a partial transcript.
function Transcript:Hold(holding, slot)
	self.holding = holding or nil
	if holding then return end
	local at, live = self.positions and self.positions[slot], self.live
	local row
	if at and live and live.lead == at.lead then
		if at.expanded then
			live.expanded = true
			paintDetails(self, live)
		end
		if not at.entry then row = live[at.part] end
	end
	self.motion:Reset()
	if not at or not at.y then return self:Layout({ bottom = true }) end
	if at.entry then
		for _, candidate in ipairs(self.rows) do
			if candidate.entry == at.entry and candidate.part == at.part then row = candidate break end
		end
	end
	self:Layout({ row = row, offset = at.offset, y = at.y })
end

function Transcript:Clear()
	self.motion:Reset()
	if self.batching and self.batching.outgoing then retire(self, self.batching.outgoing) end
	self.last, self.entry, self.batching, self.first = nil, nil, nil, nil
	for _, row in ipairs(self.rows) do release(self, row) end
	self.turnBand, self.turnTop, self.currentTurn = nil, nil, nil
	self.rows, self.height, self.code, self.gap = {}, PAD_TOP, false, nil
	self.quoting, self.quoteBar = nil, nil
	self.live, self.extra, self.pending = nil, nil, nil
	parkInk(self.ink)
	parkInk(self.spareInk)
	if not self.holding then self:FitContent() end
end


WC.Transcript = WC.Transcript or {}
WC.Transcript.newTranscript = newTranscript
WC.Transcript.PAD_X = PAD_X
-- the pending lines (Jobs.lua) are turns too: the same backing and divider
WC.Transcript.turnBand = turnBand
WC.Transcript.HALF_GAP = HALF_GAP
WC.Transcript.markRow = markRow
WC.Transcript.LinksInView = linksInView
WC.Transcript.Shots = shotsOf
WC.Transcript.CopyText = showCopy
WC.Transcript.LastMessage = lastMessage
