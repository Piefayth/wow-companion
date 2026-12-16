-- Count VM instructions in the simulator and addon, and calls across their boundary.
local getinfo, gc = debug.getinfo, collectgarbage
local P = { armed = false, phases = {} }
_INPUT_LATENCY = P
local counting = ...
local wall = debugprofilestop
if counting then
	debug.counter()
	-- The nearest power of two to this PC's measured 127809 instructions/ms.
	-- Equal spans must subtract exactly, even at different offsets (WC.Perf.Call).
	function debugprofilestop() return debug.instructions() / 2^17 end
	math.randomseed(1)
	local calendar = date
	function date(format, at)
		format = format or "%c"
		return calendar(format:sub(1, 1) == "!" and format or "!" .. format, at or time())
	end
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

local phase, profileKB
local function sample(value)
	local before = gc("count")
	local prof = P.profile
	if type(value) ~= "number" then
		local name = value or "?"
		prof.api[name] = (prof.api[name] or 0) + 1
	else
		local seen, level = {}, 2
		while true do
			local info = getinfo(level, "S")
			if not info then break end
			if info.what == "Lua" then
				local key = info.short_src .. ":" .. info.linedefined
				if not seen[key] then
					seen[key] = true
					prof.incl[key] = (prof.incl[key] or 0) + value
				end
				if level == 2 then prof.self[key] = (prof.self[key] or 0) + value end
			end
			level = level + 1
		end
	end
	profileKB = profileKB + gc("count") - before
end

local function phased(name, fn)
	return function(...)
		if not P.armed or phase then return fn(...) end
		phase, profileKB = true, 0
		if counting then debug.counter(library, P.sampling and sample) end
		local before, start = gc("count"), not counting and wall()
		local ok, err = pcall(fn, ...)
		local bytes = (gc("count") - before - profileKB) * 1024
		local ms = start and wall() - start or 0
		local ours, api
		if counting then ours, api = debug.counter() end
		P.phases[#P.phases + 1] = {name=name, ours=ours or 0, api=api or 0, bytes=bytes, ms=ms}
		if name == "frame" then
			P.frames = P.frames + 1
			if P.watch and P.frames <= P.observe then
				P.states[#P.states + 1] = { P.frames, P.Quiet(P.watch) }
				if P.frames == P.observe then P.sampling = false end
			end
		end
		phase = false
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
	P.phases, P.states, P.frames, P.observe, P.watch = {}, {}, 0, 0, nil
	P.profile = profile and { incl = {}, self = {}, api = {} } or nil
	-- sampling: the profile collects while true; the caller turns it off before the standing frames
	P.sampling = not not profile
	gc("collect")
	gc("stop")
	P.armed = true
end
function P.Watch(observe, fn)
	P.observe, P.watch = observe, fn
	P.states[#P.states + 1] = { P.frames, P.Quiet(fn) }
	if P.frames >= observe then P.sampling = false end
	return P.frames
end
function P.Quiet(fn)
	if counting then debug.counter(false) end
	local state = fn()
	if counting then debug.counter() end
	return state
end
function P.Disarm()
	P.armed, P.watch = false, nil
	gc("restart")
	local out = { phases = P.phases, states = P.states }
	if P.profile then
		out.incl, out.self, out.api = P.profile.incl, P.profile.self, P.profile.api
	end
	P.phases, P.states, P.profile, P.sampling = {}, {}, nil, false
	return out
end
