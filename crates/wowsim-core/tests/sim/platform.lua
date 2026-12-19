local data=...
local methods={}
for _,key in ipairs(data.methods) do methods[key]=true end
function Known(k) return methods[k] end
os={date=date,time=time}
local colors,quality={},{}
local function color(c) return {r=c[2],g=c[3],b=c[4],a=c[5]} end
for i,c in ipairs(data.colors.ui_colors) do colors[i]={baseTag=c[1],color=color(c)} end
for _,c in ipairs(data.colors.quality_colors) do quality[c[1]]=color(c) end
C_UIColor={GetColors=function() return colors end}
local function getQuality(q)
    local c=quality[q] or quality[1]
    return CreateColor(c.r,c.g,c.b,c.a)
end
C_ColorOverrides={GetDefaultColorForQuality=getQuality,GetColorForQuality=getQuality,GetColorOverrideInfo=function() end}
local nativeBit=bit
local inventory={C_Item=C_Item,C_Container=C_Container,C_AuctionHouse=C_AuctionHouse}
function Inventory()
    for name,methods in pairs(inventory) do
        for k,v in pairs(methods) do _G[name][k]=v end
    end
end
function Platform()
    bit=nativeBit
    Enum,Constants=data.enums.enums,data.enums.constants
    for k,v in pairs(data.enums.le_globals) do _G[k]=v end
    local strings=data.strings
    setmetatable(_G,{__index=strings,__newindex=function(t,k,v) strings[k]=nil rawset(t,k,v) end})
    UIParent._pw,UIParent._ph=1280,800
    SIM_MOUSE_MODE,SIM_LOGGED_IN=false,false
    return data.atlases
end
local shared={}
function Shared(owner,fn)
    shared[owner]=shared[owner] or {}
    fn(owner,shared[owner])
end

local frame=EnumerateFrames()
while frame do
    local name=frame:GetName()
    if name and _G[name]==frame then _G[name]=nil end
    frame=EnumerateFrames(frame)
end
EnumerateFrames=nil
C_PvP=nil
SmartNavigation=nil
