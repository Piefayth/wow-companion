SCREEN_H, SCALE = 2160, 1
local Region = {}
local function region(parent)
	return setmetatable({ parent = parent, w = 400, h = 0, points = {}, text = "" }, Region)
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return SCALE end,
	SetPoint = function(s, point, rel, relPoint, x, y)
		if type(rel) == "number" then rel, relPoint, x, y = nil, nil, rel, relPoint end
		s.points[#s.points + 1] = { point = point, rel = rel or s.parent, relPoint = relPoint or point, x = x or 0, y = y or 0 }
	end,
	ClearAllPoints = function(s) s.points = {} end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, on) s.shown = on and true or false end, IsShown = function(s) return s.shown end,
	GetParent = function(s) return s.parent end,
	CreateTexture = function(s) return region(s) end,
	CreateFontString = function(s) return region(s) end,
	SetTexture = function(s, t) s.texture = t end,
	SetTexCoord = function(s, ...) s.coord = { ... } end,
}
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	if type(k) == "string" and Widget(k) then return function() end end
end
function CreateFrame(kind, name, parent) local f = region(parent) if name then _G[name] = f end return f end
function CreateFont(name) local f = region() _G[name] = f return f end
GetPhysicalScreenSize = function() return SCREEN_H * 16 / 9, SCREEN_H end
CreateColor = function() return {} end
hooksecurefunc = function() end
C_Timer = { After = function() end }
WC = {
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	ChildFrame = function(kind, parent) return CreateFrame(kind, nil, parent) end,
}
