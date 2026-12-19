local function widget(kind, parent)
    local w = { kind = kind, shown = true, parent = parent, level = 1 }
    local m = {}
    function m.SetAllPoints() end
    function m.SetFrameLevel(self, l) self.level = l end
    function m.GetFrameLevel(self) return self.level end
    function m.Show(self) self.shown = true end
    function m.Hide(self) self.shown = false end
    function m.IsShown(self) return self.shown end
    function m.IsVisible(self) return self.visible == nil and self.shown or self.visible end
    -- (each write into the widget's own table, made once: a draw's allocations are the code's, not the stand-in's)
    local function put(self, k, a, b, c, d, e) local t = self[k] or {} t[1], t[2], t[3], t[4], t[5] = a, b, c, d, e self[k] = t end
    function m.SetColorTexture(self, r, g, b, a) put(self, "colour", r, g, b, a) end
    function m.SetVertexColor(self, r, g, b, a) put(self, "vertex", r, g, b, a) end
    function m.SetAlpha(self, a) self.alpha = a end
    function m.SetThickness(self, t) self.thick = t end
    function m.SetSnapToPixelGrid(self, on) self.snap = on end
    function m.SetTexelSnappingBias(self, b) self.bias = b end
    function m.SetStartPoint(self, point, rel, x, y) put(self, "start", point, rel, x, y) DRAWS = DRAWS + 1 end
    function m.SetEndPoint(self, point, rel, x, y) put(self, "finish", point, rel, x, y) end
    function m.SetAtlas() end
    function m.SetTexture(self, t) self.texture = t end
    function m.SetBlendMode(self, b) self.blend = b end
    function m.AddMaskTexture() end
    function m.ClearAllPoints(self) self.at = nil end
    function m.SetPoint(self, a, rel, b, x, y) put(self, "at", a, rel, b, x, y) end
    function m.SetSize(self, w_, h) put(self, "size", w_, h) end
    function m.SetScript(self, name, fn) self[name] = fn end
    function m.RegisterEvent(self, event)
        self.events = self.events or {}
        self.events[event] = true
    end
    function m.CreateLine(self) local l = widget("Line", self) LINES[#LINES + 1] = l return l end
    function m.CreateTexture(self) local t = widget("Texture", self) TEXTURES[#TEXTURES + 1] = t return t end
    function m.CreateMaskTexture(self) return widget("MaskTexture", self) end
    function m.GetWidth(self) return self.width end
    function m.GetHeight(self) return self.height end
    return setmetatable(w, { __index = function(_, k) if m[k] or k:match("^%l") then return m[k] end error("the stand-in lacks " .. k, 2) end })
end
LINES, TEXTURES, FRAMES, DRAWS, PLACED = {}, {}, {}, 0, 0
function routeLayer(map)
    for _, line in ipairs(LINES) do if line.parent.parent == map then return line.parent end end
    error("no route drawn on map")
end
function linesOf(frame) local out = {} for _, l in ipairs(LINES) do if l.parent == frame and l.shown and l.thick then out[#out + 1] = l end end return out end
function texturesOf(frame) local out = {} for _, t in ipairs(TEXTURES) do if t.parent == frame and t.shown then out[#out + 1] = t end end return out end
function marksOf(frame, size) local out = {} for _, t in ipairs(TEXTURES) do if t.parent == frame and t.shown and t.at and t.size and t.size[1] == size then out[#out + 1] = t end end return out end
function CreateFrame(kind, name, parent)
    if parent then error("a frame made with a parent (docs/game-code-rules.md: WC.ChildFrame)", 2) end
    local f = widget(kind)
    FRAMES[#FRAMES + 1] = f
    return f
end
WC = {
    ChildFrame = function(kind, parent) local f = CreateFrame(kind) f.parent = parent return f end,
    Saved = function(_, name) _G[name] = {} end,
    SettingsPage = { Add = function() end },
}
Minimap = widget("Frame")
Minimap.width = 140
RADIUS, ROTATE, FACING = 200, "0", 0
C_Minimap = { GetViewRadius = function() return RADIUS end }
function GetCVar() return ROTATE end
function GetPlayerFacing() return FACING end
-- the game's clock: STEP seconds on at every read (1: any morph of a new way over at once; 0: held at NOW)
NOW, STEP = 0, 1
function GetTime() NOW = NOW + STEP return NOW end
-- (the type names the stand-in's type() reads kept, as the game's own C function never makes one: collected, the next
-- read made the name again, 31 bytes counted as the frame's)
TYPE_NAMES = { "number", "string", "table", "boolean", "nil", "function" }
issecretvalue = function(v) return type(v) == "table" and v.secret end
PLAYER = { 0, 0, 1 }
function UnitPosition() if not PLAYER then error("hidden") end return PLAYER[1], PLAYER[2], 0, PLAYER[3] end
function CreateVector2D(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
-- the world map: map 900 covers continent 1 from north 1000, west 1000, 2000 yards a side
SHOWN, MAPSHOWN, CANVASSCALE = 900, true, 2
C_Map = { GetMapPosFromWorldPos = function(c, v, map)
    PLACED = PLACED + 1
    if c ~= 1 or map ~= 900 then return nil end
    local x, y = (1000 - v.y) / 2000, (1000 - v.x) / 2000
    if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    return map, CreateVector2D(x, y)
end }
CANVAS = widget("Frame")
CANVAS.width, CANVAS.height = 1000, 800
WorldMapFrame = { IsShown = function() return MAPSHOWN end, GetMapID = function() return SHOWN end,
    GetCanvas = function() return CANVAS end, GetCanvasScale = function() return CANVASSCALE end }
