-- WowCompanion_Agent: the transcript, the player's conversation. Its lines only append; agent
-- code's output goes to the run record, never here (Steps.lua). Its frames, made in fights too,
-- are WC.ChildFrame's (python -I tools/guard.py tools/test_window_frames.py).
-- What this needs from Agent.lua comes
-- through its named functions (WC.Companion.<verb>); what Agent.lua calls here is WC.Transcript.

local LOG_KEEP = WC.Companion.LOG_KEEP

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
	local f = CreateFont(name)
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
	local band = WC.FadeStacked(content:CreateTexture(nil, "BACKGROUND", nil, -1))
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
	local band = take(t.pool.turn, function() return WC.FadeStacked(t.content:CreateTexture(nil, "BACKGROUND", nil, -1)) end)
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

local function closeDrawer(t, live)
	if live.drawer then
		local f = live.drawer
		t.motion:Roll(nil)
		for i, fs in ipairs(f.lines) do
			t.motion:Finish(fs)
			t.motion:Finish(f.times[i])
		end
		t.motion:Finish(f.thought)
		f.total, f.shown, f.round, f.full, f.elapsed, f.depth = nil, nil, nil, nil, nil, nil
		give(t.pool.drawer, f)
		live.drawer = nil
	end
end

local function releaseToggle(t, live)
	if live.toggle then
		give(t.pool.toggle, live.toggle)
		live.toggle, live.line.reserve = nil, nil
	end
end

local function releaseDetails(t, live)
	closeDrawer(t, live)
	releaseToggle(t, live)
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
		t.motion:Finish(part)
		give(t.pool.text, part)
	end
	for _, b in ipairs(row.links or {}) do b.link = nil give(t.pool.link, b) end
	row.parts, row.links = row.words and {} or nil, row.words and {} or nil
end
local function release(t, row)
	local pool = t.pool
	-- its font string goes back to the pool and will carry another line: a holder
	-- of this row (Jobs.lua's job.row) must see it is gone, not IsShown on the reused string
	row.released = true
	if row.live then detachLive(t, row.live) end
	if row.part == "body" then
		t.draftClip:SetClipsChildren(false)
		t.draftClip:Hide()
	end
	releaseCancel(t, row)
	t.motion:Finish(row.fs)
	if row.marker then t.motion:Finish(row.marker) end
	releaseFlow(t, row)
	for _, part in ipairs({ { row.fs, row.ink and row.ink.strings or pool.text }, { row.marker, pool.text }, { row.band, pool.band },
		{ row.turn, pool.turn }, { row.divider, pool.divider }, { row.quoteBar, pool.quote },
		{ row.rule, pool.rule }, { row.pic, pool.pic } }) do
		if part[1] then give(part[2], part[1]) end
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
local copyFrame, copyBox, copyText
local function hideCopy()
	if copyBox then copyBox:ClearFocus() end
	if copyFrame then copyFrame:Hide() end
end
local function makeCopyFrame()
	if copyFrame then return end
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
	closeBtn:SetScript("OnClick", hideCopy)
	local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", 14, -34)
	sf:SetPoint("BOTTOMRIGHT", -32, 14)
	local eb = CreateFrame("EditBox", nil, sf)
	eb:SetMultiLine(true)
	eb:SetAutoFocus(false)
	eb:SetFontObject(BODY_FONT)
	eb:SetWidth(408)
	eb:SetScript("OnEscapePressed", hideCopy)
	eb:SetScript("OnTextChanged", function(self, userInput)
		if userInput and copyText then
			self:SetText(copyText)
			self:HighlightText()
		end
	end)
	eb:SetScript("OnKeyDown", function(_, key)
		if IsControlKeyDown() and (key == "C" or key == "X") then
			C_Timer.After(0, hideCopy)
		end
	end)
	sf:SetScrollChild(eb)
	copyFrame, copyBox = f, eb
end
makeCopyFrame()

local function showCopy(text)
	if not text or text == "" or WC.InCombat() then return end
	copyText = text
	local win = WC.Companion and WC.Companion.built and WC.Companion.built()
	if win then
		WC.KeptHook(WC.Kept("Agent/Transcript"), "copyWinHide", win, "OnHide", hideCopy)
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

-- The seam belongs to the last turn. The inlay fills the remaining
-- viewport, including the space revealed as a scrolling page comes to fit.
local HALF_GAP = math.floor(TURN_GAP / 2)
function Transcript:FitContent(offset)
	local extra = self.extra or 0
	local bottom = self.height + extra
	local view = self.scroll:GetHeight() or 0
	-- Interpolating only height would first scroll, then fold the bottom
	-- edge (or the reverse). Keep room for the moving viewport until it
	-- reaches the top. The paper, pending speech and seam end at bottom.
	local slack = offset and offset > 0 and math.max(0, view + offset - bottom) or 0
	self.paper:SetHeight(self.revealed or self.height + HALF_GAP)
	self.ink:SetHeight(math.max(1, self.height + HALF_GAP - (self.revealed or 0)))
	self.content:SetHeight(math.max(1, bottom + slack))
	if self.slack ~= slack then
		self.slack = slack
		self.seam:SetPoint("LEFT", self.content, "BOTTOMLEFT", 0, slack - HALF_GAP)
		self.seam:SetPoint("RIGHT", self.content, "BOTTOMRIGHT", 0, slack - HALF_GAP)
	end
	if self.jobsGhosts then
		local foot = self.jobsGhosts.foot
		foot:SetHeight(extra + HALF_GAP)
		foot:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -self.height)
		foot:SetPoint("TOPRIGHT", self.content, "TOPRIGHT", 0, -self.height)
	end
	self.scroll:UpdateScrollChildRect()

	local occupied = #self.rows > 0 or extra > 0
	self.empty:SetShown(not occupied)
	local edge = occupied and bottom + HALF_GAP - (offset or 0) or 0
	local gap = view - edge
	local width = (self.scroll:GetWidth() or 0) - WC.ScrollBar.WIDTH
	local close = occupied and width > 0 and gap >= self.seam:GetHeight() / 2
	self.seam:SetShown(close)
	self.shade:SetShown(close)
	if close then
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

local function newTranscript(parent)
	local scroll = CreateFrame("ScrollFrame", nil, parent)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	local t = setmetatable({ scroll = scroll, content = content, rows = {}, height = PAD_TOP,
		pool = { text = {}, band = {}, turn = {}, divider = {}, link = {}, quote = {}, rule = {}, pic = {},
			toggle = {}, drawer = {}, cancel = {} } }, Transcript)
	-- Both text layers share the backing on content. While a reply
	-- commits, the new text ends exactly where the outgoing ink begins.
	t.paper = WC.ChildFrame("Frame", content, true)
	t.paper:SetPoint("TOPLEFT")
	t.paper:SetPoint("TOPRIGHT")
	t.ink = WC.ChildFrame("Frame", content, true)
	t.ink:SetPoint("TOPLEFT")
	t.ink:SetPoint("TOPRIGHT")
	t.draftClip = WC.ChildFrame("Frame", t.ink, true)
	t.ink.strings, t.draftClip.strings = {}, {}
	t.draftClip:Hide()
	t.empty = scroll:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	t.empty:SetPoint("CENTER", scroll, "CENTER", -WC.ScrollBar.WIDTH / 2, 0)
	t.empty:SetTextColor(0.62, 0.59, 0.54)
	t.empty:SetText("No messages yet")
	t.inlay = WC.Style.Unsnapped(scroll:CreateTexture(nil, "BACKGROUND"))
	t.inlay:SetAlpha(0.55)
	t.inlay:SetTexture([[Interface\AddOns\WowCompanion_Agent\Art\Quiet-1]], "CLAMP", "CLAMP")
	t.inlay:SetPoint("BOTTOMLEFT")
	t.inlay:Hide()
	t.seam = WC.ScrollBar.Divider(content)
	t.seam:Hide()
	t.shade = WC.Style.Unsnapped(scroll:CreateTexture(nil, "ARTWORK"))
	t.shade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	t.shade:SetAlpha(0.7)
	t.shade:Hide()
	t.motion = WC.AnswerMotion(content, scroll)
	scroll:SetScript("OnScrollRangeChanged", function() t.motion:RangeChanged() end)
	scroll:EnableMouse(true)
	scroll:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" and WC.Mouse() then WC.Window.Menu() end
	end)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		local step = IsShiftKeyDown() and range or 48
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * step)))
	end)
	-- wrapping depends on width, so a resize lays everything out again
	scroll:SetScript("OnSizeChanged", function() t:Layout() end)
	scroll:SetScript("OnShow", function()
		t:Layout()
		if WC.Jobs then WC.Jobs.Refresh() end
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
	t.motion:Reveal(row.fs)
	if row.marker then t.motion:Reveal(row.marker) end
	for _, part in ipairs(row.parts or {}) do t.motion:Reveal(part) end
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
	y = y + (y > PAD_TOP and row.gap or 0)
	if row.turn then
		-- the backing starts halfway into the gap above, so turns meet edge to edge; the first at the
		-- transcript's top, so nothing under the turns frames them
		local top = self.turnBand and turnTop + math.floor((y - turnTop) / 2) or 0
		positionBand(self, row, top)
		-- centred on the boundary with the turn above; none above the first
		row.divider:ClearAllPoints()
		row.divider:SetPoint("LEFT", row.turn, "TOPLEFT", 0, 0)
		row.divider:SetPoint("RIGHT", row.turn, "TOPRIGHT", 0, 0)
		row.divider:SetShown(self.turnBand ~= nil)
		self.turnBand, self.turnTop = row.turn, top
	end
	local origin = self.turnBand or self.content
	local dy = y - (self.turnBand and self.turnTop or 0)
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
	if self.turnBand then
		self.turnBand:SetHeight(y + height + HALF_GAP - self.turnTop)
	end
	row.y, row.bottom = y, y + height
	if row.part == "body" then
		row.extent = row.bottom
		self.draftClip:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -y)
		self.draftClip:SetSize(width, math.max(1, height))
		self.draftClip:Show()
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
	if t.motion:AtEnd() then return { bottom = true } end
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
	t.ink:SetPoint("TOPLEFT")
	t.ink:SetPoint("TOPRIGHT")
	t.ink:SetHeight(t.height + HALF_GAP)
	t.ink:SetAlpha(1)
end

-- Only the edited turn changes size. Later turns keep their dimensions
-- and translate by exactly the same distance as its bottom edge.
local function shiftBelow(t, tail, dy)
	if dy == 0 or tail == #t.rows then return end
	for i = tail + 1, #t.rows do
		local row = t.rows[i]
		row.y, row.bottom = row.y + dy, row.bottom + dy
		if row.turn then positionBand(t, row, row.turnTop + dy) end
	end
	t.turnTop = t.turnTop + dy
end

local function between(start, finish, p)
	if p == 1 then return finish end
	return start + (finish - start) * p
end

-- One clock moves the backing, text boundary, scroll range and inlay.
-- The final text and the retiring activity share that space without overlap.
local function commitLayout(t, at, goal, instant, before, tail, band, top, priorEdge)
	local scroll, from = t.scroll, t.height
	local pending, extra = t.pending or 0, t.extra or 0
	local last = t.rows[tail]
	local edge = last and last.bottom
	local target = last and last.bounds and last.y
	local drawer = target and last.live.drawer
	local depthFrom = drawer and drawer.depth or 0
	local depthTo = drawer and last.live.expanded and STATUS_GAP + drawer.full or 0
	local old = at.outgoing
	local active = t.motion.resize
	local offset = scroll:GetVerticalScroll()
	-- Measuring a new string does not imply a new destination. Reapply
	-- the visible geometry after Place without restarting the easing.
	if active then
		if active.row == last and active.goal == goal and active.target == target
			and active.top == top and active.edge == edge and active.depth == depthTo and active.pending == pending then
			return t.motion:Repaint()
		end
		-- A width change can rewrap every earlier turn. Translate their
		-- height change out of the visible coordinates of this turn.
		if active.row == last and target and priorEdge then
			local shift = top - active.top
			before, priorEdge = before + shift, priorEdge + shift
			from, offset = from + shift, math.max(0, offset + shift)
		end
		t.motion:StopResize()
		instant = false
	end
	-- A new turn below the old edge has no previous size. An edit
	-- wholly above the reading anchor must not drag the reader.
	local origin = target and priorEdge or edge and edge + from - goal
	local move = not instant and band and scroll:IsVisible() and origin >= top
		and not (at.index and at.index > tail)
		and (old or from ~= goal or extra ~= pending or target and before and before ~= target)
	if old and move then
		t.outgoing, at.outgoing = old, nil
		t.draftClip:SetShown(old.body.bottom > goal)
		t.draftClip:SetClipsChildren(true)
	else
		old = nil
	end
	if move then
		t.paper:SetClipsChildren(true)
		t.ink:SetClipsChildren(true)
		local previous = 0
		t.height = from
		local body = old and from - (old.line.bottom - old.body.bottom)
		t.motion:Resize(function(p, follow)
			-- Consume only this frame's share of the remaining travel.
			-- A new endpoint during the fade cannot move an already painted frame.
			local step = (p - previous) / (1 - previous)
			previous = p
			if old then
				local shift = t.turnTop - top
				top, goal = t.turnTop, t.rows[#t.rows].bottom
				body, offset = body + shift, math.max(0, offset + shift)
				local reveal = t.revealed and t.revealed + shift or math.min(body, goal)
				t.revealed = between(reveal, goal, step)
				t.ink:SetPoint("TOPLEFT", t.content, "TOPLEFT", 0, -t.revealed)
				t.ink:SetPoint("TOPRIGHT", t.content, "TOPRIGHT", 0, -t.revealed)
				local y = math.max(body, t.revealed) + old.line.gap
				old.line.fs:SetPoint("TOPLEFT", t.content, "TOPLEFT", PAD_X, -y)
				t.ink:SetAlpha(1 - p)
				t.height = t.height + shift
			end
			t.height = between(t.height, goal, step)
			pending = t.pending or 0
			t.extra = between(t.extra or 0, pending, step)
			local boundary = old and t.height or between(origin, edge, p)
			if not old and tail < #t.rows then
				shiftBelow(t, tail, goal + (boundary - edge) - t.rows[#t.rows].bottom)
			end
			if target then
				last.bottom = boundary
				last.bounds(t, last, before or target, target, p, between(depthFrom, depthTo, p))
			end
			band:SetHeight(boundary + HALF_GAP - top)
			if follow then
				local finish = math.max(0, goal + pending - scroll:GetHeight())
				offset = between(offset, finish, step)
			end
			t:FitContent(follow and offset)
			return offset
		end, at.bottom, function()
			t.paper:SetClipsChildren(false)
			t.ink:SetClipsChildren(false)
			t.draftClip:SetClipsChildren(false)
			if old then retire(t, old) end
		end, { duration = (old or depthFrom ~= depthTo) and 0.32, row = last, goal = goal, target = target,
			top = top, edge = edge, depth = depthTo, pending = pending,
			travel = goal + pending - from - extra, velocity = active and active.velocity })
	else
		t.height, t.extra = goal, pending
		if target then last.bounds(t, last, target, target, 1) end
		t:FitContent()
		if at.bottom then t.motion:Follow(instant) end
	end
	if not at.bottom then
		local row = at.row
		if row and row.released then row = t.rows[at.index] end
		local pos = row and row.y + at.offset or at.y or goal
		scroll:SetVerticalScroll(math.max(0, math.min(scroll:GetVerticalScrollRange(), pos)))
	end
end

local function placeFrom(t, first, width, at, instant)
	local tail = #t.rows
	local active = t.motion.resize
	if active and active.row and active.row.bounds then
		-- Rewrapping history or appending a queued turn must not finish
		-- the active drawer. Its turn still owns the moving boundary.
		for i = tail, 1, -1 do
			if t.rows[i] == active.row then
				tail, first = i, math.min(first, i)
				break
			end
		end
	elseif not instant and t.rows[first] and not t.rows[first].turn then
		for i = first + 1, tail do
			if t.rows[i].turn then tail = i - 1 break end
		end
	end
	local last = t.rows[tail]
	local before, priorEdge = last and last.y, last and last.bottom
	local prior = t.rows[first - 1]
	local y = prior and (prior.extent or prior.bottom) or PAD_TOP
	t.turnBand = nil
	for i = first - 1, 1, -1 do
		local row = t.rows[i]
		if row.turn then t.turnBand, t.turnTop = row.turn, row.turnTop break end
	end
	local band, top = t.turnBand, t.turnTop
	for i = first, #t.rows do
		local row = t.rows[i]
		y = t:Place(row, y, width)
		if i == tail then band, top = t.turnBand, t.turnTop end
		if row ~= last and row.bounds then row.bounds(t, row, row.y, row.y, 1) end
	end
	if t.outgoing then
		if instant then fitText(t.outgoing.line, width) end
		t.motion:Repaint()
		if not at.bottom and at.row then
			t.scroll:SetVerticalScroll(math.max(0, math.min(t.scroll:GetVerticalScrollRange(), at.row.y + at.offset)))
		end
		return
	end
	commitLayout(t, at, y, instant, before, tail, band, top, priorEdge)
end

-- Hearing a clip edits the same document as typing. It must not settle
-- an unfinished reply to start a second scroll.
function Transcript:SetPending(height)
	if height == (self.pending or 0) then return end
	self.pending = height
	if self.holding then return end
	local first = math.max(1, #self.rows)
	if self.batching then self.first = math.min(first, self.first) return end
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
	if self.live and WC.Jobs then WC.Jobs.PaintPreview(self.live.slot) end
end

-- flow (optional): the row's words, flowed by Flow so its links are buttons.
-- owner (optional): this row begins a turn, on that owner's backing. Made
-- here, before the row is placed: an appended row is placed at once, and a
-- backing added after that stretched the turn before it instead.
function Transcript:Row(font, text, indent, gap, r, g, b, owner, flow, part)
	if not self.batching or owner and self.outgoing then self.motion:StopResize(true) end
	local oneLine = part == "head" or part == "line"
	local ink = part == "body" and self.draftClip or part == "line" and self.ink
	local fs = fontString(self, font, ink)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	fs:SetWordWrap(not oneLine)
	fs:SetNonSpaceWrap(not oneLine)
	fs:SetSpacing(LINE_SPACING)
	if r then fs:SetTextColor(r, g, b) end
	fs:SetText(text)
	local row = { fs = fs, ink = ink, part = part, indent = indent or 0, gap = self.gap or gap or 0,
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
		row.pic, row.picW, row.picH = unpack(self.nextPic)
		self.nextPic = nil
	end
	self.gap = nil
	self.rows[#self.rows + 1] = row
	-- appended rows are placed alone; only a resize walks them all
	local width = not self.holding and not self.batching and self:Width()
	if width then
		local following = self.motion:AtEnd()
		self.height = self:Place(row, self.height, width)
		self:FitContent()
		if following then self.motion:Follow() end
		if self.jobsGhosts and WC.Jobs and WC.Jobs.Refresh then WC.Jobs.Refresh() end
	end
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
	local name, pw, ph = line:match("^%s*!%[[^%]]*%]%(shot:([%w_%-]+):(%d+)x(%d+)%)%s*$")
	if name then
		pw, ph = tonumber(pw), tonumber(ph)
		local function pow2(n) local p = 1 while p < n do p = p * 2 end return p end
		local pic = take(self.pool.pic, function() return self.paper:CreateTexture(nil, "ARTWORK") end)
		pic:SetTexture([[Interface\AddOns\WowCompanion_Agent\Shots\]] .. name, "CLAMP", "CLAMP")
		pic:SetTexCoord(0, pw / pow2(pw), 0, ph / pow2(ph))
		local w = pw * WC.Style.Pixel(self.content)
		self.nextPic = { pic, w, w * ph / pw }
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
	local edit = (continued or not voice or who == "you") and not self.batching and not self.holding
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
			local name = who == "claude" and WC.Companion and WC.Companion.engineLabel
				and WC.Companion.engineLabel(WowCompanion_ViewSlot()) or voice[1]
			local header = ("%s%s|r  |cff5c6370%s|r"):format(voice[2], name, stamp)
			local row = self:Row(HEAD_FONT, header, 0, TURN_GAP, nil, nil, nil, who)
			-- your own message's header carries its controls (Jobs.lua)
			if who == "you" then row.you = true end
			row.job = job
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
		if not self.holding and who == "claude" and not (self.batching and self.batching.unchanged) then
			if self.batching then row.enter = true else revealRow(self, row) end
		end
	end
	-- Trim complete turns so the pool never reuses part of a live entry.
	if #self.rows > LOG_KEEP * 3 then
		local first = LOG_KEEP + 1
		while self.rows[first] and not self.rows[first].header do first = first + 1 end
		if not self.rows[first] then first = LOG_KEEP + 1 end
		local keep = {}
		for i, row in ipairs(self.rows) do
			local live = self.live
			if i >= first or live and (row == live.head or row == live.line or row == live.body) then
				keep[#keep + 1] = row
			else
				release(self, row)
			end
		end
		self.rows = keep
		self:Layout()
	end
	if edit then self:Batch(false) end
end

-- The headline divides two regions within the displayed row. Clip the
-- text above it and the step history below it to their available room.
local function activityBounds(t, line, from, goal, p, depth)
	local live = line.live
	local body, drawer = live.body, live.drawer
	line.y = between(from, goal, p)
	body.bottom = line.y - line.gap
	line.fs:SetPoint("TOPLEFT", t.content, "TOPLEFT", PAD_X, -line.y)
	t.draftClip:SetHeight(math.max(1, body.bottom - body.y))
	t.draftClip:SetClipsChildren(p < 1)
	if drawer then
		if not live.expanded and p == 1 then return closeDrawer(t, live) end
		-- Keep the drawer in local coordinates. The two rules and the
		-- one-line thought must disappear before their padding runs out.
		drawer.depth = depth or STATUS_GAP + drawer.full
		local room = drawer.depth - STATUS_GAP
		drawer:SetAlpha(math.max(0, math.min(1, room / (2 * STATUS_GAP))))
		drawer:SetHeight(math.max(1, room))
		drawer.clip:SetHeight(math.max(1, room - 2 * (STATUS_GAP - BLEED)))
	end
end

function Transcript:AddLive(header, text)
	local head = self:Row(HEAD_FONT, header, 0, TURN_GAP, nil, nil, nil, "claude", nil, "head")
	-- Keep activity below the answer. Expanding it cannot displace the
	-- paragraphs already being read. An empty draft takes no space.
	local body = self:Row(BODY_FONT, "", 0, 0, 0.86, 0.83, 0.76, nil, nil, "body")
	local line = self:Row(NOTE_FONT, text, 0, STATUS_GAP, 0.66, 0.70, 0.76, nil, nil, "line")
	local live = { head = head, line = line, body = body }
	self.live, line.live, line.bounds = live, live, activityBounds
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
	return take(t.pool.toggle, function()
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
	return take(t.pool.drawer, function()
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
		f.thought:SetPoint("BOTTOMLEFT", 0, BLEED)
		f.thought:SetPoint("BOTTOMRIGHT", 0, BLEED)
		-- Reveal from the bottom. The rising lower edge carries the
		-- ledger while Chat and the headline descend over it.
		f.track = WC.ChildFrame("Frame", f.clip, true)
		f.track:SetPoint("BOTTOMLEFT")
		f.track:SetHeight(BUFFER * pitch)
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
		t.motion:Reveal(f.thought, before)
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
			if step.tool == 6 then
				t.motion:Reveal(fs, previous)
			elseif i <= added then
				t.motion:Reveal(fs)
				t.motion:Reveal(stamp)
			end
		end
	end
	-- A pinned helper must stay put when a parent tool enters the drawer.
	local displaced = continuing and added - (shown - f.shown) or 0
	if not continuing or current and current.active_helpers > 0 then
		t.motion:Roll(nil)
	elseif displaced > 0 and f:IsVisible() then
		t.motion:Roll(f.track, displaced * pitch, (BUFFER - shown) * pitch)
	end
	f.total, f.shown, f.round, f.elapsed = total, shown, v.round, nil
	helperTimes(live)
	f.full = 2 * STATUS_GAP + math.max(1, shown) * pitch - STEP_GAP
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
	if self.motion.roll then self.motion.roll.paused = not live.expanded end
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
		self.motion:Reveal(live.body.fs, before, true)
		live.omitted = omitted
	end
	reflow(self, bodyChanged and live.body or live.line, at)
end

function Transcript:EndLive(live, text, answered)
	if self.live ~= live then return end
	local own = not self.batching
	if own then self:Batch(true) end
	self.motion:StopResize()
	local outgoing = answered and not own and self.rows[#self.rows] == live.line
		and live.line.bottom and self.scroll:IsVisible()
	if outgoing then
		self.batching.outgoing = live
		-- Its appearance belongs to the outgoing row, but it stops
		-- accepting input before the answer can be used.
		if live.toggle then
			WC.Style.Inert(live.toggle, true)
			live.toggle:SetEnabled(false)
			live.toggle:EnableMouse(false)
		end
		-- The live backing goes straight back into the pool.
		live.body.fs:SetPoint("TOPLEFT", self.draftClip, "TOPLEFT", PAD_X, 0)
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
		if width and not self.holding and (self.first <= #self.rows or self.batching.removed) then
			ok, err = pcall(placeFrom, self, self.first, width, self.batching)
		end
		local outgoing = self.batching.outgoing
		self.batching, self.first = nil, nil
		if outgoing then retire(self, outgoing) end
		if not ok then error(err) end
		if WC.Jobs then WC.Jobs.Refresh() end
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
	self.deferred, self.batching, self.first = nil, nil, nil
	for _, row in ipairs(self.rows) do release(self, row) end
	self.turnBand = nil
	self.currentTurn = nil
	self.rows, self.height, self.code, self.gap = {}, PAD_TOP, false, nil
	self.quoting, self.quoteBar = nil, nil
	self.live, self.extra, self.pending = nil, nil, nil
	if not self.holding then self:FitContent() end
end


WC.Transcript = WC.Transcript or {}
WC.Transcript.newTranscript = newTranscript
WC.Transcript.PAD_X = PAD_X
-- the pending lines (Jobs.lua) are turns too: the same backing and divider
WC.Transcript.turnBand = turnBand
WC.Transcript.ownBand = ownBand
WC.Transcript.TURN_GAP = TURN_GAP
WC.Transcript.HALF_GAP = HALF_GAP
WC.Transcript.markRow = markRow
WC.Transcript.LinksInView = linksInView
WC.Transcript.CopyText = showCopy
WC.Transcript.LastMessage = lastMessage
