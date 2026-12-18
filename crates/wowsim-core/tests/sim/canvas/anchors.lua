box = CreateFrame("Frame", "TestBox", UIParent)
box:SetSize(600, 500)
box:SetPoint("CENTER", UIParent, "CENTER", 0, 0)

-- Test all 9 anchor points on 40x20 children
pts = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
kids = {}
for _, pt in ipairs(pts) do
    local k = CreateFrame("Frame", nil, box)
    k:SetSize(40, 20)
    k:SetPoint(pt, box, pt, 0, 0)
    kids[pt] = k
end

-- 2-point stretch (TOPLEFT + BOTTOMRIGHT with insets)
stretch = CreateFrame("Frame", nil, box)
stretch:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -18)
stretch:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -16, 22)

-- Horizontal-only 2-point stretch (LEFT + RIGHT) + explicit height
hbar = CreateFrame("Frame", nil, box)
hbar:SetHeight(30)
hbar:SetPoint("LEFT", box, "LEFT", 10, 0)
hbar:SetPoint("RIGHT", box, "RIGHT", -20, 0)

-- SetAllPoints
fill = CreateFrame("Frame", nil, stretch)
fill:SetAllPoints(stretch)

-- Sibling chain: sib2 right of sib1 by 15px
sib1 = CreateFrame("Frame", nil, box)
sib1:SetSize(80, 40)
sib1:SetPoint("TOPLEFT", box, "TOPLEFT", 10, -10)
sib2 = CreateFrame("Frame", nil, box)
sib2:SetSize(60, 40)
sib2:SetPoint("TOPLEFT", sib1, "TOPRIGHT", 15, 0)
