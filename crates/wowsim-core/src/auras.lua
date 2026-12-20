-- Forever 1.60.1 (71346), Blizzard_AuraContainer.xml:16 binds OnShow_Intrinsic,
-- which calls UpdateAllAuras on every show (Blizzard_AuraContainer.lua:71-74).
-- Custom containers inherit the managed full rebuild (Blizzard_CustomAuraContainer.lua:575,
-- Blizzard_ManagedAuraContainer.lua:63-68). We record its owner at request time.
-- A visible slot changing occupants gets no OnShow. Individual auras and UNIT_AURA are unmodelled.
-- Blizzard_AuraContainerShared.lua allocates a batch even for a one-icon limit.
local guardMethods, forbid = ...
local batchSize = 10
AnchorUtil = {FlowDirection={Left=-1, Right=1, Up=1, Down=-1}}
AuraContainerSortMethod = {Default=0, BigDefensive=1, UnitFrameDebuff=2, ImportantOnly=3,
    Expiration=4, ExpirationOnly=5, Name=6, NameOnly=7, AuraInstanceIDOnly=8}
Enum.CustomAuraButtonDispelTypeTextureStyle = {Border=0, BorderWithIcon=1, Icon=2, PreserveAsset=3, CustomAsset=4}

local function valid(enum,value)
    for _,v in pairs(enum) do if v==value then return true end end
    return false
end

local serial = 0
function C_UnitAuras.AddPrivateAuraAnchor(args)
    assert(type(args.unitToken)=="string" and type(args.auraIndex)=="number" and args.parent:IsObjectType("Frame"))
    serial=serial+1
    return serial
end

local function element(slot, object, kind)
    assert(object:IsObjectType(kind),kind)
    local parent=object:GetParent()
    while parent and parent~=slot do parent=parent:GetParent() end
    assert(parent,"aura display element must belong to its slot")
    return object
end

local button, elements = {}, {}
for name,kind in pairs({Icon="Texture", DurationCooldown="Cooldown", ApplicationCount="FontString"}) do
    button["Set"..name]=function(self,object) elements[self][name]=element(self,object,kind) end
    button["Get"..name]=function(self) return elements[self][name] end
end
function button:AddDispelTypeTexture(texture,options)
    local list=elements[self]
    for _,entry in ipairs(list) do assert(entry.texture~=texture,"duplicate dispel texture") end
    local style=options and options.style or Enum.CustomAuraButtonDispelTypeTextureStyle.BorderWithIcon
    assert(valid(Enum.CustomAuraButtonDispelTypeTextureStyle,style),"invalid dispel texture style")
    list[#list+1]={texture=element(self,texture,"Texture"),style=style}
end
function button:GetDispelTypeTextureCount() return #elements[self] end
function button:GetDispelTypeTexture(i)
    local entry=elements[self][i]
    if entry then return entry.texture,{style=entry.style} end
end
guardMethods(button)

local filters={}
for token in ("HELPFUL HARMFUL PLAYER RAID CANCELABLE INCLUDE_NAME_PLATE_ONLY MAW EXTERNAL_DEFENSIVE "..
    "CROWD_CONTROL RAID_IN_COMBAT RAID_PLAYER_DISPELLABLE BIG_DEFENSIVE IMPORTANT DISPELLABLE"):gmatch("%S+") do
    filters[token]=true
end
local function container(f)
    local groups={}
    local point,h,v="TOPLEFT",AnchorUtil.FlowDirection.Right,AnchorUtil.FlowDirection.Down
    function f:SetFlowLayoutAnchorPoint(p) assert(type(p)=="string") point=p end
    function f:GetFlowLayoutAnchorPoint() return point end
    function f:SetFlowLayoutGrowthDirection(x,y)
        assert(valid(AnchorUtil.FlowDirection,x) and valid(AnchorUtil.FlowDirection,y))
        h,v=x,y
    end
    function f:GetFlowLayoutGrowthDirection() return h,v end
    function f:HasAuraGroup(key) return groups[key]~=nil end
    function f:GetAuraGroupFrame(key,i) if groups[key] then return groups[key][i] end end
    function f:GetAuraGroupFrameCount(key) return groups[key] and #groups[key] or 0 end
    function f:AddAuraGroup(key,filter,options)
        assert(type(key)=="string" and key~="" and not groups[key],"invalid or duplicate aura group")
        for token in filter:gmatch("[^| ]+") do assert(filters[token:gsub("^!","")],token) end
        options=options or {}
        local max=options.maxFrameCount or math.huge
        assert(max>=0 and math.floor(max)==max)
        assert(valid(AuraContainerSortMethod,options.sortMethod or AuraContainerSortMethod.Default))
        local init=options.initializeFrame
        assert(init==nil or type(init)=="function")
        local frames={}
        for i=1,batchSize do
            local slot=CreateFrame("AuraButton",nil,self,"CustomAuraButtonTemplate")
            slot:Hide()
            local ok,err=true
            if init then ok,err=pcall(SIM_INSECURE,init,slot) end
            forbid(slot)
            if not ok then error(err,0) end
            frames[i]=slot
        end
        groups[key]=frames
    end
end

-- Capture the client's unit lookup before addon secret restrictions are installed.
local guid, owners = UnitGUID, {}
function SIM_AURA_OWNER(container)
    assert(issecure())
    return owners[container]
end

return function(f,kind,template)
    if kind=="AuraContainer" then
        local unit="none"
        function f:UpdateAllAuras() owners[self]=guid(unit) end
        f:HookScript("OnShow",f.UpdateAllAuras)
        function f:SetUnit(token)
            assert(type(token)=="string")
            if unit==token then return end
            unit=token
            self:UpdateAllAuras()
        end
        function f:GetUnit() return unit end
        if template=="CustomAuraContainerTemplate" then container(f) end
    elseif template=="CustomAuraButtonTemplate" then
        elements[f]={}
        for name,fn in pairs(button) do f[name]=fn end
    end
end
