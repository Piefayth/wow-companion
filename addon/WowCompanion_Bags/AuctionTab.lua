-- The Auction tab in the Companion window (with the Agent loaded): what the
-- Post button would list now, read again whenever the bags, the house or the
-- player's terms change (WC.AuctionPlan, AuctionPost.lua), and what stays
-- and why. A list page (WC.Style.ListPage): the posts, then what stays though
-- its price passes (Include puts it in), then what the price turns down, down
-- the left; the chosen item's numbers beside them; along the foot the Post
-- button (secure: posting needs the player's press, one item a press),
-- Leave out / Include (the player's mark, WC.BagsEval.Mark) and Refresh
-- (prices change with a scan, which sends no event we hear). The terms are
-- the settings page's Auction rows.
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local M = WC.Module("AuctionTab")
local LIST, HEAD = 250, 30
local C_WHITE, C_GREY, C_GREEN = "|cffffffff", S.GREY, S.GOOD
local money = WC.AuctionMoney
local page, list, content, detail, posts, passes, fails, passesHead, failsHead
local plan, chosen = {}, nil

local function font(parent, object, colour)
	local fs = parent:CreateFontString(nil, "OVERLAY", object)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	if colour then fs:SetTextColor(unpack(colour)) end
	return fs
end

local draw
local function choose(key) if chosen ~= key then chosen = key draw() end end
local function rowOf(l, i)
	local b = l:Row(i)
	if b.wired then return b end
	b.wired = true
	b:SetScript("OnEnter", function(self) if self.entry then choose(self.entry.key) end end)
	b:SetScript("OnClick", function(self) if self.entry then choose(self.entry.key) end end)
	WC.MarkFocusable(b)
	return b
end

-- the whole post if it sells: what it brings after the cut (the deposit comes
-- back), and over vendoring it
local function nets(e) return e.q * e.p * (1 - WC.BagsEval.Cut()) end
local function gain(e) return nets(e) - e.q * e.v end

local function build(p)
	local parts = S.ListPage(p, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	posts, passes, fails = S.List(content), S.List(content), S.List(content)
	passesHead = S.Heading(content)
	passesHead:SetText("Left out, price passes")
	failsHead = S.Heading(content)
	failsHead:SetText("Price too low")

	detail.title = font(detail, "GameFontNormalLarge", S.NAME_LIT)
	detail.title:SetPoint("TOPLEFT", 0, -4)
	detail.title:SetPoint("RIGHT", -4, 0)
	detail.title:SetMaxLines(2)
	detail.state = font(detail, "GameFontHighlight")
	detail.state:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -6)
	detail.state:SetPoint("RIGHT", -4, 0)
	detail.facts = {}
	for i = 1, 8 do
		local label = font(detail, "GameFontNormal", S.LABEL)
		label:SetWidth(96)
		label:SetJustifyH("RIGHT")
		local value = font(detail, "GameFontHighlight")
		label:SetPoint("TOPLEFT", detail.state, "BOTTOMLEFT", 0, -14 - (i - 1) * 21)
		value:SetPoint("TOPLEFT", label, "TOPRIGHT", 10, 0)
		value:SetPoint("RIGHT", detail, "RIGHT", -4, 0)
		detail.facts[i] = { label = label, value = value }
	end
	detail.empty = font(detail, "GameFontHighlight", S.DIM)
	detail.empty:SetPoint("CENTER", 0, 20)
	detail.empty:SetWidth(300)
	detail.empty:SetJustifyH("CENTER")

	local last
	local function place(b)
		if last then b:SetPoint("LEFT", last, "RIGHT", 8, 0) else b:SetPoint("BOTTOMLEFT", -2, 0) end
		last = b
		WC.MarkFocusable(b)
	end
	-- Post: a secure macro button (built out of combat; stowed in a fight with
	-- the window's other secure buttons, Stow.lua), cross bound to it while
	-- the cursor is on it
	WC.AfterCombat(function()
		local b = S.Button(detail, "WCAuctionPostButton", "SecureActionButtonTemplate")
		b:SetLabel("Post next")
		b:SetAttribute("type", "macro")
		b:SetAttribute("macrotext", "/run WCAuctionPost()")
		b:RegisterForClicks("AnyDown")
		WC.CrossPress(b)
		place(b)
		detail.post = b
		local function rest(x)
			x:SetScript("OnClick", function(self) pcall(self.act) end)
			place(x)
		end
		detail.mark = S.Button(detail)
		rest(detail.mark)
		detail.refresh = S.Button(detail)
		detail.refresh:SetLabel("Refresh")
		detail.refresh.act = function() draw() end
		rest(detail.refresh)
		draw()
	end)
end

local function fact(i, label, value)
	local f = detail.facts[i]
	f.label:SetText(label)
	f.value:SetText(value)
	f.label:Show()
	f.value:Show()
end

draw = function()
	if not (page and page:IsVisible()) then return end
	local why
	plan, why = WC.AuctionPlan()
	local n, total = 0, 0
	for _, e in ipairs(plan) do
		if e.post then n, total = n + 1, total + e.q * e.p end
	end
	list.header:SetText(("Will post  %s%d|r  %s"):format(C_GREY, n, n > 0 and money(total) or ""))
	local found
	for _, e in ipairs(plan) do if e.key == chosen then found = e end end
	found = found or plan[1]
	chosen = found and found.key

	-- the rows: the posts, then each heading and its group
	local n = { [posts] = 0, [passes] = 0, [fails] = 0 }
	for _, e in ipairs(plan) do
		local l = e.post and posts or e.worth and passes or fails
		n[l] = n[l] + 1
		local b = rowOf(l, n[l])
		b.entry = e
		local each = e.q > 1 and ("x%d, %s each"):format(e.q, money(e.p)) or money(e.p)
		b:SetLines(e.name or e.link, e.post and (C_WHITE .. each .. "|r") or (C_GREY .. e.why .. "|r"))
		b:SetChosen(e.key == chosen)
	end
	local y = posts:Lay(n[posts], 0, 2)
	for _, g in ipairs({ { passesHead, passes }, { failsHead, fails } }) do
		local head, l = g[1], g[2]
		head:SetShown(n[l] > 0)
		if n[l] > 0 then
			head:ClearAllPoints()
			head:SetPoint("TOP", content, "TOP", 0, y - 10)
			y = l:Lay(n[l], y - 34, 2)
		else
			l:Lay(0, y, 2)
		end
	end
	content:SetHeight(math.max(1, -y))

	for _, f in ipairs(detail.facts) do f.label:Hide() f.value:Hide() end
	local e = found
	detail.title:SetShown(e ~= nil)
	detail.state:SetShown(e ~= nil)
	detail.empty:SetShown(e == nil)
	if detail.mark then detail.mark:SetShown(e ~= nil) end
	if not e then
		detail.empty:SetText(why or "Nothing in your bags has an auction price. Scan at the auction house (Auctionator's Full Scan) to price them.")
		return
	end
	detail.title:SetText(e.link)
	if e.post then
		detail.state:SetText(C_GREEN .. (e == plan[1] and "Posts on the next press" or "Posts") .. "|r")
	else
		detail.state:SetText(C_GREY .. "Stays: " .. e.why .. "|r")
	end
	local i = 0
	local function add(label, value) i = i + 1 fact(i, label, value) end
	add("Quantity", C_WHITE .. e.q .. "|r" .. (e.copies > 1 and not e.commodity and (C_GREY .. ("  one of %d copies"):format(e.copies) .. "|r") or ""))
	add("Auction", money(e.p) .. (e.q > 1 and (C_GREY .. " each|r") or ""))
	add("Vendor", e.v > 0 and (money(e.v) .. (e.q > 1 and (C_GREY .. " each|r") or "")) or (C_GREY .. "no vendor buys it|r"))
	add("Deposit", e.deposit and (money(e.deposit) .. C_GREY .. "  back if it sells|r") or (C_GREY .. "known at the house|r"))
	add("Length", C_WHITE .. WC.AuctionLength.Names()[e.length] .. "|r" .. (e.lengthWhy and (C_GREY .. "  " .. e.lengthWhy .. "|r") or ""))
	add("You get", money(nets(e)) .. C_GREY .. ("  after the %d%% cut|r"):format(WC.BagsEval.Cut() * 100 + 0.5))
	local g = gain(e)
	add("Over vendor", g >= 0 and (C_GREEN .. money(g) .. "|r") or (S.BAD .. "-" .. money(-g) .. "|r"))
	local mark = detail.mark
	if mark then
		local mine = WowCompanionBagsDB and WowCompanionBagsDB.marks and WowCompanionBagsDB.marks[e.id]
		if e.post or mine == "auction" then
			mark:SetLabel("Leave out")
			mark.act = function() WC.BagsEval.Mark(e.id, "keep") draw() end
		else
			mark:SetLabel("Include")
			mark.act = function() WC.BagsEval.Mark(e.id, "auction") draw() end
		end
		-- including changes the verdict only: an item the rule turns down stays
		mark:SetEnabled(e.post or mine == "auction" or e.worth)
	end
end

function M:Enable()
	for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "OWNED_AUCTIONS_UPDATED", "QUEST_LOG_UPDATE" }) do
		self:Event(ev, function() draw() end)
	end
	self:On("AUCTION_PLAN_CHANGED", function() draw() end)
end

WC.Companion.AddTab("Auction", function(p)
	page = p
	build(p) -- while hidden, where making frames costs the cursor nothing
	p:HookScript("OnShow", function() draw() end)
end)
