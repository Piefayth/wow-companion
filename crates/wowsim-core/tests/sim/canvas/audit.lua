panel = CreateFrame("Frame", nil, UIParent)
panel:SetSize(300, 200)
panel:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -50)

a = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
a:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -10)
a:SetText("Row One Label")

b = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
b:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -34)
b:SetText("Row Two Label")
