Navigate("settings")
local settings = WC.SettingsPage
local message = ("This description wraps across the width of the settings panel. "):rep(4)
settings.Add({kind="fact", section="Sample", label="Preview", text=message, value=function() return "" end})
settings.ScrollTo("Sample")
local function description()
    for _, child in ipairs({WowCompanionSettingsPage:GetChildren()}) do
        for _, region in ipairs({child:GetRegions()}) do
            if region:IsObjectType("FontString") and region:GetText()==message then return region end
        end
    end
end
local text = assert(description())
local band = text:GetParent()
assert(select(2, text:GetFont()) == WC.Style.SIZE.row)
local parchment = UIParent:CreateFontString()
parchment:SetTextColor(unpack(WC.Style.PARCHMENT))
local pr,pg,pb,pa = parchment:GetTextColor()
local r,g,b,a = text:GetTextColor()
assert(r == pr and g == pg and b == pb and a == pa)
for _,size in ipairs({"medium","small","large"}) do
    Resize(size)
    WaitSettled(1/60, 600)
    settings.PadMove(0,-settings.Count())
    local height, gap = band:GetHeight(), math.huge
    for i=1,settings.Count() do
        assert(band:GetHeight() == height, text:GetText())
        assert(not text:IsTruncated(), text:GetText())
        gap = math.min(gap, text:GetBottom() - band:GetBottom())
        settings.PadMove(0,1)
    end
    assert(gap >= WC.Style.PANEL_PAD and gap < WC.Style.PANEL_PAD + 1, gap)
end
