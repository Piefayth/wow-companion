local errs = {}
local WATCH = {}
ERRCOUNT = 0
local function errfn(e)
	local who = CURRENT or "?"
	ERRCOUNT = ERRCOUNT + 1
	LASTERR = tostring(e)
	errs[who] = (errs[who] or 0) + 1
	FIRSTERR[who] = FIRSTERR[who] or {}
	if #FIRSTERR[who] < 3 then FIRSTERR[who][#FIRSTERR[who] + 1] = tostring(e) end
end
ERRORS = errfn
PROFILE, LONGEST, INSTRUCTIONS = {}, {}, {}
-- Identify anonymous listeners by source and first dispatch, independent of
-- line numbers, checkout paths and the VM's addresses.
local labels, serial = setmetatable({}, {__mode = "k"}), {}
function HandlerLabel(owner, fn)
	if owner.name then return owner.name end
	if not labels[owner] then
		local source = debug.getinfo(fn, "S").source
		serial[source] = (serial[source] or 0) + 1
		labels[owner] = source .. "#" .. serial[source]
	end
	return labels[owner]
end
local CALL = {}
local function place(level)
	local at = debug.getinfo(level, "Sl")
	return at and ((at.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(at.currentline))
end
local function poll()
	if SAMPLING then
		local key = place(3)
		if key then
			PROFILE[key] = (PROFILE[key] or 0) + 1
			local stack = key
			for level = 4, 12 do
				local at = place(level)
				if not at then break end
				if not at:find("^%[C%]") then stack = stack .. " < " .. at end
			end
			CALL[stack] = (CALL[stack] or 0) + 1
		end
	end
	if collectgarbage("count") > HEAPLIMIT then
		if not OVER then OVER = (WATCH.what or "?") .. "\n" .. debug.traceback("", 2) end
		error("HEAP LIMIT", 2)
	end
	-- raised again at every count past it, so a loop that catches errors itself is still left
	if WATCH.what and WORK_INSTRUCTIONS() - WATCH.at > WATCHDOG then
		if not WATCH.said then
			WATCH.said = true
			HUNG[#HUNG + 1] = WATCH.what .. "\n" .. debug.traceback("", 2)
		end
		error("WATCHDOG: " .. WATCH.what, 2)
	end
end
function RUN(what, who, fn, ...)
	local outer, caller, samples = WATCH, CURRENT, CALL
	if type(fn) ~= "function" then errfn(what .. ": " .. tostring(fn)) return 0, false, 0 end
	CURRENT = who
	WATCH = { at = WORK_INSTRUCTIONS(), what = what }
	CALL = {}
	local t, w0, faults = WOWSIM_WALL_MS(), WORK_INSTRUCTIONS(), FAULTS()
	local args, n = { ... }, select("#", ...)
	local ok, e = xpcall(function() return fn(unpack(args, 1, n)) end,
		function(e) return tostring(e) .. "\n" .. debug.traceback("", 2) end)
	local ms, ticks = WOWSIM_WALL_MS() - t, WORK_INSTRUCTIONS() - w0
	INSTRUCTIONS[what] = (INSTRUCTIONS[what] or 0) + ticks
	if COUNTING then
		if not LONGEST[what] or ticks > LONGEST[what].ticks then
			local top = {}
			for stack, n in pairs(CALL) do top[#top + 1] = { stack, n } end
			table.sort(top, function(a, b) return a[2] > b[2] end)
			LONGEST[what] = { what = what, ms = ms, ticks = ticks, top = top, frame = FRAMENO, faults = FAULTS() - faults }
		end
	end
	if not ok then errfn(e) end
	WATCH, CURRENT, CALL = outer, caller, samples
	return ms, ok, ticks
end
return poll
