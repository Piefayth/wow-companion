-- The Deals tab in the Companion window: buying (the Auction tab is selling).
-- Three kinds, from the newest replicate scan of each house (WC.Market,
-- Market.lua): the player's faction's ("home") and the neutral one.
--   Below vendor: listings at either house a vendor pays more for than their
--     buyout (price.vendor), per item how many and the whole profit.
--   From vendors: what a vendor sells for less than the home house's lowest
--     listing nets after its cut. Its cost is what Auctionator saw a merchant
--     charge (price.merchant, per item); for an item no merchant of it has
--     been seen, the item database's cost (itemSource), which is per purchase
--     (a stack of 5 vials costs 5 vials), so at least the cost of one: listed
--     only when even that leaves a profit, and said as an upper bound. Only
--     vendors of the player's faction or none, never limited stock. Vendors
--     pins every one selling it on the map and minimap and aims the arrow at
--     the nearest.
--   Between houses: listings at one house under what the other's lowest
--     listing nets after that house's cut (WC.Market.Cut), both ways.
-- An item the game has not loaded has no vendor price yet: it is asked for,
-- and the list fills in as the answers come (the worker, below). A list page:
-- each kind its section, its best SHOWN as rows (a scan finds thousands, and
-- every row is frames the game keeps laying out), the heading counting the
-- rest; the chosen one's numbers beside them;
-- along the foot Buy (secure: buying needs the player's press, WCDealBuy) or
-- Vendors. New scans are taken up as Market saves them (MARKET_SCAN).
if not (WC.Companion and WC.Companion.AddTab) then return end

local S = WC.Style
local M = WC.Module("DealsTab")
local LIST, HEAD = 250, 30
local MIN = 10 -- copper a deal must make per item to be listed
local SHOWN = 40 -- rows a section draws
local C_WHITE, C_GREY, C_GREEN = "|cffffffff", S.GREY, S.GOOD
local function money(c) return C_CurrencyInfo.GetCoinTextureString(math.max(0, math.floor(c))) end
local KINDS = {
	{ key = "vendor", title = "Below vendor" },
	{ key = "shop", title = "From vendors" },
	{ key = "houses", title = "Between houses" },
}
local page, list, content, detail, rows
local sections, byKey, chosen, unknown = {}, {}, nil, 0
local home, neutral -- the scans read
local function clearSections() for _, k in ipairs(KINDS) do sections[k.key] = {} end end
clearSections()

local function font(parent, object, colour)
	local fs = parent:CreateFontString(nil, "OVERLAY", object)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	if colour then fs:SetTextColor(unpack(colour)) end
	return fs
end
local function percent(house) return math.floor(WC.Market.Cut(house) * 100 + 0.5) end

-- The work, spread over frames so scans of 200,000 listings never stall the
-- game: one worker (an OnUpdate, BUDGET ms of a frame at most, resting in a
-- fight) takes each item of either scan once. An item whose vendor price is
-- known is judged then; one the game has not loaded is asked for, at most
-- INFLIGHT at a time, and judged when its answer comes. The list is sorted
-- and drawn at most once a second, only while the tab is shown. It starts as
-- the world loads, so the deals are ready when the tab opens; scans done are
-- kept: reopening the tab on the same scans costs nothing.
local BUDGET, INFLIGHT, PATIENCE = 2, 40, 10 -- ms a frame; loads asked at once; s before one is given up
local todo, waiting, inflight, dirty, unsorted = {}, {}, 0, false, false
local worker = CreateFrame("Frame")
worker:Hide()

-- a scan's listings of an item ("count,buyout,band,owner;...", the buyout
-- the whole stack's) as the stock at each price, the lowest price and all
-- the stock
local function listings(scan, id)
	local raw = scan and scan.items[id]
	if not raw then return nil end
	local at, low, all = {}, nil, 0
	for count, buyout in raw:gmatch("(%d+),(%d+),") do
		count, buyout = tonumber(count), tonumber(buyout)
		if count > 0 and buyout > 0 then
			local each = math.floor(buyout / count)
			at[each] = (at[each] or 0) + count
			all = all + count
			if not low or each < low then low = each end
		end
	end
	if low then return at, low, all end
end
-- the stock at most limit each as tiers, cheapest first: a tier is all the
-- stock at one price, what one press of Buy takes
local function tiersUnder(at, limit)
	local tiers, n, cost = {}, 0, 0
	for each, count in pairs(at) do
		if each <= limit then
			tiers[#tiers + 1] = { each = each, n = count }
			n, cost = n + count, cost + each * count
		end
	end
	if n == 0 then return nil end
	table.sort(tiers, function(a, b) return a.each < b.each end)
	return tiers, n, cost
end

-- the vendors one can buy an item from: of the player's faction or none,
-- never limited stock, each { npc, cost (per purchase), name, spawns }
local npcs = {}
local function vendorsOf(id)
	local src = WC.Use("itemSource")
	local all = src and src.sources and src.sources(id)
	if not all then return nil end
	local mine = UnitFactionGroup("player") == "Horde" and "H" or "A"
	local out
	for _, s in ipairs(all) do
		if s.type == "vendor" and not s.limited and s.npc and s.cost then
			local n = npcs[s.npc]
			if n == nil then n = (src.npc and src.npc(s.npc)) or false npcs[s.npc] = n end
			if n and (n.faction == nil or n.faction == mine) then
				out = out or {}
				out[#out + 1] = { npc = s.npc, cost = s.cost, name = n.name, spawns = n.spawns }
			end
		end
	end
	return out
end

local function add(e)
	byKey[e.key] = e
	local sec = sections[e.kind]
	sec[#sec + 1] = e
	dirty, unsorted = true, true
end

local function judge(id, v)
	local name, link = C_Item.GetItemInfo(id)
	link = link or name
	local here, hereLow, hereAll = listings(home, id)
	local there, thereLow = listings(neutral, id)
	-- below vendor, at either house
	if v > 0 then
		for _, h in ipairs({ { home, here }, { neutral, there } }) do
			if h[2] then
				local tiers, n, cost = tiersUnder(h[2], v - MIN)
				if tiers then
					add({ kind = "vendor", key = "vendor:" .. h[1].house .. ":" .. id, id = id, name = name, link = link,
						house = h[1].house, taken = h[1].taken, tiers = tiers, tier = 1, n = n, cost = cost,
						vendor = v, limit = v - MIN, gain = n * v - cost })
				end
			end
		end
	end
	-- from vendors, sold at home
	if here then
		local net = math.floor(hereLow * (1 - WC.Market.Cut(home.house)))
		local price = WC.Use("price")
		local exact = price and price.merchant and price.merchant(id)
		local vendors = (exact or net > MIN) and vendorsOf(id)
		if vendors then
			local cost = exact
			if not cost then
				for _, s in ipairs(vendors) do cost = math.min(cost or s.cost, s.cost) end
			end
			if net - cost >= MIN then
				add({ kind = "shop", key = "shop:" .. id, id = id, name = name, link = link, cost = cost,
					exact = exact ~= nil, sells = hereLow, listed = here[hereLow], total = hereAll, net = net,
					gain = net - cost, vendors = vendors, taken = home.taken })
			end
		end
	end
	-- between houses, both ways
	if here and there then
		for _, w in ipairs({ { neutral, there, home, hereLow }, { home, here, neutral, thereLow } }) do
			local from, listed, to, low = w[1], w[2], w[3], w[4]
			local net = math.floor(low * (1 - WC.Market.Cut(to.house)))
			local tiers, n, cost = tiersUnder(listed, net - MIN)
			if tiers then
				add({ kind = "houses", key = "houses:" .. from.house .. ":" .. id, id = id, name = name, link = link,
					house = from.house, to = to.house, taken = math.min(from.taken, to.taken), tiers = tiers,
					tier = 1, n = n, cost = cost, sells = low, net = net, limit = net - MIN, gain = n * net - cost })
			end
		end
	end
end

local function step()
	if InCombatLockdown() then return end
	local price = WC.Use("price")
	local now = GetTime()
	for id, at in pairs(waiting) do
		if now - at > PATIENCE then waiting[id], inflight, unknown = nil, inflight - 1, unknown - 1 dirty = true end
	end
	local stop = debugprofilestop() + BUDGET
	while #todo > 0 and debugprofilestop() < stop do
		local id = todo[#todo]
		local v = price and price.vendor(id)
		if v ~= nil then
			todo[#todo] = nil
			judge(id, v)
		elseif inflight < INFLIGHT then
			todo[#todo] = nil
			waiting[id], inflight, unknown = now, inflight + 1, unknown + 1
			C_Item.RequestLoadItemDataByID(id)
		else
			break
		end
	end
	if #todo == 0 and inflight == 0 then worker:Hide() dirty = true end
end

-- the progress bar, kept by the worker every frame it runs (cheap: a value
-- and a line), shown while there is work and gone when it is done
local total, bar = 0, nil
local function progress()
	if not bar then return end
	local left = #todo + unknown
	bar:SetShown(left > 0 and total > 0)
	if left > 0 and total > 0 then
		bar.fill:SetValue(total - left)
		bar.text:SetText(("Checking %s of %s items"):format(BreakUpLargeNumbers(total - left), BreakUpLargeNumbers(total)))
	end
end

local draw, drawDetail, lastDraw = nil, nil, 0
worker:SetScript("OnUpdate", function()
	step()
	progress()
	if dirty and GetTime() - lastDraw >= 1 then draw() end
end)

-- an answer for an item we asked about: back on the worker's pile, judged next
local function loaded(id, ok)
	if not waiting[id] then return end
	waiting[id], inflight, unknown = nil, inflight - 1, unknown - 1
	if ok then todo[#todo + 1] = id end
	worker:Show()
end

-- the newest scans, started over only when one is new
local why
local function check()
	why = nil
	if not WC.Market then
		why = "Deals need WoW Companion: Market, which saves the scans."
		draw()
		return
	end
	local h, n = WC.Market.Latest(WC.Market.Home()), WC.Market.Latest(WC.Market.Neutral())
	if not (h or n) then
		why = "No scan saved yet. At the auction house, run Auctionator's Full Scan with Replicate Scan on."
	end
	if h == home and n == neutral then draw() return end
	home, neutral = h, n
	clearSections()
	byKey, waiting, inflight, unknown, todo = {}, {}, 0, 0, {}
	local seen = {}
	for _, s in ipairs({ h or {}, n or {} }) do
		for id in pairs(s.items or {}) do
			if not seen[id] then seen[id] = true todo[#todo + 1] = id end
		end
	end
	total = #todo
	if bar then bar.fill:SetMinMaxValues(0, math.max(1, total)) end
	worker:Show()
	draw()
end

-- The press on Buy: the chosen deal's next tier, at the house it is listed
-- at, one press a tier. A commodity (the house's own word, its item key) is
-- bought cheapest first, so asking for a tier's count buys that tier: the
-- press asks the house's price (StartCommoditiesPurchase, the press's own),
-- and when the price comes it is bought only if each is still within the
-- deal's limit, as the tab showed; dearer, nothing is bought and it says why.
-- Then the next tier is shown for the next press. Anything else needs its
-- listing found by a search, which our code never sends (AuctionSearch.lua).
local buying -- { e, tier } while the house is pricing or buying a tier
local function tierDone(e, said)
	buying = nil
	if said then WC.Say(said) end
	e.tier = e.tier + 1
	draw()
end
local events = CreateFrame("Frame")
for _, ev in ipairs({ "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED",
	"COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_CLOSED" }) do
	events:RegisterEvent(ev)
end
events:SetScript("OnEvent", function(_, ev, _, paid)
	if not buying then return end
	local e, t = buying.e, buying.tier
	local name = e.link or e.name or ("item " .. e.id)
	if ev == "AUCTION_HOUSE_CLOSED" then
		buying = nil
		draw()
	elseif ev == "COMMODITY_PRICE_UPDATED" and not buying.asked then
		buying.asked = true
		if paid / t.n <= e.limit then
			C_AuctionHouse.ConfirmCommoditiesPurchase(e.id, t.n)
			buying.total = paid
		else
			C_AuctionHouse.CancelCommoditiesPurchase()
			tierDone(e, ("%s x%d now costs %s (%s each): no longer a deal, not bought."):format(
				name, t.n, money(paid), money(paid / t.n)))
		end
	elseif ev == "COMMODITY_PRICE_UNAVAILABLE" then
		tierDone(e, ("%s x%d: not that many listed any more, not bought."):format(name, t.n))
	elseif ev == "COMMODITY_PURCHASE_SUCCEEDED" then
		tierDone(e, ("Bought %s x%d for %s; it comes by mail."):format(name, t.n, money(buying.total or 0)))
	elseif ev == "COMMODITY_PURCHASE_FAILED" then
		tierDone(e, ("Buying %s x%d failed; skipped."):format(name, t.n))
	end
end)

function WCDealBuy()
	local e = chosen and byKey[chosen]
	if not (e and e.tiers) then WC.Say("Pick an auction deal in the Deals tab first.") return end
	if buying then WC.Say("Still buying the last one.") return end
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		WC.Say(("Open the %s auction house first."):format(e.house))
		return
	end
	if WC.Market.Open() ~= e.house then
		WC.Say(("That one is listed at the %s auction house."):format(e.house))
		return
	end
	local t = e.tiers[e.tier]
	if not t then WC.Say("Every listing of that deal has been tried.") return end
	local info = C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(e.id))
	if not info then
		WC.Say("The auction house is still loading that item; press again.")
		return
	end
	if not info.isCommodity then
		WC.Say(("%s is not a commodity: Buy cannot buy it yet."):format(e.link or e.name or e.id))
		return
	end
	buying = { e = e, tier = t }
	C_AuctionHouse.StartCommoditiesPurchase(e.id, t.n)
	draw()
end

-- a From vendors deal's vendors: every spawn, and the nearest by the nav
-- capability's yards (the same continent only)
local function spots(e)
	local nav = WC.Use("nav")
	local hc, ha, hb
	if nav and nav.here then hc, ha, hb = nav.here() end
	local out, near, best = {}, nil, nil
	for _, v in ipairs(e.vendors) do
		for _, sp in ipairs(v.spawns or {}) do
			local p = { map = sp.map, x = sp.x, y = sp.y, f = sp.f, name = v.name or ("NPC " .. v.npc) }
			out[#out + 1] = p
			local c, a, b
			if hc and nav.world then c, a, b = nav.world(sp.map, sp.x, sp.y, sp.f) end
			if c and c == hc then
				local d = math.sqrt((a - ha) ^ 2 + (b - hb) ^ 2)
				if not best or d < best then near, best = p, d end
			end
		end
	end
	return out, near, best
end
local function yards(d) return d >= 1000 and ("%.1f km"):format(d / 1000) or ("%d yd"):format(d) end

local function showVendors()
	local e = chosen and byKey[chosen]
	if not (e and e.vendors) then return end
	local pins = WC.Use("pins")
	if not pins then WC.Say("Pinning vendors needs a pins addon (WoW Companion: Pins or Polestar).") return end
	local all, near, d = spots(e)
	local label = e.name or ("item " .. e.id)
	local points = {}
	for _, p in ipairs(all) do
		points[#points + 1] = { map = p.map, x = p.x, y = p.y, f = p.f, label = p.name .. ": " .. label }
	end
	pins.set("deals", points)
	local nav = WC.Use("nav")
	if near and nav and nav.aim and nav.aim(near.map, near.x, near.y, near.name .. ": " .. label) then
		WC.Say(("%d vendors of %s pinned on the map; the arrow points to %s, %s."):format(#all, label, near.name, yards(d)))
	else
		WC.Say(("%d vendors of %s pinned on the map; none on this continent."):format(#all, label))
	end
end

-- only the lit row and the details change
local function choose(key)
	if chosen == key then return end
	chosen = key
	for _, b in ipairs(rows.rows) do b:SetChosen(b.entry ~= nil and b.entry.key == key) end
	drawDetail()
end
local function rowOf(i)
	local b = rows:Row(i)
	if b.wired then return b end
	b.wired = true
	b:SetScript("OnEnter", function(self) if self.entry then choose(self.entry.key) end end)
	b:SetScript("OnClick", function(self) if self.entry then choose(self.entry.key) end end)
	WC.MarkFocusable(b)
	return b
end

local heads = {} -- per kind { title, note }: its heading in the list, the note when it is empty
local HEAD_H, NOTE_GAP = 24, 6
local function build(p)
	local parts = S.ListPage(p, LIST, HEAD, function() draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	rows = S.List(content)
	for _, k in ipairs(KINDS) do
		local h = { title = font(content, "GameFontNormal", S.LABEL), note = font(content, "GameFontHighlightSmall", S.DIM) }
		h.title:SetWordWrap(false)
		heads[k.key] = h
	end

	detail.title = font(detail, "GameFontNormalLarge", S.NAME_LIT)
	detail.title:SetPoint("TOPLEFT", 0, -4)
	detail.title:SetPoint("RIGHT", -4, 0)
	detail.title:SetMaxLines(2)
	detail.state = font(detail, "GameFontHighlight")
	detail.state:SetPoint("TOPLEFT", detail.title, "BOTTOMLEFT", 0, -6)
	detail.state:SetPoint("RIGHT", -4, 0)
	detail.facts = {}
	for i = 1, 6 do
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

	-- the progress bar above the buttons: bronze fill in the bark rim
	bar = CreateFrame("Frame", nil, detail)
	bar:SetPoint("BOTTOMLEFT", 2, 44)
	bar:SetPoint("BOTTOMRIGHT", -6, 44)
	bar:SetHeight(20)
	bar.fill = CreateFrame("StatusBar", nil, bar)
	bar.fill:SetAllPoints()
	bar.fill:SetStatusBarTexture("Interface/TargetingFrame/UI-StatusBar")
	bar.fill:SetStatusBarColor(unpack(S.BRONZE))
	bar.fill:SetMinMaxValues(0, math.max(1, total))
	local back = bar.fill:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0, 0, 0, 0.45)
	local rim = CreateFrame("Frame", nil, bar)
	rim:SetAllPoints()
	rim:SetFrameLevel(bar.fill:GetFrameLevel() + 2)
	S.BarkRim(rim, -1, -1, -1, -1)
	bar.text = font(rim, "GameFontHighlightSmall")
	bar.text:SetPoint("CENTER")
	bar.text:SetJustifyH("CENTER")
	progress()

	-- Vendors (plain) and Buy (secure) share the foot's first place: a deal
	-- is bought at a vendor or at a house, never both
	local function place(b)
		b:SetPoint("BOTTOMLEFT", -2, 0)
		WC.MarkFocusable(b)
	end
	detail.vendors = S.Button(detail)
	detail.vendors:SetLabel("Vendors")
	detail.vendors:SetScript("OnClick", showVendors)
	place(detail.vendors)
	-- Buy: a secure macro button (built out of combat; stowed in a fight with
	-- the window's other secure buttons, Stow.lua), cross bound to it while
	-- the cursor is on it
	WC.AfterCombat(function()
		local b = S.Button(detail, "WCDealBuyButton", "SecureActionButtonTemplate")
		b:SetLabel("Buy")
		b:SetAttribute("type", "macro")
		b:SetAttribute("macrotext", "/run WCDealBuy()")
		b:RegisterForClicks("AnyDown")
		WC.CrossPress(b)
		place(b)
		detail.buy = b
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
local function ago(taken)
	local mins = math.floor((time() - taken) / 60)
	return mins < 60 and (mins .. " min ago") or mins < 1440 and (math.floor(mins / 60) .. " h ago")
		or (math.floor(mins / 1440) .. " days ago")
end
local function nextTier(e)
	local t = e.tiers[e.tier]
	if t and buying and buying.e == e then
		return C_WHITE .. ("Buying %d at %s each..."):format(t.n, money(t.each)) .. "|r"
	elseif t then
		return C_WHITE .. ("%d at %s each"):format(t.n, money(t.each)) .. "|r"
			.. C_GREY .. ("  price %d of %d|r"):format(e.tier, #e.tiers)
	end
	return C_GREY .. "every price tried|r"
end

-- what a section says when it is empty
local function emptyNote(kind, left)
	if why then return kind == "vendor" and why or "" end
	if kind == "shop" then
		if not home then return "Needs a scan of the " .. UnitFactionGroup("player") .. " house." end
		if not WC.Use("itemSource") then return "Needs an item database addon (such as Polestar) for what vendors sell." end
	elseif kind == "houses" then
		if not neutral then return "Needs a replicate scan at a neutral house (Booty Bay, Gadgetzan, Everlook)." end
		if not home then return "Needs a scan of the " .. UnitFactionGroup("player") .. " house." end
	end
	return left > 0 and "Nothing yet; still checking." or "Nothing on the newest scans."
end

local function rowLines(e)
	local name = e.name or ("item " .. e.id)
	if e.kind == "shop" then
		return name, C_GREEN .. (e.exact and "+" or "at least +") .. money(e.gain) .. "|r" .. C_GREY .. " each|r"
	elseif e.kind == "houses" then
		return name, C_GREEN .. "+" .. money(e.gain) .. "|r" .. C_GREY .. (" for %d, %s to %s|r"):format(e.n, e.house, e.to)
	end
	return name, C_GREEN .. "+" .. money(e.gain) .. "|r" .. C_GREY .. (" for %d, %s|r"):format(e.n, e.house)
end

draw = function()
	if not (page and page:IsVisible()) then return end
	if not list then build(page) end
	lastDraw, dirty = GetTime(), false
	local left = #todo + unknown
	local count = 0
	for _, k in ipairs(KINDS) do
		local sec = sections[k.key]
		count = count + #sec
		if unsorted then
			table.sort(sec, function(a, b)
				if a.gain ~= b.gain then return a.gain > b.gain end
				return a.key < b.key
			end)
		end
	end
	unsorted = false
	local head = ("Deals  %s%d|r"):format(C_GREY, count)
	if left > 0 then head = head .. ("  %s%d to check|r"):format(C_GREY, left) end
	list.header:SetText(head)

	-- the rows, section by section, each section's heading in the room above
	-- its first row (an empty section's heading and note add to the next's)
	local found = chosen and byKey[chosen]
	if not found then
		for _, k in ipairs(KINDS) do found = found or sections[k.key][1] end
	end
	chosen = found and found.key
	local i, room, pending, prevRow = 0, {}, 0, nil
	local w = math.max(1, content:GetWidth() - 22)
	for _, k in ipairs(KINDS) do
		local sec, h = sections[k.key], heads[k.key]
		local showing = math.min(#sec, SHOWN)
		h.title:SetText(k.title .. C_GREY .. "  " .. (#sec > SHOWN
			and ("best %d of %s"):format(SHOWN, BreakUpLargeNumbers(#sec)) or #sec) .. "|r")
		h.title:ClearAllPoints()
		if prevRow then h.title:SetPoint("TOPLEFT", prevRow, "BOTTOMLEFT", 14, -NOTE_GAP - pending)
		else h.title:SetPoint("TOPLEFT", content, "TOPLEFT", 14, -NOTE_GAP - pending) end
		pending = pending + HEAD_H
		h.note:SetShown(#sec == 0)
		if #sec == 0 then
			h.note:SetWidth(w)
			h.note:SetText(emptyNote(k.key, left))
			h.note:ClearAllPoints()
			h.note:SetPoint("TOPLEFT", h.title, "BOTTOMLEFT", 0, -4)
			pending = pending + h.note:GetStringHeight() + 10
		end
		for j = 1, showing do
			local e = sec[j]
			i = i + 1
			local b = rowOf(i)
			b.entry = e
			b:SetLines(rowLines(e))
			b:SetChosen(e == found)
			room[i] = pending
			pending = 0
			prevRow = b
		end
	end
	content:SetHeight(math.max(1, -rows:Lay(i, 0, 2, room) + pending))
	drawDetail()
end

drawDetail = function()
	local left = #todo + unknown
	for _, f in ipairs(detail.facts) do f.label:Hide() f.value:Hide() end
	local e = chosen and byKey[chosen]
	detail.title:SetShown(e ~= nil)
	detail.state:SetShown(e ~= nil)
	detail.empty:SetShown(e == nil)
	detail.vendors:SetShown(e ~= nil and e.kind == "shop")
	-- a secure button: shown or hidden only out of a fight
	if detail.buy and not InCombatLockdown() then detail.buy:SetShown(e ~= nil and e.kind ~= "shop") end
	if not e then
		detail.empty:SetText(why or (left > 0 and "No deals yet; still checking." or "No deals on the newest scans."))
		return
	end
	detail.title:SetText(e.link or e.name or ("item " .. e.id))
	if e.kind == "vendor" then
		detail.state:SetText(C_GREY .. ("Buy it at the %s house, sell it to any vendor|r"):format(e.house))
		fact(1, "Next", nextTier(e))
		fact(2, "Below vendor", C_WHITE .. e.n .. "|r" .. C_GREY .. "  for " .. money(e.cost) .. ", from " .. money(e.tiers[1].each) .. " each|r")
		fact(3, "Vendor pays", money(e.n * e.vendor) .. C_GREY .. "  " .. money(e.vendor) .. " each|r")
		fact(4, "You make", C_GREEN .. money(e.gain) .. "|r")
		fact(5, "Scanned", C_WHITE .. ago(e.taken) .. "|r" .. C_GREY .. "  listings may be gone|r")
	elseif e.kind == "houses" then
		detail.state:SetText(C_GREY .. ("Buy it at the %s house, sell it at the %s house|r"):format(e.house, e.to))
		fact(1, "Next", nextTier(e))
		fact(2, "Under", C_WHITE .. e.n .. "|r" .. C_GREY .. "  for " .. money(e.cost) .. ", from " .. money(e.tiers[1].each) .. " each|r")
		fact(3, "Sells for", money(e.sells) .. C_GREY .. ("  each at %s, its lowest; nets %s after its %d%%|r"):format(
			e.to, money(e.net), percent(e.to)))
		fact(4, "You make", C_GREEN .. money(e.gain) .. "|r" .. C_GREY .. "  if all sell at that, before the deposit|r")
		fact(5, "Scanned", C_WHITE .. ago(e.taken) .. "|r" .. C_GREY .. "  the older of the two scans|r")
	else
		detail.state:SetText(C_GREY .. ("Buy it from a vendor, sell it at the %s house|r"):format(home.house))
		local _, near, d = spots(e)
		local names = {}
		for j, v in ipairs(e.vendors) do if j <= 3 then names[#names + 1] = v.name or ("NPC " .. v.npc) end end
		local more = #e.vendors > 3 and (" and %d more"):format(#e.vendors - 3) or ""
		fact(1, "Nearest", near and (C_WHITE .. near.name .. "|r" .. C_GREY .. "  " .. yards(d) .. "|r")
			or (C_GREY .. "none on this continent|r"))
		fact(2, "Vendors", C_WHITE .. table.concat(names, ", ") .. "|r" .. C_GREY .. more .. "|r")
		fact(3, "Costs", e.exact and (money(e.cost) .. C_GREY .. "  each, seen at a merchant|r")
			or (money(e.cost) .. C_GREY .. "  a purchase at most; not seen at a merchant yet|r"))
		fact(4, "Sells for", money(e.sells) .. C_GREY .. ("  each, the lowest (%d of %d listed)|r"):format(e.listed, e.total))
		fact(5, "You make", C_GREEN .. (e.exact and "" or "at least ") .. money(e.gain) .. "|r"
			.. C_GREY .. ("  each after the %d%%, before the deposit|r"):format(percent(home.house)))
		fact(6, "Scanned", C_WHITE .. ago(e.taken) .. "|r")
	end
	if detail.buy and e.tiers then
		local t = e.tiers[e.tier]
		detail.buy:SetLabel(t and ("Buy %d"):format(t.n) or "Buy")
	end
end

function M:Enable()
	self:Event("ITEM_DATA_LOAD_RESULT", function(_, id, ok) loaded(id, ok) end)
	self:On("MARKET_SCAN", function() check() end)
	self:Event("PLAYER_ENTERING_WORLD", function() check() end)
end

WC.Companion.AddTab("Deals", function(p)
	page = p
	p:HookScript("OnShow", function() check() end)
end)
