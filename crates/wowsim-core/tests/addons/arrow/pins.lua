function WC.ChildFrame(kind, parent)
    local f = CreateFrame(kind)
    f.parent = parent
    f.lines, f.texs = {}, {}
    f.CreateLine = function(self)
        local l = { shown = false }
        local mt = {
            SetTexture = function() end, SetSnapToPixelGrid = function() end,
            SetTexelSnappingBias = function() end, SetVertexColor = function() end,
            SetAlpha = function() end, SetStartPoint = function() end,
            SetEndPoint = function() end, SetThickness = function() end,
            Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
        }
        setmetatable(l, { __index = mt })
        self.lines[#self.lines + 1] = l
        return l
    end
    f.GetFrameLevel = function() return 10 end
    f.SetFrameLevel = function() end
    return f
end
Minimap = CreateFrame("Frame")
Minimap.GetWidth = function() return 140 end
Minimap.GetFrameLevel = function() return 5 end
Minimap.IsVisible = function() return true end
C_Minimap = { GetViewRadius = function() return 100 end }
function GetCVar() return "0" end
WC.SettingsPage = WC.SettingsPage or { Add = function() end, Remove = function() end }
