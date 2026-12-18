-- The test display has unit parent scale.
local make = CreateFrame
function CreateFrame(...)
    local f = make(...)
    function f:SetIgnoreParentScale() end
    return f
end
function print() end
function UnitGUID(unit) if unit == "player" then return "Player-5827-00000001" end end
local sounds, nextHandle = {}, 0
function PlaySoundFile(path)
    nextHandle = nextHandle + 1
    sounds[nextHandle] = path
    return true, nextHandle
end
function StopSound(id) sounds[id] = nil end
function C_Sound.IsPlaying(id)
    local set, n = (sounds[id] or ""):lower():match("[/\\]g(%d+)%-(%d%d%d)%.wav$")
    if not set then return false end
    due = {tonumber(set), tonumber(n)}
    if falseRing then falseRing = false return true end
    for _, r in ipairs(rung) do
        if r[1] == due[1] and r[2] == due[2] then return true end
    end
    return false
end

local roots, variables = {}, {}
for name, spec in pairs(Specs) do
    roots[#roots+1] = name
    for _, key in ipairs({"SavedVariables", "SavedVariablesPerCharacter"}) do
        for var in (spec.meta[key] or ""):gmatch("[^, ]+") do variables[var] = name end
    end
    for i, file in ipairs(spec.files) do
        spec.files[i] = assert(loadstring(file.source, "@" .. name .. "/" .. file.name))
    end
end
for i=1,512 do
    Specs[("WowCompanion_S%03d"):format(i)] = {meta={LoadOnDemand="1"},requires={},optional={}}
end
local function read()
    WowCompanion_Mail = nil
    if mail then assert(loadstring(mail, "@Mail.lua"))() end
end
local encoding = C_EncodingUtil
function Save()
    local values = {}
    for var in pairs(variables) do values[var] = _G[var] end
    return encoding.EncodeBase64(encoding.SerializeCBOR(values))
end
local saved
local function load(name)
    local files = Specs[name].files
    if not files then
        read()
        local m = WowCompanion_Mail
        reads[#reads+1] = {WC.Link.Slots(), due, m and m.session == WowCompanionLinkDB.loads and m.bell or false}
        return
    end
    local ns = {}
    for _, fn in ipairs(files) do fn(name, ns) end
    for var, value in pairs(saved) do if variables[var] == name then _G[var] = value end end
end

-- Snapshot the resolved load order before executing any addon.
local step, problem = Install(Specs, load, FIRE)(roots)
assert(not problem, problem)
function Boot(save, uptime, reload)
    saved = save and encoding.DeserializeCBOR(encoding.DecodeBase64(save)) or {}
    while step() do end
    saved = nil
    read()
    function IsLoggedIn() return true end
    FIRE("VARIABLES_LOADED")
    FIRE("PLAYER_LOGIN")
    REPLAY_APPLIED = REPLAY_APPLIED or {}
    local function keep(inbox)
        REPLAY_APPLIED[#REPLAY_APPLIED + 1] = tostring(inbox.text)
    end
    WC.Link.Handle("notice", keep)
    WC.Chat.Line = function(text) keep({text=text}) end
    WC.Link.Handle("line", function(m)
        if m.job then
            local model = WC.Jobs.Model()
            assert(model:Job(m.job) and (m.who == "you" or model:Ended(m.job)), "line preceded its job")
        end
        keep({text="l"..m.text:sub(2)})
    end)
    WC.Link.Handle("status", keep, function() REPLAY_APPLIED[#REPLAY_APPLIED + 1] = false end)
    WC.Link.Handle("receipt", function(inbox)
        REPLAY_APPLIED[#REPLAY_APPLIED + 1] = inbox.key .. "<" .. inbox.answer.binding
    end)
    local clock, at = GetTime, GetTime()
    function GetTime() return uptime + clock() - at end
    FIRE("PLAYER_ENTERING_WORLD", not reload, reload)
    return WowCompanionLinkDB.loads
end

function Panel()
    local st = WowCompanionPanelsDB and WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""]
    if type(st) ~= "table" or not st.rev then return nil end
    local top = st.open and st.history[st.active or #st.history]
    local pages, twice = {}, false
    for _, entry in ipairs(st.history) do
        if pages[entry.page] then twice = entry.page end
        if entry.page then pages[entry.page] = true end
    end
    return st.rev, top and top.spec and top.spec.title or false, twice
end
