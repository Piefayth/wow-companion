function issecretvalue() return false end
local methods = {}
function methods:GetAttribute(key) return self.attrs[key] end
function methods:SetAttribute(key, value) self.attrs[key] = value end
function methods:GetLeft() return nil end
function methods:GetName() return self.name end
function methods:SetFrameStrata(strata) self.strata = strata end
function methods:SetAllPoints(frame) self.anchor = frame end
function methods:ClearAllPoints() self.anchor = nil end
function methods:GetParent() return self.parent end
function methods:SetParent(parent)
    assert(not HELD, "changed a protected parent during combat")
    assert(not self.locked, "client refused this parent change")
    self.parent = parent
end
function methods:IsForbidden() return false end
function methods:Show() self.shown = true end
function methods:Hide() assert(not HELD); self.shown = false end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
local widgets = {}
local function widget(kind, parent)
    local w = setmetatable({kind=kind, parent=parent, shown=true, attrs={}}, {__index=methods})
    widgets[#widgets+1] = w
    return w
end
local function owned(parent, frames)
    local found = {}
    for _, w in ipairs(widgets) do
        if w.parent == parent and (w.kind == "Frame") == frames then found[#found+1] = w end
    end
    return unpack(found)
end
function methods:GetChildren() return owned(self, true) end
function methods:GetRegions() return owned(self, false) end
function methods:CreateFontString() return widget("FontString", self) end
function methods:CreateTexture() return widget("Texture", self) end
function CreateFrame(kind, name, parent)
    local w = widget(kind, parent)
    w.name = name
    return w
end
function EnumerateFrames(previous)
    local found = previous == nil
    for _, w in ipairs(widgets) do
        if found and w.kind == "Frame" then return w end
        if w == previous then found = true end
    end
end
UIParent = CreateFrame("Frame")
