DRAWING, MADE = false, 0
function stepMotion(dt)
	local pieces = math.max(1, math.ceil(dt / 0.05))
	for i = 1, pieces do WC.Motion.Step(dt / pieces) end
end
C_Spell.GetSpellTexture = function() return 136096 end
C_Item.IsItemDataCachedByID = function() return true end
C_Item.GetItemIconByID = function() return 135349 end
C_Item.GetItemQualityByID = function() return 4 end
C_Item.GetItemQualityColor = function() return 0.64, 0.21, 0.93 end
GetPhysicalScreenSize = function() return 3840, 2160 end
WC = {
	Saved = function() end,
	Perf = { Wrap = function(_, fn) return fn end },
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	Companion = { LOG_KEEP = 300 },
}
