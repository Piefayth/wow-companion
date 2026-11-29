-- Throwaway: the six auction house trials of docs/proposals/ah-trading.md, on the
-- level 1 that trades the fund. One press, WCTrial(item, limit, high, wall), walks
-- them: at the house, buy 3 (the deposit asked first), post 1 at an odd-copper
-- price, cancel it, post a wall of 2 single units; at a mailbox, read the invoices
-- and take the money from code. Everything seen goes to WowCompanionAgentDB.ahTrial
-- (a recorder, through reloads); WCTrialText() is the read. Removed once read.
-- Addon code, not a module: agent code's sandbox refuses C_AuctionHouse and C_Mail.

local function key()
	local n, r = UnitFullName('player')
	return (n or '?') .. '-' .. (r or '?')
end
local function S()
	if not WowCompanionAgentDB then return end
	WowCompanionAgentDB.ahTrial = WowCompanionAgentDB.ahTrial or {}
	return WowCompanionAgentDB.ahTrial[key()]
end
local function log(fmt, ...)
	local s = S()
	if not s then return end
	local text = fmt:format(...)
	s.log[#s.log + 1] = date('%H:%M:%S') .. ' ' .. text
	WC.Say('Trial: ' .. text)
end
local function bagCount(id) return C_Item.GetItemCount(id, false) end
local function inbox() local n, total = GetInboxNumItems() return n, total end
local function ahOpen() return AuctionHouseFrame and AuctionHouseFrame:IsShown() end
local function owned(why)
	local s = S()
	local parts = {}
	for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if a then
			parts[#parts + 1] = ('%d:%s x%d buyout %s left %s status %s'):format(a.auctionID, tostring(a.itemKey and a.itemKey.itemID),
				a.quantity or 0, tostring(a.buyoutAmount), tostring(a.timeLeftSeconds), tostring(a.status))
		end
	end
	log('owned (%s): %s', why, #parts > 0 and table.concat(parts, '; ') or 'none')
end
-- after a press the code goes on from a timer: no hardware event behind it
local function later(fn) C_Timer.After(0.5, fn) end
local function bagSlot(id)
	for bag = 0, 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID == id then return ItemLocation:CreateFromBagAndSlot(bag, slot) end
		end
	end
end
-- where a unit went (bags or mail) after a buy or a cancel, watched 90 s
local function watchWhere(what)
	local s = S()
	s.where = { what = what, at = GetTime(), bags = bagCount(s.item), mail = select(2, inbox()), pending = HasNewMail() }
end

local function mailStep()
	local s = S()
	later(function()
		local n = inbox()
		log('mailbox: %d mails', n)
		for i = 1, n do
			local _, _, sender, subject, money, cod, _, items = GetInboxHeaderInfo(i)
			log('mail %d from %s "%s" money %d items %s', i, tostring(sender), tostring(subject), money or 0, tostring(items))
			local inv = { GetInboxInvoiceInfo(i) }
			if inv[1] then
				log('  invoice: type %s item %s buyer %s bid %s buyout %s deposit %s cut %s delay %s count %s',
					tostring(inv[1]), tostring(inv[2]), tostring(inv[3]), tostring(inv[4]), tostring(inv[5]), tostring(inv[6]),
					tostring(inv[7]), tostring(inv[8]), tostring(inv[11]))
			end
		end
		for i = n, 1, -1 do
			local money = select(5, GetInboxHeaderInfo(i))
			if money and money > 0 then
				local before = GetMoney()
				local ok, err = pcall(TakeInboxMoney, i)
				log('TakeInboxMoney(%d) from a timer: %s %s', i, ok and 'called' or 'error', tostring(err or ''))
				C_Timer.After(2, function() log('money after: +%d copper', GetMoney() - before) end)
				return
			end
		end
		log('no mail with money left')
	end)
end

local steps = {}
steps[1] = function(s)
	for len = 1, 3 do
		log('deposit for 1 at length %d: %s', len, tostring(C_AuctionHouse.CalculateCommodityDeposit(s.item, len, 1)))
	end
	log('deposit for 3 at length 1: %s', tostring(C_AuctionHouse.CalculateCommodityDeposit(s.item, 1, 3)))
	s.buying = true
	C_AuctionHouse.StartCommoditiesPurchase(s.item, 3)
	log('buying 3 of item %d, at most %d each', s.item, s.limit)
end
steps[2] = function(s)
	local loc = bagSlot(s.item)
	if not loc then log('no item %d in the bags: take it from the mail first', s.item); return true end
	s.money = GetMoney()
	local warn = C_AuctionHouse.PostCommodity(loc, 1, 1, s.high)
	log('posted 1 at %d copper each (12 h); price warning %s', s.high, tostring(warn))
	if warn then return true end
end
steps[3] = function(s)
	if not s.cancelID then log('no listing to cancel yet'); return true end
	log('cancel cost for %d: %s', s.cancelID, tostring(C_AuctionHouse.GetCancelCost(s.cancelID)))
	s.money = GetMoney()
	C_AuctionHouse.CancelAuction(s.cancelID)
	watchWhere('cancel')
end
local function wall(s)
	local loc = bagSlot(s.item)
	if not loc then log('no item %d in the bags for the wall', s.item); return true end
	s.money = GetMoney()
	local warn = C_AuctionHouse.PostCommodity(loc, 3, 1, s.wall)
	log('wall: posted 1 at %d copper (48 h); price warning %s', s.wall, tostring(warn))
	if warn then return true end
end
steps[4], steps[5] = wall, wall

function WCTrial(item, limit, high, wall)
	local all = WowCompanionAgentDB
	all.ahTrial = all.ahTrial or {}
	local s = S()
	if not s then
		if not (item and limit and high and wall) then return WC.Say('Trial: no item given') end
		s = { item = item, limit = limit, high = high, wall = wall, step = 1, log = {} }
		all.ahTrial[key()] = s
		log('started on %s, level %d, taintLog %s', key(), UnitLevel('player'), tostring(GetCVar('taintLog')))
	end
	if MailFrame and MailFrame:IsShown() then return mailStep() end
	if not ahOpen() then return WC.Say('Trial: open the auction house (or a mailbox) first') end
	local fn = steps[s.step]
	if not fn then owned('asked'); return C_AuctionHouse.QueryOwnedAuctions({}) end
	local stay = fn(s)
	if not stay then s.step = s.step + 1 end
end

function WCTrialText()
	local out = {}
	for who, s in pairs(WowCompanionAgentDB.ahTrial or {}) do
		out[#out + 1] = ('== %s step %d item %d =='):format(who, s.step, s.item)
		for _, l in ipairs(s.log) do out[#out + 1] = l end
	end
	return table.concat(out, '\n')
end

do
	local frame, handlers = CreateFrame('Frame'), {}
	local function on(event, fn) handlers[event] = fn; frame:RegisterEvent(event) end
	frame:SetScript('OnEvent', function(_, event, ...) if S() then handlers[event](event, ...) end end)
	on('COMMODITY_PRICE_UPDATED', function(_, unit, total)
		local s = S()
		if not s.buying then return end
		s.buying = nil
		log('quote: %d each, %d total', unit, total)
		if unit <= s.limit then
			s.money = GetMoney()
			C_AuctionHouse.ConfirmCommoditiesPurchase(s.item, 3)
		else
			C_AuctionHouse.CancelCommoditiesPurchase()
			log('over the limit: cancelled; press again later')
			s.step = 1
		end
	end)
	on('COMMODITY_PRICE_UNAVAILABLE', function() log('price unavailable'); S().step = 1 end)
	on('COMMODITY_PURCHASE_SUCCEEDED', function()
		local s = S()
		log('bought; money -%d', (s.money or GetMoney()) - GetMoney())
		watchWhere('buy')
	end)
	on('COMMODITY_PURCHASE_FAILED', function() log('purchase failed'); S().step = 1 end)
	on('COMMODITY_PURCHASED', function(_, id, n) log('COMMODITY_PURCHASED %s x%s', tostring(id), tostring(n)) end)
	on('AUCTION_HOUSE_AUCTION_CREATED', function(_, id)
		local s = S()
		log('created auction %s; deposit charged %d', tostring(id), (s.money or GetMoney()) - GetMoney())
		if s.step == 3 and not s.cancelID then s.cancelID = id end
		later(function() C_AuctionHouse.QueryOwnedAuctions({}) end)
	end)
	on('OWNED_AUCTIONS_UPDATED', function() owned('OWNED_AUCTIONS_UPDATED') end)
	on('AUCTION_CANCELED', function(_, id)
		log('cancelled %s; money -%d', tostring(id), (S().money or GetMoney()) - GetMoney())
	end)
	on('AUCTION_HOUSE_SHOW_ERROR', function(_, code) log('house error %s', tostring(code)) end)
	on('AUCTION_HOUSE_POST_ERROR', function() log('post error') end)
	on('AUCTION_HOUSE_POST_WARNING', function() log('post warning') end)
	on('UI_ERROR_MESSAGE', function(_, _, msg) if ahOpen() then log('ui error: %s', tostring(msg)) end end)
	on('UPDATE_PENDING_MAIL', function() log('pending mail now %s', tostring(HasNewMail())) end)
	on('BAG_UPDATE_DELAYED', function()
		local s, w = S(), S().where
		if w and bagCount(s.item) ~= w.bags then
			log('after the %s: bags %d -> %d, %.1f s later', w.what, w.bags, bagCount(s.item), GetTime() - w.at)
			w.bags = bagCount(s.item)
		end
	end)
	on('MAIL_INBOX_UPDATE', function()
		local w = S().where
		if w and select(2, inbox()) ~= w.mail then
			log('after the %s: inbox %d -> %d mails', w.what, w.mail, select(2, inbox()))
			w.mail = select(2, inbox())
		end
	end)
end
