local ART={}
local shown = {}
SHOWN = shown
local function texture()
	local t = { rect = nil }
	function t:Show() shown[self] = true end
	function t:Hide() shown[self] = nil end
	function t:SetTexture(f) self.file = f end
	function t:SetTexCoord(...) self.coord = { ... } end
	function t:SetSize() end
	function t:SetPoint() end
	function t:SetShown(v) shown[self] = v or nil end
	return t
end
FRAME = { CreateTexture = function() return texture() end }
C_Map = {
	GetMapArtLayers = function() return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } } end,
	GetMapArtLayerTextures = function() local t = {} for i = 1, 12 do t[i] = 1000 + i end return t end,
	GetMapArtID = function(map) return ART[map] end,
}
function draw(zone,id,count)
    local rows=WowCompanionCompendium.MapOverlays[id]
    assert(#rows==count)
    local pieces=0
    for _,r in ipairs(rows) do
        pieces=pieces+math.ceil(r[1]/256)*math.ceil(r[2]/256)
    end
    local first=rows[1]
    ART[zone]=id
    local art=WowCompanionCompendium.MapArt.New(FRAME)
    art:Draw(zone)
    local n=0
    for i=1,art.shown[2] do if SHOWN[art.overlays[i]] then n=n+1 end end
    assert(n==pieces)
    local t=art.overlays[1]
    assert(t.file==first[5] and t.rect[1]==first[3] and t.rect[2]==first[4])
end
