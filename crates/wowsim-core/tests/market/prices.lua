local any = setmetatable({}, { __index = function() return function() end end })
WC = { Saved = function() end, House = { Here = function() return "Horde" end, Cut = function() return 0.05 end },
	Say = function() end, Send = function() end, Stats = { Middle = function() return nil end } }
WowCompanionMarketDB = {}
CreateFrame = function() return any end
C_AuctionHouse = any
C_Timer = { After = function() end }
Enum = { ItemClass = { Weapon = 2, Armor = 4 } }
CLASS, STACK = {}, {}
C_Item = { GetItemMaxStackSizeByID = function(id) return STACK[id] end, GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, CLASS[id] end }
UnitFactionGroup = function() return "Horde" end
providers = {}
WC.Provide = function(cap, name, impl) providers[cap] = impl end
