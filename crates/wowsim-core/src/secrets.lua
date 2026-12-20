-- Generated declarations come from pack/documentation.lua. SIM_RESTRICT(kind,
-- on) changes the client state. SIM_MEASURE_SECRET({"Combat"}, name, answer,
-- ...) supplies an observation for exactly that restriction set and tuple.
-- SIM_SECRET_ANCHOR(frame, on) supplies the object's anchoring information.
--
-- Unmeasured and intentionally outside the model: tostring and other library
-- conversions, propagation through arbitrary library calls, engine policies
-- assigning secret anchors, and per-spell or power overrides without samples.
local declaration, M, inherited, drivers, dispatch = ...
local kinds, states = declaration("kinds"), declaration("states")
local predicates = declaration("predicates")
local hasSecrets, consume, wrap, secure = hasanysecretvalues, SIM_CONSUME, secretwrap, issecure
SIM_CONSUME = nil
local state, names = {}, {}
for name, k in pairs(kinds) do
    names[k], state[k] = name, states.Inactive
end
local function active(k) return state[k] == states.Active end
function InCombatLockdown() return active(kinds.Combat) end
C_RestrictedActions = {
    GetAddOnRestrictionState = function(k) return state[k] end,
    IsAddOnRestrictionActive = active,
}

local function contextOf(restrictions)
    local current = {}
    for id=0,#names do
        if restrictions[id] == states.Active then current[#current+1] = names[id].."="..states.Active end
    end
    return #current==0 and "none" or table.concat(current, ",")
end
local context, observations = contextOf(state), {}
local function transition(k, on)
    assert(names[k] and type(on) == "boolean" and state[k] ~= states.Activating)
    if active(k) == on then return end
    state[k] = on and states.Activating or states.Inactive
    if on then
        local ok, err = pcall(dispatch, "ADDON_RESTRICTION_STATE_CHANGED", k, state[k])
        if not ok then state[k] = states.Inactive error(err, 0) end
        state[k] = states.Active
    end
    context = contextOf(state)
    if not on then dispatch("ADDON_RESTRICTION_STATE_CHANGED", k, state[k]) end
    if k == kinds.Combat then
        drivers()
        dispatch(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
    end
end
SIM_RESTRICT = transition

-- Never extrapolate a single unit, comparison pair or combined restriction
-- to its peers. Conflicting samples mean the supplied inputs are insufficient.
local function same(sample, ...)
    if sample.n ~= select("#", ...) then return false end
    for i=1,sample.n do if sample[i] ~= select(i, ...) then return false end end
    return true
end
function SIM_MEASURE_SECRET(restrictions, key, answer, ...)
    assert(predicates[key] and type(answer) == "boolean")
    local observed = {}
    for _,name in ipairs(restrictions) do observed[assert(kinds[name], name)] = states.Active end
    local at = contextOf(observed)
    local samples = observations[at] or {}
    observations[at] = samples
    local rows = samples[key] or {}
    samples[key] = rows
    for _,row in ipairs(rows) do
        if same(row, ...) then
            assert(row.answer == answer, "conflicting observations for "..key.." under "..at)
            return
        end
    end
    rows[#rows+1] = {n=select("#", ...), answer=answer, ...}
end
local anchors = setmetatable({}, {__mode="k"})
function SIM_SECRET_ANCHOR(f, on) anchors[f] = on end
function M:IsAnchoringSecret() return anchors[self] == true end
local function predicate(key, ...)
    if key == "SecretWhenAnchoringSecret" then return M.IsAnchoringSecret(...) end
    local rows = observations[context] and observations[context][key]
    if rows then
        for _,row in ipairs(rows) do
            if same(row, ...) then return row.answer end
        end
    end
    error("WoWSim: unknown secret predicate "..key.." under "..context.." (unmeasured)", 3)
end

-- Blizzard declares no link between a Should query and a return annotation.
-- Each needs its own observation.
C_Secrets = {HasSecretRestrictions=function() return true end}
for name in pairs(declaration("functions", "C_Secrets")) do
    if name:match("^Should") then
        predicates[name] = true
        C_Secrets[name] = function(...) return predicate(name, ...) end
    end
end

local function index(section)
    return setmetatable({}, {__index=function(t, name)
        local value = declaration(section, name) or false
        t[name] = value
        return value
    end})
end
local structures, events = index("structures"), index("events")
local function classify(shape, v)
    if shape == false or type(v) == "nil" then return v end
    if type(shape) == "table" then
        local out = {}
        for i,x in ipairs(v) do out[i] = classify(shape.array, x) end
        return out
    end
    if type(v) ~= "table" or not shape then return wrap(v) end
    local fields = structures[shape]
    if not fields then return wrap(v) end
    local out = {}
    for k,x in pairs(v) do out[k] = classify(fields[k], x) end
    return out
end
local function results(r, ...)
    local n, out = select("#", ...), {}
    for i=1,n do out[i] = classify(r.results[i], select(i, ...)) end
    return unpack(out, 1, n)
end

local aspects = setmetatable({}, {__mode="k"})
local function secret(r, ...)
    if r.never then return false end
    if r.always then return true end
    local marked = r.reads and aspects[(...)]
    if marked then
        for _,key in ipairs(r.reads) do if marked[key] then return true end end
    end
    if r.when then
        for _,key in ipairs(r.when) do if predicate(key, ...) then return true end end
    end
    return false
end
local function check(r, name, ...)
    if r.args == "NotAllowed" or r.args == "AllowedWhenUntainted" and not secure() then
        error(name.." cannot accept a secret argument", 3)
    end
    if r.public then
        for _,i in ipairs(r.public) do
            if issecretvalue(select(i, ...)) then error(name.." argument "..i.." must never be secret", 3) end
        end
    end
end
-- A missing unit, for example, produces no GUID. There is no value whose
-- secrecy could depend on an unmeasured predicate in that case.
local function returned(r, args, ...)
    for i=1,select("#", ...) do
        if r.results[i] ~= false and type(select(i, ...)) ~= "nil" then
            if secret(r, unpack(args, 1, args.n)) then return results(r, ...) end
            break
        end
    end
    return ...
end
local function bind(name, fn, r)
    if r.references then return fn end
    local call = fn
    if r.results then
        call = function(...)
            return returned(r, {n=select("#", ...), ...}, fn(...))
        end
    end
    if not r.args and not r.public then return call end
    return function(...)
        if hasSecrets(...) then
            check(r, name, ...)
            return call(consume(...))
        end
        return call(...)
    end
end

-- M 2026-12-04 (Sandbox.lua, Group/Auras.lua): even IsForbidden throws on a
-- forbidden object. Check the receiver at call time, including saved methods.
local forbidden = {}
local function forbid(f) forbidden[f] = true end
local function widgets(methods)
    local kindOf = M.GetObjectType
    local function method(name, fn, rules)
        return function(self, ...)
            if forbidden[self] and not secure() then
                error("calling '"..name.."' on bad self (Attempt to access forbidden object from code tainted by an AddOn)", 2)
            end
            local r = rules and rules[kindOf(self)]
            if not r then return fn(self, ...) end
            if (r.args or r.public) and hasSecrets(...) then
                check(r, name, ...)
                if r.writes then
                    aspects[self] = aspects[self] or {}
                    for _,key in ipairs(r.writes) do aspects[self][key] = true end
                end
                return fn(self, consume(...))
            end
            if r.results and secret(r, self) then return results(r, fn(self, ...)) end
            return fn(self, ...)
        end
    end
    for name, fn in pairs(methods) do
        local owners = declaration("methods", name)
        methods[name] = method(name, fn, owners and inherited(owners))
    end
end
local function install()
    Enum.AddOnRestrictionType, Enum.AddOnRestrictionState = kinds, states
    function C_ChatInfo.InChatMessagingLockdown() return active(kinds.Chat) end
    local function api(namespace, t)
        for name,fn in pairs(t) do
            if type(fn)=="function" and type(name)=="string" then
                local r = declaration("functions", namespace, name)
                if r then t[name] = bind(name, fn, r) end
            end
        end
    end
    api("", _G)
    for name,t in pairs(_G) do
        if type(name)=="string" and type(t)=="table" then api(name, t) end
    end
    widgets(M)
end
local function event(name, ...)
    local r = events[name]
    if r and r.results then return dispatch(name, returned(r, {n=select("#", ...), ...}, ...)) end
    return dispatch(name, ...)
end
return install, function(on) transition(kinds.Combat, on) end, event, widgets, forbid
