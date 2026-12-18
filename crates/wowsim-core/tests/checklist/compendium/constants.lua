local seen,n={},0
local function count(t)
    for k,v in pairs(t) do
        if not seen[k] then seen[k],n=true,n+1 end
        if type(v)=="table" then count(v)
        elseif not seen[v] then seen[v],n=true,n+1 end
    end
end
count(_G[PACK_NAME].index)
return n
