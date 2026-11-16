-- Trial (2026-11-16, removed after): a party wheel whose slots are the
-- group's members, filled by secure code each time it opens, so it holds in a
-- fight while the roster changes. A hidden SecureGroupHeader keeps one button
-- per member (it reassigns units in combat itself); the wheel "healtrial"
-- (five slots) has its open button wrapped so that, before the ring shows,
-- each slot becomes "target" on a member's unit. Measures: the header's units
-- following joins and leaves, in and out of a fight, and the press targeting
-- in a fight. Logged to WowCompanionWheelDB.healTrial (newest 200 lines),
-- read live through the data strip or after a reload.

local KEY, SLOTS = "healtrial", 5

local function Log(text)
    local db = WowCompanionWheelDB
    if not db then return end
    db.healTrial = db.healTrial or {}
    local log = db.healTrial
    log[#log + 1] = ("%s %s %s"):format(date("%H:%M:%S"), InCombatLockdown() and "fight" or "calm", text)
    while #log > 200 do table.remove(log, 1) end
end

local header = CreateFrame("Frame", "WCHealTrialHeader", UIParent, "SecureGroupHeaderTemplate")
header:SetAttribute("template", "SecureActionButtonTemplate")
header:SetAttribute("showPlayer", true)
header:SetAttribute("showSolo", true)
header:SetAttribute("showParty", true)
header:SetAttribute("showRaid", true)
header:SetAttribute("groupFilter", "1,2,3,4,5,6,7,8")
header:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -500, 500)
header:SetAlpha(0)

local handler = CreateFrame("Frame", "WCHealTrialHandler", UIParent, "SecureHandlerBaseTemplate")
SecureHandlerSetFrameRef(handler, "header", header)
SecureHandlerSetFrameRef(handler, "ring", WCWheelRing)

-- before the wheel's own open snippet: each slot a member's unit, the rest a
-- note that nobody is there
local FILL = [[
    local header, ring = self:GetFrameRef("header"), self:GetFrameRef("ring")
    local n = 0
    for _, child in ipairs(newtable(header:GetChildren())) do
        local unit = child:GetAttribute("unit")
        if unit and child:IsShown() and n < ]] .. SLOTS .. [[ then
            n = n + 1
            ring:SetAttribute("]] .. KEY .. [[-type-" .. n, "target")
            ring:SetAttribute("]] .. KEY .. [[-attr-" .. n, "unit")
            ring:SetAttribute("]] .. KEY .. [[-value-" .. n, unit)
        end
    end
    for i = n + 1, ]] .. SLOTS .. [[ do
        ring:SetAttribute("]] .. KEY .. [[-type-" .. i, "macro")
        ring:SetAttribute("]] .. KEY .. [[-attr-" .. i, "macrotext")
        ring:SetAttribute("]] .. KEY .. [[-value-" .. i, "/run WC.Say('Heal trial: nobody in this slot')")
    end
]]

local function Units()
    local parts = {}
    for i, child in ipairs({ header:GetChildren() }) do
        local unit = child:GetAttribute("unit")
        local name = unit and not InCombatLockdown() and UnitName(unit) or nil
        parts[#parts + 1] = ("%d=%s%s%s"):format(i, tostring(unit), name and ("(" .. name .. ")") or "",
            child:IsShown() and "" or "[hidden]")
    end
    return table.concat(parts, " ")
end

local wrapped = false
local function Setup()
    local db = WowCompanionWheelDB
    db.wheels[KEY] = db.wheels[KEY] or { label = "Heal trial", slots = {} }
    local slots = db.wheels[KEY].slots
    for i = 1, SLOTS do
        slots[i] = slots[i] or { macrotext = "/run WC.Say('Heal trial: nobody in this slot')", label = "Member " .. i, icon = 134400 }
    end
    WCWheel.Rebuild(true)
    header:Show()
    local open = _G["WCWheel_" .. KEY]
    if open and not wrapped then
        SecureHandlerWrapScript(open, "OnClick", handler, FILL)
        open:HookScript("PostClick", function()
            local ring, picked = WCWheelRing, {}
            for i = 1, SLOTS do picked[i] = tostring(ring:GetAttribute(KEY .. "-value-" .. i)) end
            Log("opened: " .. table.concat(picked, ", "))
        end)
        wrapped = true
    end
    Log("ready: " .. Units())
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" or (event == "PLAYER_REGEN_ENABLED" and not wrapped) then
        if not InCombatLockdown() then Setup() end
    elseif event == "GROUP_ROSTER_UPDATE" then
        -- the header reassigns on the same event: read it a moment after
        C_Timer.After(0.2, function() Log("roster: " .. Units()) end)
    elseif event == "PLAYER_TARGET_CHANGED" then
        -- UnitIsUnit can be a secret value in a fight: said so, never tested
        local found = "none"
        local units = { "player" }
        for i = 1, 4 do units[#units + 1] = "party" .. i end
        if IsInRaid() then for i = 1, 40 do units[#units + 1] = "raid" .. i end end
        for _, unit in ipairs(units) do
            local ok, same = pcall(UnitIsUnit, "target", unit)
            if ok and issecretvalue and issecretvalue(same) then
                found = "secret"
                break
            elseif ok and same then
                found = unit
                break
            end
        end
        Log("target: " .. found)
    else
        Log(event == "PLAYER_REGEN_DISABLED" and "fight starts: " .. Units() or "fight ends: " .. Units())
    end
end)
