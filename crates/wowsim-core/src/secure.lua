-- Each owner has its own restricted globals. A snippet can reach frames only
-- through handles, including when it fires an ordinary (unprivileged) script.
local m, targetUnit = ...
local frames, handles, methods = {}, {}, {}
local mt = {__index=methods}
local function handle(f)
    if not f then return end
    if not handles[f] then
        local h = setmetatable({}, mt)
        handles[f], frames[h] = h, f
    end
    return handles[f]
end
function methods:Show() m.SetShown(frames[self], true) end
function methods:Hide() m.SetShown(frames[self], false) end
function methods:GetParent() return handle(m.GetParent(frames[self])) end
function methods:GetFrameRef(k) return handle(m.GetFrameRef(frames[self], k)) end
local function scalar(v)
    local t = type(v)
    if t=="string" or t=="number" or t=="boolean" then return v end
end
function methods:GetAttribute(k) return scalar(m.GetAttribute(frames[self], k)) end
function methods:SetAttribute(k,v) m.SetAttribute(frames[self], k, scalar(v)) end
-- RestrictedFrames.lua accepts a protected relative handle, never a global frame name.
function methods:SetPoint(point,relative,...)
    local to = frames[relative]
    assert(to and m.IsProtected(to), "Invalid relative frame handle")
    m.SetPoint(frames[self],point,to,...)
end
for _,name in ipairs({"GetName","IsShown","IsVisible","ClearBindings","SetBindingClick","SetAlpha","GetAlpha",
    "GetRect","ClearAllPoints","GetFrameLevel"}) do
    methods[name] = function(self,...) return m[name](frames[self],...) end
end
local globals = {
    strlen=string.len, strsub=string.sub, strfind=string.find,
    GetGamePadState=function() return C_GamePad.GetDeviceMappedState() end,
    PlayerInCombat=InCombatLockdown, type=type, tonumber=tonumber, tostring=tostring,
    pairs=pairs, ipairs=ipairs, select=select, unpack=unpack, assert=assert, error=error,
    min=math.min, max=math.max, floor=math.floor, abs=math.abs, newtable=function(...) return {...} end,
}
local contexts = {}
local function compile(owner, args, source)
    local ctx = contexts[owner]
    if not ctx then
        ctx = {env=setmetatable({}, {__index=globals}), code={}}
        contexts[owner] = ctx
    end
    local cache = ctx.code[args]
    if not cache then cache={} ctx.code[args]=cache end
    if not cache[source] then
        local chunk = assert(loadstring("return function(self,owner,"..args..") local control=owner\n"..source.."\nend", "@secure"))
        cache[source] = setfenv(chunk, ctx.env)()
    end
    return cache[source]
end
-- a snippet is Blizzard's secure code (security.lua's SIM_SECURE)
local function run(f, owner, args, source, ...)
    return SIM_SECURE(compile(owner,args,source),handle(f),handle(owner),...)
end
function methods:RunAttribute(name,...)
    local f = frames[self]
    return run(f,f,"...",m.GetAttribute(f,name),...)
end
function SecureHandlerSetFrameRef(f,k,v) f:SetFrameRef(k,v) end
function SecureHandlerExecute(owner,body) run(owner,owner,"...",body) end

-- SecureTemplates.lua resolves the modified attributes inside the wrapped OnClick.
local buttons = {LeftButton="1",RightButton="2",MiddleButton="3"}
local function attribute(f,button,name)
    local suffix = buttons[button] or button:match("^Button(%d+)$") or "-"..button
    local prefix = (IsAltKeyDown() and "alt-" or "")..(IsControlKeyDown() and "ctrl-" or "")..
        (IsShiftKeyDown() and "shift-" or "")
    return m.GetAttribute(f,prefix..name..suffix) or m.GetAttribute(f,"*"..name..suffix)
        or m.GetAttribute(f,prefix..name) or m.GetAttribute(f,"*"..name) or m.GetAttribute(f,name)
end
local function macro(text)
    for line in text:gmatch("[^\r\n]+") do
        local code = line:match("^/run%s+(.+)") or line:match("^/script%s+(.+)")
        if code then assert(loadstring(code))() end
        -- SlashCommands.lua CLICK. A macro cannot click another macro (M 2026-12-06).
        local click = line:match("^/click%s+(.+)")
        local args = click and SecureCmdOptionParse(click)
        if args then
            local name,button,edge = args:match("^(%S+)%s*(%S*)%s*(%S*)$")
            local to = _G[name]
            if button == "" then button = "LeftButton" end
            if type(to) == "userdata" and to:IsObjectType("Button") and attribute(to,button,"type") ~= "macro" then
                to:Click(button,edge == "1" or edge == "true")
            end
        end
    end
end
local function action(f,button,down)
    if (down == true) ~= (m.GetAttribute(f,"useOnKeyDown") == true) then return end
    local kind = attribute(f,button,"type")
    if kind == "macro" and SIM_PRESS(f,kind) then
        macro(attribute(f,button,"macrotext") or "")
    elseif kind == "target" and SIM_PRESS(f,kind) then
        targetUnit(attribute(f,button,"unit"),attribute(f,button,"toggleForVehicle"))
    elseif kind == "click" then
        local to = attribute(f,button,"clickbutton")
        if to then to:Click(button,false) end
    end
end
local templates = {
    SecureActionButtonTemplate={OnClick=action},
    SecureUnitButtonTemplate={OnClick=action},
    SecureHandlerClickTemplate={OnClick="_onclick"},
    SecureHandlerShowHideTemplate={OnShow="_onshow",OnHide="_onhide"},
    SecureHandlerStateTemplate={OnAttributeChanged="_onstate-"},
    SecureHandlerAttributeTemplate={OnAttributeChanged="_onattributechanged"},
}
local arguments = {OnClick="button,down",PreClick="button,down",PostClick="button,down",OnAttributeChanged="name,value"}
local handlers, wraps = {}, {}
local function attach(f, template)
    for name in template:gmatch("[^,%s]+") do
        for script,key in pairs(templates[name] or {}) do
            handlers[f] = handlers[f] or {}
            handlers[f][script] = key
        end
    end
end
function SecureHandlerWrapScript(f, script, owner, before, after)
    local group = wraps[f] or {}
    wraps[f] = group
    local stack = group[script] or {}
    group[script] = stack
    stack[#stack+1] = {owner=owner,before=before,after=after}
end
function SecureHandlerUnwrapScript(f, script)
    local stack = wraps[f] and wraps[f][script]
    local wrap = stack and table.remove(stack)
    if wrap then return wrap.owner,wrap.before,wrap.after end
end
local function dispatch(f, script, fn, ...)
    local stack = wraps[f] and wraps[f][script]
    local args = arguments[script] or "..."
    if stack then
        for i=#stack,1,-1 do
            local w = stack[i]
            if w.before and run(f,w.owner,args,w.before,...) == false then return end
        end
    end
    local key = handlers[f] and handlers[f][script]
    if key == action then
        action(f,...)
    elseif key == "_onstate-" then
        local name,value = ...
        local state = name:match("^state%-(.+)")
        local body = state and m.GetAttribute(f,key..state)
        if body then run(f,f,"stateid,newstate",body,state,value) end
    elseif key then
        local body = m.GetAttribute(f,key)
        if body then run(f,f,args,body,...) end
    end
    if fn then SIM_INSECURE(fn,f,...) end
    if stack then
        for i=1,#stack do
            local w = stack[i]
            if w.after then run(f,w.owner,args,w.after,...) end
        end
    end
end
return attach,dispatch
