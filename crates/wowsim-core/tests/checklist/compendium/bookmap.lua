local C = HarvestChecklist
local Store = C.BookStore
C.Map = function() return { w = 1000, h = 1000, cols = 50, rows = 50 } end
C.Game.ArtLayers = function()
	if not FAIL_FRAME then return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } } end
end
C.BookFormat.player = function() end
C.BookFormat.entryAtlas = function() return "atlas" end
local prepare = Store.prepare
PREPARE_CALLS = 0
Store.prepare = function(p) PREPARE_CALLS = PREPARE_CALLS + 1 return prepare(p) end
function RESOLVE(e, map)
	Store.sliceEnd = math.huge
	for i = 1, 8 do
		local p, pending, stale = Store.placeOf(e, map)
		if not (pending or stale) then return p end
		Store.solve()
		Store.resolve()
	end
	error("position failed to settle")
end
function Store.runAllJobs()
	local ran = 0
	Store.sliceEnd = math.huge
	while next(Store.jobs) do if Store.heatWork() then ran = ran + 1 end end
	return ran
end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name, method) return PROVIDED[name] and (not method or PROVIDED[name][method]) end
