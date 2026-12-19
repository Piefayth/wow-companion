p = CreateFrame("Frame", nil, UIParent)
p:SetSize(400, 300)
p:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -20)

fs = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
fs:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)

fs:SetText("iiiiii")
wNarrow = fs:GetUnboundedStringWidth()
fs:SetText("WWWWWW")
wWide = fs:GetUnboundedStringWidth()

-- Color codes must NOT add width
fs:SetText("|cffffd100Hello|r")
wColor = fs:GetUnboundedStringWidth()
fs:SetText("Hello")
wPlain = fs:GetUnboundedStringWidth()

-- Inline coin texture adds exact width + xoff
fs:SetText("5|TInterface\\MoneyFrame\\UI-GoldIcon:14:14:2:0|t")
wCoin = fs:GetUnboundedStringWidth()
fs:SetText("5")
wDigit = fs:GetUnboundedStringWidth()

-- Word wrapping & max lines
wrapFs = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
wrapFs:SetWidth(120)
wrapFs:SetWordWrap(true)
wrapFs:SetText("The quick brown fox jumps over the lazy dog in Orgrimmar Valley of Strength")
hFull = wrapFs:GetStringHeight()
nFull = wrapFs:GetNumLines()
wrapFs:SetMaxLines(2)
hCap = wrapFs:GetStringHeight()
nCap = wrapFs:GetNumLines()

-- Custom CreateFont object
custom = CreateFont("TestCustomBigFont")
custom:CopyFontObject("GameFontNormal")
custom:SetFont("Fonts\\FRIZQT__.TTF", 22, "OUTLINE")
bigFs = p:CreateFontString(nil, "OVERLAY")
bigFs:SetFontObject(custom)
bigFs:SetText("Hello")
wBig = bigFs:GetUnboundedStringWidth()
assert(wNarrow < wWide * .5)
assert(math.abs(wColor-wPlain)<.05)
assert(math.abs(wCoin-wDigit-16)<.5, wCoin-wDigit)
assert(nFull>=3 and nCap==2 and hCap<hFull)
assert(wBig>wPlain*1.4)
