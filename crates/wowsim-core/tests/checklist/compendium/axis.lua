local parent=CreateFrame("Frame",nil,UIParent)
local create=CreateFrame
local tag
function CreateFrame(kind,name,owner,...)
    local frame=create(kind,name,owner,...)
    if owner==parent then
        local font=frame.CreateFontString
        function frame:CreateFontString(n,layer,style)
            local r=font(self,n,layer,style)
            if style==WC.Style.FONT.caps then tag=r end
            return r
        end
    end
    return frame
end
local chart=WC.Chart(parent)
CreateFrame=create
chart:SetSize(300,120)
chart:GetChildren():SetSize(246,84)
assert(tag,"chart price tag FontString not found")
function label(price)
    chart:Plot({},price,nil,3600,1000)
    return tag:GetText()
end
