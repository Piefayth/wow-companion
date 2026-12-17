-- Count VM instructions in the simulator and addon, and calls across their boundary.
local getinfo, gc = debug.getinfo, collectgarbage
local per_ms = ...
local wall = WOWSIM_WALL_MS
local origin = 0
local function seed() math.randomseed(1) end
if per_ms then
	debug.counter()
	function debugprofilestop() return (debug.instructions() - origin) / per_ms end
	seed()
	local calendar = date
	function date(format, at)
		format = format or "%c"
		return calendar(format:sub(1, 1) == "!" and format or "!" .. format, at or time())
	end
end

local run, phase, profileKB, frames
local function screen()
	if per_ms then debug.counter(false) end
	local state = ScreenFingerprint()
	if per_ms then debug.counter() end
	return state
end

-- A stack sample every run.every addon instructions: functions inclusive and self, and the
-- line running (self) in the innermost function.
local function sample(value)
	local before = gc("count")
	local prof = run.profile
	if type(value) ~= "number" then
		local name = value or "?"
		prof.api[name] = (prof.api[name] or 0) + 1
	else
		local seen, level = {}, 2
		while true do
			local info = getinfo(level, "Sl")
			if not info then break end
			if info.what == "Lua" then
				local key = info.short_src .. ":" .. info.linedefined
				if not seen[key] then
					seen[key] = true
					prof.incl[key] = (prof.incl[key] or 0) + value
				end
				if level == 2 then
					prof.self[key] = (prof.self[key] or 0) + value
					local at = info.short_src .. ":" .. info.currentline
					prof.lines[at] = (prof.lines[at] or 0) + value
				end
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
		if per_ms then debug.counter(true, run.profile and frames < run.observe and sample, run.every) end
		local before, start = gc("count"), not per_ms and wall()
		if run.alloc then debug.alloctrace(name ~= "frame" and "press" or frames < run.observe and "observe" or "reference") end
		local ok, err = pcall(fn, ...)
		if run.alloc then debug.alloctrace() end
		local bytes = (gc("count") - before - profileKB) * 1024
		local ms = start and wall() - start or 0
		local ours, api, blocks
		if per_ms then ours, api, blocks = debug.counter() end
		local row = {name=name, ours=ours or 0, blocks=blocks or 0, api=api or 0, bytes=bytes, ms=ms}
		run.phases[#run.phases + 1] = row
		if name == "frame" then
			frames = frames + 1
			if run.watch then
				if per_ms then debug.counter(false) end
				row.watch = run.watch(frames)
				if per_ms then debug.counter() end
				-- a split closes the profile so far, labelled, and opens the next
				local split = row.watch and row.watch.split
				if split and run.profile then
					run.profiles[#run.profiles + 1] = { upto = frames, label = split, profile = run.profile }
					run.profile = { incl = {}, self = {}, api = {}, lines = {} }
				end
			else
				local state = screen()
				if state ~= run.screen then
					run.screen, run.settle = state, frames
				end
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

_INPUT_LATENCY = {}
-- Start the same timeline before navigation. Rewinding at the press would
-- make auction reads made during setup appear to come from the future.
function _INPUT_LATENCY.Arm()
	if per_ms then
		seed()
		dispatch.resetTime()
		origin = debug.instructions()
	end
end
function _INPUT_LATENCY.Press(options)
	frames = 0
	run = { phases = {}, settle = 0, observe = options.observe, screen = screen() }
	-- Lua 5.1 marks a weak-keyed table's values strongly, so what hangs from a key that just died
	-- outlives one collection: collect until nothing more is freed, or the heap an input grows by
	-- depends on where the last incremental cycle happened to end.
	local heap
	repeat
		heap = gc("count")
		gc("collect")
	until gc("count") >= heap
	gc("stop")
	if options.profile then run.profile = { incl = {}, self = {}, api = {}, lines = {} } end
	-- the allocation trace (src/alloc.rs): kept outside Lua until debug.allocreport after the last run
	if options.alloc then
		run.alloc = true
		debug.allocrun()
	end
	if per_ms then
		seed()
		origin = debug.instructions()
	end
end
-- From now on, each frame's work and what watch(frame) says of it, collecting as the game does
-- (a startup outlives any heap a stopped collector could hold): bytes are net growth. A profile
-- samples every `every` addon instructions, split wherever watch's answer names a split.
function _INPUT_LATENCY.Startup(watch, options)
	frames = 0
	run = { phases = {}, settle = 0, observe = math.huge, watch = watch, every = options.every, profiles = {} }
	if options.profile then run.profile = { incl = {}, self = {}, api = {}, lines = {} } end
	if per_ms then
		seed()
		origin = debug.instructions()
	end
end
function _INPUT_LATENCY.Remaining()
	assert(frames <= run.observe, "input exceeded observation interval")
	return run.observe - frames
end
function _INPUT_LATENCY.Disarm()
	local out = run
	run = nil
	gc("restart")
	out.watch = nil
	return out
end
