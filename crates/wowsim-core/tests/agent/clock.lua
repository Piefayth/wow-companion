t = 99; GetTimePreciseSec=function() return t end
frame={events={}}; CreateFrame=function() return frame end
function frame:RegisterEvent(e) self.events[e]=true end
function frame:UnregisterEvent(e) self.events[e]=nil end
C_AddOns={IsAddOnLoaded=function() return true end}
function frame:SetScript(k,f) self[k]=f end
function fire(e,name) if frame.events[e] then frame:OnEvent(e,name) end end
