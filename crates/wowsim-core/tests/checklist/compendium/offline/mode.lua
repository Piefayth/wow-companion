Harvest = {}
local handlers = {}
function Harvest.Events(_, h) for k, v in pairs(h) do handlers[k] = v end end
function Harvest.Calm(fn) return fn end
Fire = function(event, ...) if handlers[event] then handlers[event](...) end end
CV = {}
C_CVar = {
    GetCVar = function(n) return CV[n] end,
    SetCVar = function(n, v) CV[n] = tostring(v) Fire("CVAR_UPDATE", n, tostring(v)) return true end,
}
HarvestDB = {}
local on={"nameplateShowFriendlyNpcs","nameplateShowEnemies","nameplateShowEnemyMinus","nameplateShowAll"}
local hidden={"nameplateMinAlpha","nameplateMaxAlpha","nameplateSelectedAlpha","nameplateOccludedAlphaMult"}
local truth,names={},{}
for _,k in ipairs(on) do CV[k]=pick("0","1") end
for _,k in ipairs(hidden) do CV[k]=pick("0.6","1","0.4") end
CV.nameplateMaxDistance=pick("20","45","60")
for n,v in pairs(CV) do truth[n]=v names[#names+1]=n end
table.sort(names)
function check_mode()
    Fire("PLAYER_LOGIN")
    local touched={}
    local function restore() for n,v in pairs(truth) do assert(CV[n]==v,n) end end
    for i=1,draw(1,12) do
        local act=pick("mode","modeHidden","theirs","logout")
        if act=="theirs" then
            local k,v=names[draw(#names)],pick("0","1","0.5","30","45")
            C_CVar.SetCVar(k,v)
            touched[k]=true truth[k]=v
        elseif act=="logout" then Fire("PLAYER_LOGOUT") restore() Fire("PLAYER_LOGIN")
        else
            HarvestDB[act]=not HarvestDB[act]
            if act=="mode" and HarvestDB.mode then touched={} end
            Harvest.ModeApply()
        end
        if not HarvestDB.mode then restore()
        else
            for _,k in ipairs(on) do assert(touched[k] or CV[k]=="1",k) end
            for _,k in ipairs(hidden) do
                if HarvestDB.modeHidden then assert(touched[k] or CV[k]=="0",k)
                else assert(CV[k]==truth[k],k) end
            end
            assert(touched.nameplateMaxDistance or tonumber(CV.nameplateMaxDistance)>=45)
        end
    end
end
