local definitions,fonts={},{}
for _,node in ipairs(...) do
    if node.tag=="FontFamily" then
        for _,m in ipairs(node.children) do
            if m.a.alphabet=="roman" then definitions[node.a.name]=m.children[1] end
        end
    elseif node.tag=="Font" then definitions[node.a.name]=node end
end
local function font(name)
    if fonts[name] then return fonts[name] end
    local node=definitions[name]
    local a=node.a
    local base=a.inherits and font(a.inherits) or {}
    local f={font=a.font or base.font,height=tonumber(a.height) or base.height,color=base.color}
    for _,child in ipairs(node.children) do
        local v=child.a
        if child.tag=="Color" then
            f.color=FontColors[v.color] or {tonumber(v.r),tonumber(v.g),tonumber(v.b),tonumber(v.a) or 1}
        elseif child.tag=="FontHeight" then
            f.height=tonumber(child.children[1].a.val)
        end
    end
    fonts[name]=f
    return f
end
for name in pairs(definitions) do font(name) end
return fonts
