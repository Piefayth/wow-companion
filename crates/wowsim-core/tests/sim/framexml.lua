Platform()
local templates,intrinsics={},{}
local function yes(v) return v=="true" or v=="1" end
local function register(e)
    if yes(e.a.intrinsic) then intrinsics[e.a.name]=e
    elseif yes(e.a.virtual) then templates[e.a.name]=e
    else return false end
    return true
end
function Templates(root)
    for _,e in ipairs(root.children) do register(e) end
end
local function keys(s) return (s or ""):gmatch("[^,%s]+") end
local function value(a)
    if a.type=="number" then return tonumber(a.value) end
    if a.type=="boolean" then return yes(a.value) end
    if a.type=="global" then return _G[a.value] end
    return a.value
end
local function script(f,e,intrinsic)
    local a=e.a
    local fn
    if a.method then fn=_SIM_XML_METHOD_HANDLER(a.method)
    elseif a["function"] then fn=_G[a["function"]]
    elseif e.text then fn=assert(loadstring("return function(self,...) local button,down=... "..e.text.."\nend","@FrameXML"))() end
    if fn then
        _SIM_XML_SET_SCRIPT(f,e.tag,fn,intrinsic,a.intrinsicOrder or a.inherit)
    end
end
local function resolve(f,name)
    if not name then return end
    return (name:gsub("%$parent",function() return f and f:GetName() or "" end))
end
local function bind(f,k,obj)
    if not k then return end
    local head,tail=k:match("^([^.]+)%.(.+)$")
    if tail then bind(f[head],tail,obj) else f[k]=obj end
end
local function inherit(f,list)
    for key in keys(list) do
        if templates[key] then Apply(f,templates[key]) end
    end
end
local function loaded(f)
    if _SIM_XML_CALL_ONLOAD(f) then _SIM_XML_CALL_ONSHOW(f) end
end
local deferred=false
local function child(p,e,layer)
    local tag,a=e.tag,e.a
    local name=resolve(p,a.name)
    local f
    if tag=="Texture" or tag=="Line" or tag=="MaskTexture" then f=p:CreateTexture(name,layer)
    elseif tag=="FontString" then f=p:CreateFontString(name,layer,a.inherits)
    elseif tag=="Font" then f=CreateFont(name)
    else
        local prev=deferred
        deferred=true
        f=CreateFrame(tag,name,p or UIParent,a.inherits)
        deferred=prev
    end
    Apply(f,e,true)
    if f.GetScript then loaded(f) end
    return f
end
function Apply(f,e,concrete)
    local a=e.a
    if not concrete then inherit(f,a.inherits) end
    if a.parentArray then _SIM_XML_APPEND_ARRAY(f:GetParent(),a.parentArray,f) end
    if a.parentKey then bind(f:GetParent(),a.parentKey,f) end
    for key in keys(a.mixin or a.secureMixin) do if _G[key] then Mixin(f,_G[key]) end end
    if a.hidden then f:SetShown(not yes(a.hidden)) end
    if a.setAllPoints then f:SetAllPoints() end
    if a.id then f:SetID(tonumber(a.id)) end
    if a.text then f:SetText(_G[a.text] or a.text) end
    if a.file and f.SetTexture then f:SetTexture(a.file) end
    if a.atlas and f.SetAtlas then f:SetAtlas(a.atlas) end
    for _,c in ipairs(e.children) do
        local t,b=c.tag,c.a
        if t=="Size" then
            local v=c.children[1] and c.children[1].a or b
            if v.x then f:SetWidth(tonumber(v.x)) end
            if v.y then f:SetHeight(tonumber(v.y)) end
        elseif t=="KeyValues" or t=="Attributes" then
            for _,entry in ipairs(c.children) do
                local attr=entry.a
                if t=="KeyValues" then bind(f,attr.key,value(attr)) else f:SetAttribute(attr.name,value(attr)) end
            end
        elseif t=="Scripts" then for _,v in ipairs(c.children) do script(f,v,yes(a.intrinsic)) end
        elseif t=="Animations" then
            for _,group in ipairs(c.children) do
                local g=f:CreateAnimationGroup(resolve(f,group.a.name),group.a.inherits)
                bind(f,group.a.parentKey,g)
                for _,anim in ipairs(group.children) do
                    if anim.tag=="Scripts" then
                        for _,v in ipairs(anim.children) do script(g,v) end
                    else
                        local a=g:CreateAnimation(anim.tag,resolve(f,anim.a.name),anim.a.inherits)
                        bind(g,anim.a.parentKey,a)
                    end
                end
            end
        elseif t=="Frames" then for _,v in ipairs(c.children) do child(f,v) end
        elseif t=="Layers" then for _,layer in ipairs(c.children) do
            for _,v in ipairs(layer.children) do child(f,v,layer.a.level) end
        end
        elseif t=="Anchors" then for _,v in ipairs(c.children) do
            local anchor=v.a
            local p=f:GetParent()
            local to=anchor.relativeTo and _G[resolve(p,anchor.relativeTo)] or p
            f:SetPoint(anchor.point or "CENTER",to,anchor.relativePoint or anchor.point or "CENTER",tonumber(anchor.x) or 0,tonumber(anchor.y) or 0)
        end
        elseif t=="ScrollChild" then f:SetScrollChild(child(f,c.children[1]))
        elseif t=="ButtonText" then
            local label=f:CreateFontString(resolve(f,b.name),"OVERLAY")
            f:SetFontString(label)
            bind(f,b.parentKey,label)
            Apply(label,c)
        elseif t=="NormalTexture" or t=="PushedTexture" or t=="HighlightTexture" or t=="CheckedTexture" or t=="DisabledTexture" then
            local tex=f:CreateTexture(resolve(f,b.name))
            f["Set"..t](f,tex)
            bind(f,b.parentKey,tex)
            Apply(tex,c)
        end
    end
end
Host={
    get_atlas_info=function()
        return {width=32,height=32,file=0,leftTexCoord=0,rightTexCoord=1,topTexCoord=0,bottomTexCoord=1,tilesHorizontally=false,tilesVertically=false}
    end,
    resolve_xml_intrinsic=function(name) return intrinsics[name] and intrinsics[name].tag end,
    apply_xml_intrinsic=function(f,key,withTemplate) Apply(f,intrinsics[key]) if not deferred and not withTemplate then loaded(f) end end,
    apply_xml_template=function(f,list) inherit(f,list) if not deferred then loaded(f) end end
}
function Element(e)
    if not register(e) then
        if e.tag=="Script" then assert(loadstring(e.text or ""))()
        elseif e.tag=="FontFamily" then CreateFont(e.a.name)
        else child(_G[e.a.parent],e) end
    end
end
