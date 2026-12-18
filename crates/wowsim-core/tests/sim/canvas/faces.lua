for _,h in ipairs({12,13,16,20,32}) do
    local fs=label("Rugged Leather",0,0,h)
    assert(fs:GetStringHeight()==h)
    fs:SetText("|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t")
    assert(math.abs(fs:GetUnboundedStringWidth()-16*h/12)<.05)
    fs:Hide()
end
label("HHHH",10,10,20)
label("HHHH",110,10+7*.80,13)
symbols=label("─ ✓ ▸",10,35,16)
