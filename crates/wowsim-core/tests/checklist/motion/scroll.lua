local hooks = {}
local function obj()
  local o = { scripts = {}, v = 0, h = 100 }
  return setmetatable(o, { __index = function(t, k)
    if k == "HookScript" or k == "SetScript" then
      return function(self, ev, fn) self.scripts[ev] = self.scripts[ev] or {} table.insert(self.scripts[ev], fn) end
    elseif k == "GetVerticalScroll" then return function(self) return self.v end
    elseif k == "SetVerticalScroll" then return function(self, v) self.v = v end
    elseif k == "GetHeight" then return function(self) return self.h end
    elseif k == "GetVerticalScrollRange" then return function(self) return self.range or 0 end
    end
    return function() return obj() end
  end })
end
CreateFrame = function() return obj() end
WC = { Style = setmetatable({}, { __index = function() return function() return obj() end end }), MarkIgnored = function() end }
SCROLL = obj()
