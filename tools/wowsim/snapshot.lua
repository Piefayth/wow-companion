-- The Link and taint scenarios own their Lua state. Forward widget edits in
-- creation order, flushing only for a geometry read or a screenshot.
local query = ...
local methods=REGION_METHODS
local pending={"nodes={}"}
local created=0
local function ref(w)
    local n=MADEAT(w)
    return n and ("nodes["..n.."]") or "nil"
end
local function literal(x)
    local t=type(x)
    if t=="table" then return ref(x) end
    if t=="string" then return string.format("%q",x) end
    if t=="number" then
        if x~=x then return "0/0" end
        if x==math.huge then return "1/0" end
        if x==-math.huge then return "-1/0" end
        return tostring(x)
    end
    if t=="boolean" then return tostring(x) end
    return "nil"
end
local function emit(code) pending[#pending+1]=code end
local kinds={Texture="Texture",Line="Line",MaskTexture="Texture",FontString="FontString",
             EditBox="EditBox",ScrollFrame="ScrollFrame",StatusBar="StatusBar"}
local function create()
    for i=created+1,#FRAMES do
        local f=FRAMES[i]
        local name=f==WowCompanionLog and "'WowCompanionLog'" or "nil"
        local dest=ref(f)
        if f==UIParent then emit(dest.."=UIParent")
        else
            emit(dest.."=CreateFrame('"..(kinds[f.kind] or "Frame").."',"..name..","..ref(f:GetParent())..")")
            if f.kind=="MaskTexture" then emit(dest..":MaskOnly()") end
            if f.drawLayer then emit(dest..":SetDrawLayer("..literal(f.drawLayer)..","..literal(f.drawSubLevel)..")") end
            if f.kind=="FontString" and f.font then emit(dest..":SetFontObject("..literal(f.font)..")") end
        end
    end
    created=#FRAMES
end
local function arguments(...)
    local args={}
    for i=1,select("#",...) do args[i]=literal(select(i,...)) end
    return table.concat(args,",")
end
local function call(f,key,...)
    create()
    return ref(f)..":"..key.."("..arguments(...)..")"
end
local function flush()
    create()
    local code=table.concat(pending,"\n")
    pending={}
    return code
end
local function wrap(key,edit)
    local old=assert(methods[key],key)
    methods[key]=function(f,...)
        local result=old(f,...)
        if MADEAT(f) then edit(f,...) end
        return result
    end
end
for key in ([[
    SetWidth SetHeight SetSize SetScale SetAlpha SetIgnoreParentAlpha SetParent
    SetFrameLevel SetFrameStrata SetPoint ClearAllPoints SetAllPoints SetShown
    SetScrollChild SetHorizontalScroll SetVerticalScroll SetClipsChildren
    SetTextColor SetSpacing SetTextScale SetMaxLines SetWordWrap SetNonSpaceWrap
    SetShadowColor SetShadowOffset SetJustifyH SetJustifyV SetDrawLayer
    SetColorTexture SetVertexColor SetVertexOffset SetTexture SetAtlas SetTexCoord
    SetHorizTile SetVertTile SetBlendMode SetThickness SetStartPoint SetEndPoint
    SetDesaturated SetDesaturation AddMaskTexture RemoveMaskTexture
    SetMinMaxValues SetValue SetOrientation SetRotation
]]):gmatch("%S+") do
    wrap(key,function(f,...) emit(call(f,key,...)) end)
end
wrap("SetGradient",function(f,dir,a,b)
    create()
    local function color(c) return "CreateColor("..arguments(c:GetRGBA())..")" end
    emit(ref(f)..":SetGradient("..literal(dir)..","..color(a)..","..color(b)..")")
end)
wrap("SetText",function(f)
    if f.kind=="FontString" or f.kind=="EditBox" then emit(call(f,"SetText",tostring(f.text or ""))) end
end)
wrap("SetFont",function(f,path,size,flags)
    if path then emit(call(f,"SetFont",path,size,flags)) end
end)
wrap("SetFontObject",function(f,font)
    if type(font)=="string" then emit(call(f,"SetFontObject",font))
    elseif font and font.GetFont then
        local path, size, flags = font:GetFont()
        if path then emit(call(f,"SetFont",path,size,flags)) end
    end
end)
wrap("SetStatusBarTexture",function(f) emit(call(f,"SetStatusBarTexture",f._sbTex)) end)
for key in ([[
    GetWidth GetHeight GetRect GetLeft GetRight GetTop GetBottom GetCenter
    GetEffectiveScale GetFrameStrata GetFrameLevel GetVerticalScrollRange GetHorizontalScrollRange
    GetStringWidth GetStringHeight GetUnboundedStringWidth GetUnboundedStringWidthForText
    GetNumLines IsTruncated
]]):gmatch("%S+") do
    local old=methods[key]
    methods[key]=function(f,...)
        if not MADEAT(f) then return old(f,...) end
        emit("return {"..call(f,key,...).."}")
        return query(flush())
    end
end
return flush
