-- Count VM instructions in the simulator and addon, and calls across their boundary.
local getinfo, gc = debug.getinfo, collectgarbage
local per_ms = ...
local wall = debugprofilestop
if per_ms then
	debug.counter()
	function debugprofilestop() return debug.instructions() / per_ms end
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

local run, phase, profileKB, frames, previous
local function screen()
	if per_ms then debug.counter(false) end
	local state = ScreenState()
	if per_ms then debug.counter() end
	return state
end

local function sample(value)
	local before = gc("count")
	local prof = run.profile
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
		if not run or phase then return fn(...) end
		phase, profileKB = true, 0
		if per_ms then debug.counter(library, run.profile and frames < run.observe and sample) end
		local before, start = gc("count"), not per_ms and wall()
		local ok, err = pcall(fn, ...)
		local bytes = (gc("count") - before - profileKB) * 1024
		local ms = start and wall() - start or 0
		local ours, api
		if per_ms then ours, api = debug.counter() end
		run.phases[#run.phases + 1] = {name=name, ours=ours or 0, api=api or 0, bytes=bytes, ms=ms}
		if name == "frame" then
			frames = frames + 1
			local state = screen()
			if state ~= previous then run.settle = frames end
			previous = state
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

_INPUT_LATENCY = {}
function _INPUT_LATENCY.Arm(options)
	frames, previous = 0, screen()
	gc("collect")
	gc("stop")
	run = { phases = {}, settle = 0, observe = options.observe }
	if options.profile then run.profile = { incl = {}, self = {}, api = {} } end
end
function _INPUT_LATENCY.Remaining()
	assert(frames <= run.observe, "input exceeded observation interval")
	return run.observe - frames
end
function _INPUT_LATENCY.Disarm()
	local out = run
	run = nil
	gc("restart")
	return out
end
