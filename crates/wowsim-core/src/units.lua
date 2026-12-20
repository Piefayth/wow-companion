-- SetRoster("party", {1, 2}) or SetRoster("raid", {2, 1}, {3, 4}) in subgroup
-- order. SetRoster() leaves. IDs follow members across slots, negated for vehicles.
local refresh = ...
local player = 1
local slots, raid, vehicles = {player=player,pet=-player}, {}, {}
local count, subgroup, target = 0, 0

local function id(token)
    if token == "target" then return target end
    local n = slots[token]
    if n and (n > 0 or vehicles[-n] ~= nil) then return n end
end
function UnitExists(token) return id(token) ~= nil end
function UnitIsUnit(a,b)
    local n = id(a)
    return n ~= nil and n == id(b)
end
function UnitIsPlayer(token) return (id(token) or 0) > 0 end
function UnitInRaid(token) return raid[id(token)] end
function IsInRaid() return raid[player] ~= nil end
function IsInGroup() return count > 0 end
function GetNumGroupMembers() return count end
function GetNumSubgroupMembers() return subgroup end
function UnitName(token)
    local n = id(token)
    if n == player then return "Thrall" end
    if n then return n < 0 and "Vehicle"..-n or "Player"..n end
end
UnitFullName = UnitName
function UnitGUID(token)
    local n = id(token)
    if n then return (n < 0 and "Vehicle-1-" or "Player-1-")..("%08X"):format(math.abs(n)) end
end

-- SecureTemplates.lua swaps player/pet and partyN/partypetN (likewise raid).
-- The raid UI's display preference is independent of the button's toggle.
function UnitHasVehicleUI(token) return vehicles[id(token)] ~= nil end
function UnitTargetsVehicleInRaidUI(token) return vehicles[id(token)] == true end
function SetVehicleUI(token, on, targetInRaid)
    local n = assert(id(token))
    assert(n > 0)
    if on then vehicles[n] = not not targetInRaid else vehicles[n] = nil end
    refresh()
    for slot, member in pairs(slots) do
        if member == n then FIRE("UNIT_PET", slot) end
    end
end

function SetRoster(kind, ...)
    local groups = {...}
    local members, indices = {player=player,pet=-player}, {}
    local size, others = 0, 0
    assert(kind == nil and #groups == 0 or kind == "party" and #groups == 1
        or kind == "raid" and #groups > 0 and #groups <= 8)
    for _, group in ipairs(groups) do
        assert(#group <= MAX_PARTY_MEMBERS + 1)
        local mine = false
        for _, n in ipairs(group) do
            assert(n > 0 and n == math.floor(n) and not indices[n])
            size = size + 1
            indices[n] = size
            if kind == "raid" then members["raid"..size], members["raidpet"..size] = n, -n end
            if n == player then mine = true end
        end
        if mine then
            for _, n in ipairs(group) do
                if n ~= player then
                    others = others + 1
                    members["party"..others], members["partypet"..others] = n, -n
                end
            end
        end
    end
    assert(not kind or indices[player])
    slots, raid, count, subgroup = members, kind == "raid" and indices or {}, size, others
    refresh()
    FIRE("GROUP_ROSTER_UPDATE")
end

return function(token, toggle)
    local n = id(token)
    if not n and token ~= "none" then return end
    if toggle and n and vehicles[math.abs(n)] ~= nil then n = -n end
    if target ~= n then
        target = n
        refresh()
        FIRE("PLAYER_TARGET_CHANGED")
    end
end
