-- Loaded into WoWSim's native Lua 5.1 before boot by tools/input_latency.py: counts the Lua work
-- each dispatch of the simulated client (an input, a frame, an event) runs, split into our
-- addons' code and the simulator's own Lua that stands in for the game's C API.
--
-- Counted with Lua's count hook: every STEP virtual-machine instructions the hook samples the
-- running function, so a count is exact to within STEP a dispatch. A coroutine gets the hook as it
-- is made (Lua 5.1 keeps hooks per thread), so work a page spreads over frames is counted too.
-- Allocation is collectgarbage("count")'s growth over a dispatch with the collector stopped while
-- armed: bytes made, freed or not. A call from our code into anything not ours (a C function, the simulator's
-- widget Lua) is one API call; Lua's own library (string, table, math, pairs...) is not the API.
--
-- The clock our code reads within a frame (debugprofilestop) is the instructions run so far at
-- _INPUT_LATENCY_RATE a millisecond: work sliced by a time budget (WC.SLICE, a list's lay budget)
-- then spreads over frames as the VM's own speed would spread it, and the same each run, where the
-- wall clock (slowed by the counting) made each run differ. Everything counted is then
-- deterministic for the same code and data. With _INPUT_LATENCY_OFF no hook is set and the clock is
-- the wall's: the dispatches are timed only.
local STEP = 100
local getinfo, sethook, gc = debug.getinfo, debug.sethook, collectgarbage
local P = { armed = false, phases = {}, profile = nil, executed = 0 }
_INPUT_LATENCY = P
local counting = not _INPUT_LATENCY_OFF

local ours = {}
local function isOurs(source)
	local v = ours[source]
	if v == nil then
		-- our addons load as "@<Addon>/<File>.lua"; the simulator's own files have no folder
		v = source:match("^@[%w_]+/") ~= nil
		ours[source] = v
	end
	return v
end

local library = setmetatable({}, { __mode = "k" })
for _, t in ipairs({ _G, string, table, math, coroutine, debug }) do
	for _, v in pairs(t) do
		if type(v) == "function" then library[v] = true end
	end
end
-- pairs' and ipairs' own iterators, which no table holds (pairs' is a closure of its own, not _G.next)
library[(pairs({}))] = true
library[(ipairs({}))] = true
-- globals the simulator defines that stand for the game's API
for _, name in ipairs({ "GetTime", "debugprofilestop", "GetCursorPosition", "IsHardwareEvent", "InCombatLockdown",
	"GetMouseFocus", "GetPhysicalScreenSize", "PlayerPosition", "date", "FIRE", "TRIGGER" }) do
	if _G[name] then library[_G[name]] = nil end
end

local phase
local function where(info)
	return info.short_src .. ":" .. (info.linedefined or 0)
end
local function sample(prof)
	-- inclusive: every distinct function on the stack; self: the running one
	-- levels: getinfo, sample, counted, hook, then the running function
	local seen, level = {}, 3
	while true do
		local info = getinfo(level + 1, "S")
		if not info then break end
		if info.what ~= "C" and info.what ~= "main" then
			local key = where(info)
			if not seen[key] then
				seen[key] = true
				prof.incl[key] = (prof.incl[key] or 0) + STEP
			end
			if level == 3 then prof.self[key] = (prof.self[key] or 0) + STEP end
		end
		level = level + 1
	end
end
local function counted(event, p)
	if event == "count" then
		local info = getinfo(3, "S")
		if info and isOurs(info.source) then
			p.ours = p.ours + STEP
			if P.sampling then sample(P.profile) end
		else
			p.sim = p.sim + STEP
		end
	else
		local callee = getinfo(3, "Sf")
		if callee and not library[callee.func] and not isOurs(callee.source) then
			local caller = getinfo(4, "S")
			-- a for loop's iterator made by the library (string.gmatch's) is the loop, not the API
			if caller and isOurs(caller.source) and (callee.what ~= "C" or getinfo(3, "n").name ~= "(for generator)") then
				p.api = p.api + 1
				if P.sampling then
					local name = getinfo(3, "n").name or "?"
					P.profile.api[name] = (P.profile.api[name] or 0) + 1
				end
			end
		end
	end
end
local function hook(event)
	if event == "count" then P.executed = P.executed + STEP end
	local p = phase
	if not p then return end
	-- the hook's own tables (getinfo's) are not the code's allocation: taken out of the phase's growth
	local before = gc("count")
	counted(event, p)
	p.hook = p.hook + (gc("count") - before)
end
-- always counting, for the clock; calls too while armed. Every coroutine is known, to arm it
local threads = setmetatable({}, { __mode = "k" })
local function set(thread)
	local mask = P.armed and "c" or ""
	if thread then sethook(thread, hook, mask, STEP) else sethook(hook, mask, STEP) end
end
local function setAll()
	if not counting then return end
	set()
	for co in pairs(threads) do set(co) end
end
setAll()
local create = coroutine.create
function coroutine.create(fn)
	local co = create(fn)
	threads[co] = true
	if counting then set(co) end
	return co
end
function coroutine.wrap(fn)
	local co = coroutine.create(fn)
	local wrapped = function(...)
		local r = { coroutine.resume(co, ...) }
		if not r[1] then error(r[2], 2) end
		return unpack(r, 2)
	end
	library[wrapped] = true
	return wrapped
end
-- these stand in for the library's own, so they are the library
library[coroutine.create], library[coroutine.wrap] = true, true

local wall = debugprofilestop
if counting then
	local rate = assert(_INPUT_LATENCY_RATE, "the clock's rate: instructions a millisecond")
	function debugprofilestop() return P.executed / rate end
end
local function begin(name)
	local p = { name = name, ours = 0, sim = 0, api = 0, hook = 0 }
	p.bytes0, p.t0 = gc("count"), wall()
	return p
end
local function finish(p)
	p.ms = wall() - p.t0
	p.bytes = math.floor((gc("count") - p.bytes0 - p.hook) * 1024 + 0.5)
	p.t0, p.bytes0, p.hook = nil, nil, nil
	local list = P.phases
	list[#list + 1] = p
	-- between dispatches, uncounted: a full collection once the heap has doubled since the last,
	-- Lua's own default pause (200%), so a long watch over a large save stays in memory
	if gc("count") > 2 * P.live then
		gc("collect")
		gc("stop")
		P.live = gc("count")
	end
end

local function phased(name, fn)
	return function(...)
		if not P.armed or phase then return fn(...) end
		phase = begin(name)
		local ok, err = pcall(fn, ...)
		local p = phase
		phase = nil
		finish(p)
		if not ok then error(err, 0) end
	end
end
-- every entry point the simulator's host calls by name, so each dispatch is one phase
local dispatch = debug.getregistry().dispatch
for _, name in ipairs({ "tick", "event", "trigger", "click", "mouse", "keyboard", "combat" }) do
	dispatch[name] = phased(name == "tick" and "frame" or name, dispatch[name])
end
-- L2 and R2: the host calls session.lua's PanelFocus, standing in for Blizzard's focus paging
PanelFocus = phased("focus", PanelFocus)

function P.Arm(profile)
	P.phases = {}
	P.profile = profile and { incl = {}, self = {}, api = {} } or nil
	-- sampling: the profile collects while true; the caller turns it off before the standing frames
	P.sampling = not not profile
	gc("collect")
	gc("stop")
	P.live = gc("count")
	P.armed = true
	setAll()
end
-- fn run unhooked on this thread: the harness's own reads, never the code measured, nor its clock
function P.Quiet(fn, ...)
	sethook()
	local ok, a = pcall(fn, ...)
	if counting then set() end
	if not ok then error(a, 0) end
	return a
end
function P.Disarm()
	P.armed = false
	setAll()
	gc("restart")
	local out = { phases = P.phases }
	if P.profile then
		out.incl, out.self, out.api = P.profile.incl, P.profile.self, P.profile.api
	end
	P.phases, P.profile, P.sampling = {}, nil, false
	return out
end

-- this VM's speed: instructions a millisecond over a fixed mix of table, string and arithmetic
-- work, counted hooked and timed unhooked (the best of five)
function P.Rate()
	local function work()
		local t, s = {}, 0
		for i = 1, 200000 do
			local k = i % 64 + 1
			t[k] = (t[k] or 0) + i * 0.5
			if i % 16 == 0 then s = s + #tostring(i) end
		end
		return s
	end
	local n = 0
	sethook(function() n = n + 1 end, "", 1)
	work()
	sethook()
	local best
	for _ = 1, 5 do
		local t0 = wall()
		work()
		local ms = wall() - t0
		best = best and math.min(best, ms) or ms
	end
	if counting then set() end
	return math.floor(n / best + 0.5)
end
