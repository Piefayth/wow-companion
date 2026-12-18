local calls, record, said, sent = {}, {}, {}, {}
local house, ready, status, available, money, fresh = true, true, 2, 300, 1e9, true
local busy, looking = {}, false
local STATUS = { Unknown = 0, Item = 1, Commodity = 2 }
local ah = {}
local function log(name, ...) calls[#calls + 1] = { name = name, args = { ... } } end
local needs = false
function ah.IsSellItemValid() return true end
function ah.GetItemCommodityStatus() return status end
function ah.GetItemKeyFromItem() return {} end
function ah.GetItemKeyInfo() log("GetItemKeyInfo") end
function ah.GetAvailablePostCount() return available end
function ah.SupportsCopperValues() return true end
function ah.CalculateCommodityDeposit(id, length, units) return 3 * units * length end
function ah.CalculateItemDeposit(loc, length, units) return 5 * units * length end
function ah.IsThrottledMessageSystemReady() return ready end
function ah.PostCommodity(...) log("PostCommodity", ...) return needs end
function ah.PostItem(...) log("PostItem", ...) return needs end
function ah.ConfirmPostCommodity(...) log("ConfirmPostCommodity", ...) end
function ah.ConfirmPostItem(...) log("ConfirmPostItem", ...) end
local now = 1000
local by, guid = nil, "copy1"
PLAYERS = true
local queue = Market.queue
if G then
	for k, v in pairs(ah) do if not G.ah[k] then G.ah[k] = v end end
else queue.Connect(ah, function() return house end) end
local m = WC.PostModel.New({
	players = function() return PLAYERS end,
	queue = queue,
	ah = ah, status = STATUS,
	open = function() return house end,
	looking = function() return looking end,
	find = function(item) if item == 2672 or item == "[Wing]" then return { slot = 1 }, { itemID = 2672, hyperlink = "|cff[Wing]|r", stackCount = available }, guid end end,
	gold = function() return money end,
	coins = function(c) return c .. "c" end,
	now = function() return now end,
	note = function(ev, t) t.ev = ev t.at = now record[#record + 1] = t return t end,
	serial = function() return #record + 1 end,
	fresh = function(id, loc)
		FRESH_AT = loc
		if fresh then return { full = true, at = now, rows = { { each = 69, units = 40 }, { each = 80, units = 5, mine = true } } } end
	end,
	look = function(id, fn, loc) LOOK_AT = loc log("look", id) end,
	say = function(text) said[#said + 1] = text end,
	send = function(msg, ...)
		sent[#sent + 1] = { msg, ... }
		if WC.Send then WC.Send(msg, ...) end
	end,
	owned = function() log("owned") end,
	lengths = function() return { "2 h", "8 h", "24 h" } end,
	warning = function() return "Maintenance soon." end,
	error = function() return "Posting failed." end,
})
if G then G.busy = function() return BUSY or m.post end end
local S = {}
function S.set(k, v)
	if k == "guid" then guid = v elseif k == "house" then house = v elseif k == "ready" then ready = v elseif k == "status" then status = v
	elseif k == "available" then available = v elseif k == "money" then money = v elseif k == "fresh" then fresh = v
	elseif k == "needs" then needs = v elseif k == "by" then by = v
	elseif k == "looking" then looking = v
	elseif k == "busy" then
		if v then queue.Press(busy, function() end, function() end)
		else queue.Done(busy) end
	end
end
function S.tick(dt) now = now + dt end
S.m, S.calls, S.record, S.said, S.sent = m, calls, record, said, sent
function S.press(item, units, each, length, quiet, bid) m.Press(item, units, each, length, quiet, bid, by) end
function S.can(item, units, each, length, bid) local ok, why = m.Can(item, units, each, length, bid) return ok, why end
function S.event(e, a, b) m.Event(e, a, b) queue.Event(e, a) end
function S.outstanding() return m.post and m.post.state or nil end
return S
