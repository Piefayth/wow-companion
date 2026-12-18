outer = CreateFrame("Frame", nil, UIParent)
outer:SetSize(400, 300)
outer:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -100)
outer:SetClipsChildren(true)

sf = CreateFrame("ScrollFrame", nil, outer)
sf:SetPoint("TOPLEFT", outer, "TOPLEFT", 10, -20)
sf:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -10, 20)

child = CreateFrame("Frame", nil, sf)
child:SetSize(380, 900)
sf:SetScrollChild(child)

row = CreateFrame("Frame", nil, child)
row:SetSize(360, 30)
row:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -50)

-- Scale propagation
scaledParent = CreateFrame("Frame", nil, UIParent)
scaledParent:SetScale(0.5)
scaledParent:SetSize(200, 100)
scaledParent:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
scaledChild = CreateFrame("Frame", nil, scaledParent)
scaledChild:SetScale(0.5)
scaledChild:SetSize(100, 50)
scaledChild:SetPoint("BOTTOMLEFT", scaledParent, "BOTTOMLEFT", 0, 0)

-- OnSizeChanged cycle guard: handler mutates width every time it fires
sizeFires = 0
osc = CreateFrame("Frame", nil, UIParent)
osc:SetSize(100, 50)
osc:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
osc:SetScript("OnSizeChanged", function(self, w, h)
    sizeFires = sizeFires + 1
    self:SetWidth(w + 1)
end)
