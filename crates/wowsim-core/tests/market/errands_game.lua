EVENTS, SCRIPTS, HEARS, MODULES, SENT = {}, {}, {}, {}, {}
function FrameCreated(f)
	local reg = f.RegisterEvent
	function f:RegisterEvent(ev) EVENTS[ev] = true return reg(self, ev) end
	local set = f.SetScript
	local first = not next(SCRIPTS)
	function f:SetScript(k, fn)
		if first then SCRIPTS[k] = fn end
		return set(self, k, fn)
	end
end
WowCompanionErrandsDB = {}
NPC, MAP, LEVEL, HERE = 0, 1, 10, { 1, 0, 0 }
LISTINGS = { { auction = 900, id = 26, status = "active" } }
GONE = { [800] = "cancelled", [803] = "expired", [804] = "unlisted" }
WC = {
	Saved = function(_, name) _G[name] = _G[name] or {} end,
	Module = function(name)
		local m = { name = name, Event = function(_, ev, fn) HEARS[ev] = fn end, On = function(_, msg, fn) HEARS[msg] = fn end }
		MODULES[#MODULES + 1] = m
		return m
	end,
	Send = function(msg) SENT[msg] = (SENT[msg] or 0) + 1 end,
	Export = { Section = function(_, fn) EXPORT = fn end },
	Trade = { Listings = function() return LISTINGS end, Gone = function(auction) return GONE[auction] end },
	Say = function() end,
	Safely = function(_, f) return f() end,
	Market = { Latest = function() return nil end, Open = function() return nil end },
	Provide = function() end,
	Use = function(cap)
		if cap == "nav" then
			return {
				here = function() return HERE[1], HERE[2], HERE[3] end,
				world = function(map, x, y) return map, x, y end,
			}
		end
	end,
}
UnitFullName = function() return "Tester", "Realm" end
GetNormalizedRealmName = function() return "Realm" end
UnitGUID = function(unit) if unit == "npc" and NPC > 0 then return "Creature-0-0-0-0-" .. NPC .. "-0" end end
UnitLevel = function() return LEVEL end
GetProfessions = function() return 1, nil, 2, 3, 4 end
GetProfessionInfo = function(i) return ({"Skinning", "Cooking", "First Aid", "Fishing"})[i], nil, 50, 300 end
GetTime = function() return 0 end

NUM_BAG_SLOTS = 0
C_Item.GetItemInfoInstant = function(id) return id < 100000 and id or nil end
C_Map.GetMapInfo = function(id) if id < 5000 then return { name = "map " .. id, parentMapID = 0 } end end
C_Map.GetBestMapForUnit = function() return MAP end
C_TradeSkillUI.GetTradeSkillDisplayName = function() return "?" end
C_QuestLog.IsComplete = function() return false end
C_Spell.GetSpellInfo = function(id) return id < 100000 and {} or nil end
C_CurrencyInfo.GetCurrencyInfo = function(id) if id < 5000 then return { quantity = 0 } end end
