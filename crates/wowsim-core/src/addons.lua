local names,meta,files,event=...
local loaded,loading={},{}
local A=C_AddOns
function A.GetNumAddOns() return #names end
function A.GetAddOnInfo(i)
    local name=names[i] or i
    local spec=meta[name]
    if spec then return name,spec.Title or name,"",true,spec.lazy,"INSECURE",false end
end
function A.GetAddOnMetadata(n,k) return meta[n] and meta[n][k] end
function A.DoesAddOnExist(n) return meta[n]~=nil end
function A.IsAddOnLoaded(n) return not not loaded[n],not not loaded[n] end
function A.IsAddOnLoadable(n,_,demand)
    if loaded[n] then return true end
    if not meta[n] then return false,"MISSING" end
    if meta[n].lazy and not demand then return false,"DEMAND_LOADED" end
    return true
end
function A.LoadAddOn(n)
    if loaded[n] then return true end
    local ok,why=A.IsAddOnLoadable(n,nil,true)
    if not ok then return false,why end
    local spec=meta[n]
    if loading[n] then error("circular dependency on "..n) end
    loading[n]=true
    for _,dep in ipairs(spec.requires) do
        local ok,why=A.LoadAddOn(dep)
        if not ok then error(n.." requires "..dep.." "..why) end
    end
    files(n)
    loaded[n],loading[n]=true,nil
    event("ADDON_LOADED",n)
    return true
end

local roots,snaps={},{}
local function snapshot(t)
   if type(t)~="table" or snaps[t] then return end
   local s={}
   snaps[t]=s
   for k,v in pairs(t) do s[k]=v snapshot(v) end
end
for name,v in pairs(_G) do
   if name:match("^C_") or name=="Enum" or name=="UIParent" or name=="GameTooltip" then
       roots[name]=v snapshot(v)
   end
end
function issecurevariable(t,k)
   if k==nil then k,t=t,_G end
   local base=t==_G and roots or snaps[t]
   if not base or base[k]~=nil and base[k]==t[k] then return true end
   return false,"Addon"
end

return A.LoadAddOn
