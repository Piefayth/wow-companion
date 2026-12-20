local any = setmetatable({}, { __index = function() return function() end end })
CLOCK, NOW = 0, 1800000000
debugprofilestop = function() CLOCK = CLOCK + 0.5 return CLOCK end
time = function() return NOW end
WC = { Saved = function() end, House = { Here = function() return "Horde" end, Cut = function() return 0.05 end },
	Say = function() end, Send = function() end, Style = any, Stats = { Middle = function() return nil end },
	Provide = function(_, _, t) PRICE = t end,
	ItemAsk = function() return true end,
	Pressing = function() return true end }
WowCompanionMarketDB = {}
TIMERS = {}
C_Timer = {
	After = function(s, fn) if s > 1 then TIMEOUT = fn else TIMERS[#TIMERS + 1] = fn end end,
	NewTimer = function(s, fn)
		if s > 1 then TIMEOUT = fn else TIMERS[#TIMERS + 1] = fn end
		return { Cancel = function() end }
	end,
}
UnitName = function() return "Tester" end
C_Map.GetBestMapForUnit = function() return nil end
C_Item.GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, id > 400 and 4 or 7 end
function LINK(id, bonus) return "item:" .. table.concat({ id, "", "", "", "", "", "", "", "", "", "", "", "1", bonus }, ":") end
LIST = {}
C_AuctionHouse = setmetatable({
	IsThrottledMessageSystemReady = function() return true end,
	ReplicateItems = function() end,
	GetNumReplicateItems = function() return #LIST end,
	GetTimeLeftBandInfo = function(band) return band * 1800 end,
	GetReplicateItemTimeLeft = function() return 3 end,
	GetReplicateItemLink = function(i)
		local r = LIST[i + 1]
		if r[5] and r[5] > 0 then r[5] = r[5] - 1 return nil end
		return r[4] and LINK(r[1], r[4]) or nil
	end,
	GetReplicateItemInfo = function(i)
		local r = LIST[i + 1]
		return nil, nil, r[2], nil, nil, nil, nil, nil, nil, r[3], nil, nil, nil, nil, nil, nil, r[1]
	end,
}, { __index = any })
