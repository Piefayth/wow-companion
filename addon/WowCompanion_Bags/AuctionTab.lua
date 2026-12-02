-- The Auction tab in the Companion window (with the Agent loaded): what is
-- worth posting now, read again whenever the bags, the house or the player's
-- terms change (WC.AuctionPlan, AuctionPost.lua), and what is not and why. A
-- list page (WC.Style.ListPage): the advised posts, then what is left out though
-- its price passes (Include advises it), then what the price turns down, down
-- the left; the chosen item's numbers beside them. The pad (WindowKeys.lua):
-- Square posts the chosen item, advised or not, unless the house cannot take it
-- (a secure button: posting needs the player's press); Triangle's menu has
-- Leave out / Include (the player's mark, WC.BagsEval.Mark) and Refresh (prices
-- change with a scan, which sends no event we hear). The terms are the settings
-- page's Auction rows.
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local M = WC.Module("AuctionTab")
local LIST, HEAD = 250, 30
local money = WC.AuctionMoney
local page, list, content, detail, posts, passes, fails, passesHead, failsHead
local plan, chosen, chosenRow, chosenEntry = {}, nil, nil, nil
local POST = "WCAuctionPostButton"
local postButton = CreateFrame("Button", POST, UIParent, "SecureActionButtonTemplate")
postButton:SetAttribute("type", "macro")
postButton:SetAttribute("macrotext", "/run WCAuctionPost(WCAuctionTabChosen())")
postButton:RegisterForClicks("AnyDown")

local draw
function WCAuctionTabChosen() return chosenEntry and chosenEntry.key end
local function choose(key) if chosen ~= key then chosen = key draw() end end
local function pick(e) choose(e.key) end

-- the whole post if it sells: what it brings after the cut (the deposit comes
-- back), and over vendoring it
local function nets(e) return e.q * e.p * (1 - WC.BagsEval.Cut()) end
local function gain(e) return nets(e) - e.q * e.v end

local function build(p)
	local parts = S.ListPage(p, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	posts, passes, fails = S.List(content, pick), S.List(content, pick), S.List(content, pick)
	passesHead = S.Heading(content)
	passesHead:SetText("Left out, price passes")
	failsHead = S.Heading(content)
	failsHead:SetText("Price too low")

	S.DetailHead(detail)
	S.DetailFacts(detail, 8, function(label, i)
		label:SetPoint("TOPLEFT", detail.state, "BOTTOMLEFT", 0, -14 - (i - 1) * 21)
	end)
end

draw = function()
	if not (page and page:IsVisible()) then return end
	local why
	plan, why = WC.AuctionPlan()
	local n, total = 0, 0
	for _, e in ipairs(plan) do
		if e.post then n, total = n + 1, total + e.q * e.p end
	end
	list.header:SetText(("Worth posting  %s%d|r  %s"):format(S.GREY, n, n > 0 and money(total) or ""))
	local found
	for _, e in ipairs(plan) do if e.key == chosen then found = e end end
	found = found or plan[1]
	chosen = found and found.key
	chosenRow, chosenEntry = nil, found

	-- the rows: the posts, then each heading and its group
	local n = { [posts] = 0, [passes] = 0, [fails] = 0 }
	for _, e in ipairs(plan) do
		local l = e.post and posts or e.worth and passes or fails
		n[l] = n[l] + 1
		local b = l:Row(n[l])
		b.entry = e
		local each = e.q > 1 and ("x%d, %s each"):format(e.q, money(e.p)) or money(e.p)
		b:SetLines(e.name or e.link, e.post and (S.WHITE .. each .. "|r") or (S.GREY .. e.why .. "|r"))
		b:SetChosen(e.key == chosen)
		if e.key == chosen then chosenRow = b end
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

	detail:HideFacts()
	local e = found
	detail:ShowHead(e ~= nil)
	if not e then
		detail.empty:SetText(why or "Nothing in your bags has an auction price. Scan at the auction house (Auctionator's Full Scan) to price them.")
		return
	end
	detail.title:SetText(e.link)
	if e.post then
		detail.state:SetText(S.GOOD .. "Worth posting|r")
	elseif e.blocked then
		detail.state:SetText(S.BAD .. "Can't post: " .. e.blocked .. "|r")
	else
		detail.state:SetText(S.GREY .. "Not advised: " .. e.why .. "|r")
	end
	local i = 0
	local function add(label, value) i = i + 1 detail:Fact(i, label, value) end
	add("Quantity", S.WHITE .. e.q .. "|r" .. (e.copies > 1 and not e.commodity and (S.GREY .. ("  one of %d copies"):format(e.copies) .. "|r") or ""))
	add("Auction", money(e.p) .. (e.q > 1 and (S.GREY .. " each|r") or ""))
	add("Vendor", e.v > 0 and (money(e.v) .. (e.q > 1 and (S.GREY .. " each|r") or "")) or (S.GREY .. "no vendor buys it|r"))
	add("Deposit", e.deposit and (money(e.deposit) .. S.GREY .. "  back if it sells|r") or (S.GREY .. "known at the house|r"))
	add("Length", S.WHITE .. WC.Trade.Lengths()[e.length] .. "|r" .. (e.lengthWhy and (S.GREY .. "  " .. e.lengthWhy .. "|r") or ""))
	add("You get", money(nets(e)) .. S.GREY .. ("  after the %d%% cut|r"):format(WC.BagsEval.Cut() * 100 + 0.5))
	local g = gain(e)
	add("Over vendor", g >= 0 and (S.GOOD .. money(g) .. "|r") or (S.BAD .. "-" .. money(-g) .. "|r"))
end

-- Triangle: the chosen item's mark, and Refresh
local function menu()
	local out = {}
	local e = chosenEntry
	if e then
		local mine = WowCompanionBagsDB and WowCompanionBagsDB.marks and WowCompanionBagsDB.marks[e.id]
		if e.post or mine == "auction" then
			out[#out + 1] = { "Leave out", function() WC.BagsEval.Mark(e.id, "keep") draw() end }
		elseif e.worth then -- including changes the verdict only: an item the rule turns down stays
			out[#out + 1] = { "Include", function() WC.BagsEval.Mark(e.id, "auction") draw() end }
		end
	end
	out[#out + 1] = { "Refresh", function() draw() end }
	return out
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
	p.pad = {
		spot = detail,
		squareButton = function() return chosenEntry and not chosenEntry.blocked and POST or nil end,
		squareLabel = function()
			local e = chosenEntry
			if not e or e.blocked then return nil end
			return e.post and "Post" or "Post anyway"
		end,
		menu = menu,
		first = function() return chosenRow end,
	}
	p:HookScript("OnShow", function() draw() end)
end)
