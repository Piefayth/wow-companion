CLICKED = 0

win = CreateFrame("Frame", "HiDPIWin", UIParent)
win:SetSize(760, 520)
win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)

-- 1-physical-pixel hairline via exact Style.Pixel() formula: 768 / phys_h / GetEffectiveScale()
local pxUnit = 768 / select(2, GetPhysicalScreenSize()) / win:GetEffectiveScale()
line = win:CreateTexture(nil, "OVERLAY")
line:SetColorTexture(1, 0.85, 0.2, 1)
line:SetHeight(pxUnit)
line:SetPoint("TOPLEFT", win, "TOPLEFT", 10, -20)
line:SetPoint("TOPRIGHT", win, "TOPRIGHT", -10, -20)

fs = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
fs:SetPoint("TOPLEFT", win, "TOPLEFT", 16, -40)
fs:SetText("14|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t")
wLua = fs:GetUnboundedStringWidth()

btn = CreateFrame("Button", "HiDPIBtn", win)
btn:SetSize(120, 40)
btn:SetPoint("TOPLEFT", win, "TOPLEFT", 30, -90)
btn:EnableMouse(true)
btn:SetScript("OnClick", function() CLICKED = CLICKED + 1 end)
