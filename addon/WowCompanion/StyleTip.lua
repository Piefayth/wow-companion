-- Item tooltip model, height measurement, and scaled tooltip card on WC.Style.
local Style = WC.Style

-- Item cards use the actual link and both tooltip colours. Keep the model in game
-- order for text reads; the card groups requirements with the unit price below
-- the set. Every value from the game passes shown before inspection.
Style.TIP_LINE = 20
local TIP_ICON, TIP_GAP = 36, 10
local MISSING = { .6, .6, .6 }
local TIP_SKIP = { SellPrice = true, Blank = true, Separator = true } -- lines that are no words of the item's own
local secret = issecretvalue or function() return false end
-- v itself when the game shows it: asked whether it is secret before anything else is done with it,
-- a comparison with nil too (nil is no secret, and comes back as itself)
local function shown(v)
	if secret(v) then return nil end
	return v
end
local function tipText(v)
	v = shown(v)
	return type(v) == "string" and v ~= "" and v or nil
end
local function tipColour(c)
	c = shown(c)
	if type(c) ~= "table" then return nil end
	local r, g, b = shown(c.r), shown(c.g), shown(c.b)
	return type(r) == "number" and type(g) == "number" and type(b) == "number" and { r, g, b } or nil
end
-- the game's own red (RED_FONT_COLOR: what a tooltip writes an unmet requirement in), the same
-- numbers exactly (measured 2026-12-06 on a pattern's "Requires Level 56" and "Requires Tailoring
-- (260)": 1, 0.12549020349979401, 0.12549020349979401 in the line and in the constant)
local function isRed(c)
	local red = RED_FONT_COLOR
	return c ~= nil and red ~= nil and c[1] == red.r and c[2] == red.g and c[3] == red.b
end
-- Keep the tooltip's strings intact for reads. Only assign layout roles where the
-- client supplies a line type or an exact text form. Unrecognised lines stay verbatim.
local function itemRoles(lines)
	local worn
	for i,l in ipairs(lines) do
		if i > 1 and not l.right and not l.piece then
			local s = l.left
			local have, count = s:match("^.+ %((%d+)/(%d+)%)$")
			if have and tonumber(count) > 0 and tonumber(count) <= #lines-i then
				local n = tonumber(count)
				for j=i+1,i+n do
					if lines[j].right or not lines[j].left:match("^  %S") then n=0 break end
				end
				if n > 0 then
					worn, l.set = tonumber(have), n
					for j=i+1,i+n do
						local piece = lines[j]
						piece.piece = piece.left:sub(3)
						if worn == 0 then piece.colour = MISSING end
					end
				end
			end
			l.binding = l.role == "ItemBinding" or s == "Binds when picked up" or s == "Binds when equipped"
			l.requirement = l.role == "UsageRequirement" or s:match("^Requires Level %d+$") ~= nil
			local label, body = s:match("^(%(%d+%) Set:) (.+)$")
			if label then
				l.bonus = tonumber(label:match("%d+"))
				l.inactive = worn and l.bonus > worn
			else
				label, body = s:match("^([^:]+:) (.+)$")
				if label ~= "Equip:" and label ~= "Use:" and label ~= "Chance on hit:" then label=nil end
			end
			if label then l.effect, l.body = label, body end
		end
	end
end

function Style.ItemTip(link)
	local lines = {}
	local ok, name, _, quality, level, _, _, kind, _, slot, icon, sell = pcall(C_Item.GetItemInfo, link)
	-- none given yet (nil, and no secret): asked for; a name the game hides is no item still to come
	local absent = ok and not secret(name) and name == nil
	name = ok and tipText(name)
	if not name then
		if absent then WC.ItemAsk(link) end
		return lines
	end
	-- the head: the name the game gave for the item, whatever of its tooltip it shows
	link = shown(link)
	lines.item = type(link) == "number" and link or tonumber(type(link) == "string" and link:match("item:(%d+)") or nil)
	local q = shown(quality)
	local qcol = type(q) == "number" and ITEM_QUALITY_COLORS and tipColour(ITEM_QUALITY_COLORS[q]) or nil
	lines[1] = { left = name, colour = qcol }
	local kinds = {}
	for name, v in pairs(Enum and Enum.TooltipDataLineType or {}) do kinds[v] = name end
	-- what the head's small line says in place of a tooltip line: the item's slot and kind as the
	-- game names them, and its own word for a reagent; a line that says exactly one of these (each
	-- side of it) is the head's, never a guess at what a line means
	slot, kind = tipText(slot), tipText(kind)
	local heads = {}
	for _, word in ipairs({ slot and tipText(_G[slot]) or false, kind or false, tipText(PROFESSIONS_USED_IN_COOKING) or false }) do
		if word then heads[word] = true end
	end
	local said = {}
	-- its vendor price left out of the tooltip: the block's own last line says it
	local got, data = pcall(C_TooltipInfo.GetHyperlink, link, nil, nil, true)
	data = got and shown(data)
	local list = type(data) == "table" and shown(data.lines)
	lines.instance = list and shown(data.dataInstanceID) or nil
	for i, line in ipairs(type(list) == "table" and list or {}) do
		line = shown(line)
		local left = type(line) == "table" and tipText(line.leftText)
		local what = left and shown(line.type)
		if i == 1 then
			-- the tooltip's first line is the item's name: the head takes its colour (the line hidden,
			-- the next is never taken for the name)
			lines[1].colour = type(line) == "table" and tipColour(line.leftColor) or lines[1].colour
		elseif left and not (what and TIP_SKIP[kinds[what]]) then
			local right = tipText(line.rightText)
			if heads[left] and (right == nil or heads[right]) then
				said[#said + 1] = left
				said[#said + 1] = right
			else
				local colour = tipColour(line.leftColor)
				lines[#lines + 1] = { left = left, right = right, role = kinds[what],
					colour = colour, rightColour = tipColour(line.rightColor), red = isRed(colour) or nil }
			end
		end
	end
	level, sell, icon = shown(level), shown(sell), shown(icon)
	if type(level) == "number" and level > 0 then table.insert(said, 1, ("Item Level %d"):format(level)) end
	lines.kind = #said > 0 and table.concat(said, "   ") or nil
	lines.icon = (type(icon) == "number" or type(icon) == "string") and icon or nil
	local coins = type(sell) == "number" and sell > 0 and Style.Money(sell, true)
	if coins then lines[#lines + 1] = { left = "Vendors for", right = coins, price = true } end
	itemRoles(lines)
	return lines
end
-- Measure on the card at its final scale. A preflight for a scrolling list
-- uses a single font string on that list, never the root UI's font metrics.
local probes = setmetatable({}, { __mode = "k" })
local WHITE, BONUS, THRESHOLD = {1,1,1}, {.74,.74,.74}, {.87,.87,.87}
local function formatTip(fs, face, text, width, spacing)
	fs:SetFontObject(face)
	fs:SetSpacing(spacing)
	fs:SetWordWrap(width ~= nil)
	fs:SetWidth(width or 0)
	fs:SetText(text)
end
local function balance(fs, width)
	local high = fs:GetStringHeight()
	fs:SetWidth(0)
	local lo, hi = 1, width
	if fs:GetStringHeight() ~= high then
		while lo < hi do
			local mid = math.floor((lo + hi) / 2)
			fs:SetWidth(mid)
			if fs:GetStringHeight() == high then hi = mid else lo = mid + 1 end
		end
	end
	fs:SetWidth(hi)
end
local function layout(lines, w, owner, block)
	if #lines == 0 then return 0, 0 end
	local probe = probes[owner]
	if not probe then
		probe = Style.Font(owner, Style.FONT.row)
		probe:Hide()
		probes[owner] = probe
	end
	local a, b, least = 0, 0, nil
	local item = lines.item
	local pad = item and 14 or 0
	local width = math.max(1, math.floor(w - 2 * pad))
	local row, spacing = Style.FONT.row, item and 2 or 0
	local ink = item and WHITE or Style.PARCHMENT
	local function length(text)
		formatTip(probe, row, text, nil, spacing)
		return math.ceil(probe:GetStringWidth())
	end
	local function place(fs, x, y)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", pad+x, -y)
	end
	local function add(text, x, y, wide, colour, right, face, wrap)
		face = face or row
		local fs = probe
		if block then
			if right then b=b+1 else a=a+1 end
			local pool, index = right and block.right or block.left, right and b or a
			fs = pool[index] or Style.Font(owner, face)
			pool[index] = fs
			place(fs, x, y)
		end
		formatTip(fs, face, text, wide, face == row and spacing or 0)
		fs:SetJustifyH(right and "RIGHT" or "LEFT")
		if block then
			fs:SetTextColor(unpack(colour or ink))
			fs:Show()
		end
		if wrap then balance(fs, wide) end
		return math.ceil(fs:GetStringHeight())
	end
	local from = TIP_ICON + TIP_GAP
	local wide = math.max(1, width - from)
	local top = item and 12 or 0
	local title = add(lines[1].left, from, top, wide, lines[1].colour, false, lines.compact and row or Style.FONT.title)
	local head = title
	if lines.kind then head = title + 2 + add(lines.kind, from, top+title+2, wide, Style.BRONZE, false, Style.FONT.caption) end
	if block then
		local rise = top + math.max(0, (TIP_ICON - head) / 2)
		place(block.left[1], from, rise)
		if lines.kind then place(block.left[2], from, rise+title+2) end
		block.icon:ClearAllPoints()
		block.icon:SetPoint("CENTER", owner, "TOPLEFT", pad+TIP_ICON/2, -top-TIP_ICON/2)
	end
	local y = top + math.max(TIP_ICON, head)
	local function pair(l)
		local rw = length(l.right)
		if length(l.left) + rw + 10 <= width then
			return math.max(add(l.left, 0, y, width-rw-10, l.colour or Style.LABEL),
				add(l.right, width-rw, y, rw, l.rightColour, true))
		end
		local h = add(l.left, 0, y, width, l.colour)
		return h + 2 + add(l.right, 0, y+h+2, width, l.rightColour, true)
	end
	local function effect(label, body, colour, badge)
		local offset = length(label) + 6
		if offset >= width or length(body:match("^%S+") or "") > width-offset then
			return add(label.." "..body, 0, y, width, colour, false, row, true)
		end
		return math.max(add(label, 0, y, offset, badge or colour),
			add(body, offset, y, width-offset, colour, false, row, true))
	end
	local function pieces(start, count)
		local col = math.floor((width-10)/2)
		for j=start,start+count-1 do
			if length(lines[j].piece) > col then col = width break end
		end
		local split = col == width and count or math.ceil(count/2)
		local left, right = y, y
		for j=start,start+count-1 do
			local l = lines[j]
			if j-start < split then left = left + add(l.piece, 0, left, col, l.colour) + 2
			else right = right + add(l.piece, col+10, right, col, l.colour) + 2 end
		end
		return math.max(left,right)-2
	end
	local requirements, price = {}, nil
	local i, gap = 2, 10
	while i <= #lines do
		local l = lines[i]
		if l.price then price = "Sell Price  " .. l.right
		elseif l.requirement then requirements[#requirements+1] = l
		else
			y = y + math.max(gap, l.set and 14 or l.effect and 8 or 0)
			gap = item and 2 or 4
			if l.set then
				y = y + add(l.left, 0, y, width, l.colour) + 4
				y = pieces(i+1, l.set)
				gap = 12
				i = i + l.set
			elseif l.effect then
				local c = l.inactive and BONUS or l.colour
				y = y + effect(l.effect, l.body, c, l.inactive and THRESHOLD or c)
				gap = 8
			elseif l.right then y = y + pair(l)
			else
				y = y + add(l.left, 0, y, width, l.colour)
				if l.binding then gap = 6 end
			end
		end
		if i >= 3 and not least then least = y end
		i = i + 1
	end
	if price or #requirements > 0 then
		if block then
			local rule = owner.rule
			rule:ClearAllPoints()
			rule:SetPoint("TOPLEFT", 10, -y-8)
			rule:SetWidth(math.max(1, w-20))
			rule:Show()
		end
		y = y + 28
		local pw = price and length(price)
		local first = requirements[1]
		local beside = first and pw and length(first.left) + 16 + pw <= width
		for j,l in ipairs(requirements) do
			if j > 1 then y = y + 2 end
			local h = add(l.left, 0, y, j == 1 and beside and width-pw-16 or width, l.colour)
			if j == 1 and beside then h = math.max(h, add(price, width-pw, y, pw, WHITE, true)) end
			y = y + h
		end
		if price and not beside then
			if first then y = y + 6 end
			y = y + add(price, 0, y, width, WHITE, true)
		end
	end
	local high = y + (item and 12 or 0)
	return high, least or high
end
function Style.TipHeight(lines, w, owner)
	return layout(lines, w, owner or UIParent)
end
function Style.TipBlock(owner)
	local block = { left = {}, right = {} }
	local function hide(fs) fs:Hide() end
	local function card()
		local box = WC.ChildFrame("Frame", owner, true)
		local stone = box:CreateTexture(nil, "BACKGROUND")
		-- One unbroken piece of slate, including on tall sets. Only the text groups change.
		stone:SetTexture(Style.STONE.you, "CLAMP", "CLAMP")
		stone:SetVertexColor(.86, .93, 1)
		stone:SetAllPoints()
		box.stone = stone
		local c = Style.BRONZE
		box.hair = Style.Hairframe(box, stone, {c[1],c[2],c[3],Style.CONTAINER_LINE}, false, 2)
		box.rule = WC.ChildFrame("Frame", box, true)
		box.rule:SetHeight(16)
		Style.VineLine(box.rule, "", false, true, true)
		return box
	end
	function block:Set(lines, x, top, w, room)
		self:Hide()
		if #lines == 0 then return 0 end
		local box = self.box or card()
		self.box = box
		self.icon = self.icon or box:CreateTexture(nil, "ARTWORK")
		local scale, high, limit = 1, nil, room
		-- A fixed preview can change font metrics when scaled. Refit only if the
		-- measured height grows; each pass must strictly increase the line budget.
		repeat
			box:SetScale(scale)
			box:ClearAllPoints()
			box:SetPoint("TOPLEFT", owner, "TOPLEFT", (x + w*(1-scale)/2)/scale, top/scale)
			box:SetWidth(w)
			box.rule:Hide()
			high = layout(lines, w, box, self)
			if not limit or high <= limit then break end
			limit, scale = high, room/high
			self:EachText(hide)
		until false
		box:SetHeight(high)
		self.item = lines.item
		WC.TrackItemTip(box, lines)
		box.hair:SetShown(lines.item)
		box.stone:SetShown(not not lines.item)
		Style.Icon(box, self.icon, lines.icon, false, TIP_ICON)
		box:Show()
		return high * scale
	end
	function block:EachText(visit)
		for _,fs in ipairs(self.left) do visit(fs) end
		for _,fs in ipairs(self.right) do visit(fs) end
	end
	function block:Hide()
		self:EachText(hide)
		self.item = nil
		if self.box then WC.TrackItemTip(self.box, nil) self.box:Hide() end
	end
	return block
end
