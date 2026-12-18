C_Map = { GetBestMapForUnit = function() return nil end }
local E = WC.Errands
E.Plan = function() return {} end
E.Following = function() return nil end
E.TrackerHidden = function() return false end
E.SetTracker = function() end
E.Measured = function() return nil end
E.CurrentStep = function() return nil end
E.Aim = function(e) AIMED = e.id return true end
E.Remove = function() end
-- a cancel among the standing errands: the next listing of the two it names still up
CANCEL = { id = 6, text = "take down the leather", done = { cancelled = { item = 2318, auctions = { 77, 78 }, got = { [77] = true } } } }
local list = E.List
E.List = function()
	local out = {}
	for i, e in ipairs(list()) do out[i] = e end
	out[#out + 1] = CANCEL
	return out
end
local get = E.Get
E.Get = function(id) if id == CANCEL.id then return CANCEL end return get(id) end
