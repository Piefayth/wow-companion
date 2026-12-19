function label(text,x,y,pt,flags)
    local fs=UIParent:CreateFontString()
    fs:SetFont("Fonts\\FRIZQT__.TTF",pt,flags or "")
    fs:SetPoint("TOPLEFT",x,-y)
    fs:SetTextColor(1,1,1)
    fs:SetShadowColor(0,0,0,0)
    fs:SetText(text)
    return fs
end
