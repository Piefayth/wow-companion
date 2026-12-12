-- How fast our Lua is, kept so the slow parts can be found and made faster.
-- Two layers:
--   * the game's own profiler (C_AddOnProfiler, on in this client): time per
--     addon, every frame. A frame where any addon took over SPIKE_MS is a spike,
--     saved with when, where and what of ours ran in it (WowCompanionDB.perf,
--     through reloads)
--   * spans, inside an addon: WC.Perf.Call(label, fn, ...) runs fn under pcall
--     and times it; WC.Perf.Wrap(label, fn) gives fn timed. The engine runs every
--     module's events and messages through it ("Module EVENT"); anything else of
--     ours is wrapped where a spike points
--   * traces, a piece of work followed whole by the addon doing it: WC.Perf.Trace(kind,
--     record) keeps the last TRACES of a kind (WowCompanionDB.perf.traces, through
--     reloads), WC.Perf.Describe(kind, fn) is the owner's way to write one, and
--     WC.Perf.TraceText(kind, n) the newest n so written (the arrow's plans: "plan")
-- Read it: WC.Perf.Text() through the strip (python -I tools/guard.py tools/perf.py;
-- perf.py plans [n] for the plans).
-- Measure a change: WC.Perf.Bench(fn, n), the game's MeasureCall n times.
WC.Perf = WC.Perf or {}
do
	local P = WC.Perf
	local SPIKE_MS = 5
	local KEEP = 300
	-- a kind's traces kept: a session's trips with room to compare before and after a change; a plan's is
	-- about 400 of the save's 262,143 constants (Engine.lua's guard)
	local TRACES = 20
	local clock = debugprofilestop
	-- (what is measured, and the watcher, kept across this file's second run: WC.Kept)
	local K = WC.Kept("Perf")
	K.spans = K.spans or {}                         -- label -> { n, total, max, at }
	K.frame, K.last = K.frame or {}, K.last or {}  -- label -> ms in this frame, and in the one before

	-- GetTime is constant during a rendered frame, including timer callbacks
	-- before OnUpdate. Charge only outer calls to the current frame.
	function P.Used(label)
		local frame = GetTime()
		if K.at ~= frame then K.at, K.used = frame, 0 end
		local span = K.spans[label]
		return K.used, span and span.frame == frame and span.used or 0
	end

	function P.Call(label, fn, ...)
		label = label or "?"
		local s = K.spans[label]
		if not s then s = { n = 0, total = 0, max = 0 }; K.spans[label] = s end
		local outer, first = not K.timing, not s.timing
		if outer then P.Used() end
		K.timing, s.timing = true, true
		local t = clock()
		local ok, a, b, c, d = pcall(fn, ...)
		local ms = clock() - t
		if outer then K.timing, K.used = nil, K.used + ms end
		if first then
			s.timing = nil
			s.used = (s.frame == K.at and s.used or 0) + ms
			s.frame = K.at
		end
		s.n, s.total = s.n + 1, s.total + ms
		if ms > s.max then s.max, s.at = ms, time() end
		K.frame[label] = (K.frame[label] or 0) + ms
		return ok, a, b, c, d
	end

	function P.Wrap(label, fn)
		return function(...)
			local ok, a, b, c, d = P.Call(label, fn, ...)
			if not ok then geterrorhandler()(label .. ": " .. tostring(a)) end
			return a, b, c, d
		end
	end

	local function db()
		WowCompanionDB = WowCompanionDB or {}
		WowCompanionDB.perf = WowCompanionDB.perf or { spikes = {} }
		return WowCompanionDB.perf
	end

	K.contexts = K.contexts or {}
	-- Other addons register spike context tags (name, fn() -> bool) so Core reads none of them.
	function P.Context(name, fn)
		for _, c in ipairs(K.contexts) do
			if c.name == name then c.fn = fn return end
		end
		K.contexts[#K.contexts + 1] = { name = name, fn = fn }
	end

	local function context()
		local bits = {}
		if InCombatLockdown() then bits[#bits + 1] = "combat" end
		if WorldMapFrame and WorldMapFrame:IsShown() then bits[#bits + 1] = "map" end
		for _, c in ipairs(K.contexts) do
			local ok, on = pcall(c.fn)
			if ok and on then bits[#bits + 1] = c.name end
		end
		return table.concat(bits, ",")
	end

	-- the profiler's LastTime is the tick before this OnUpdate, so the spans
	-- it is matched with are the previous frame's (assumed, not measured)
	local M = Enum.AddOnProfilerMetric
	K.watcher = K.watcher or CreateFrame("Frame")
	-- the Lua heap each frame: a spike where it fell is the collector's work, which
	-- the profiler charges to whichever addon was running when it stepped
	K.kbWas = K.kbWas or collectgarbage("count")
	local seen = {}
	K.watcher:SetScript("OnUpdate", function()
		local kb = collectgarbage("count")
		local dkb = kb - K.kbWas
		K.kbWas = kb
		-- the spans run since the watcher last ran: which frame the profiler's
		-- LastTime covers was never measured, so the spike names both sides of it
		wipe(seen)
		for label, ms in pairs(K.last) do seen[label] = ms end
		for label, ms in pairs(K.frame) do seen[label] = (seen[label] or 0) + ms end
		K.last, K.frame = K.frame, K.last
		wipe(K.frame)
		if not (C_AddOnProfiler.IsEnabled() and M) then return end
		local top = C_AddOnProfiler.GetTopKAddOnsForMetric(M.LastTime, 3)
		local worst = top and top[1]
		if not (worst and worst.metricValue >= SPIKE_MS) then return end
		local ran, addons = {}, {}
		for label, ms in pairs(seen) do
			if ms >= 0.5 then ran[#ran + 1] = ("%s %.1f"):format(label, ms) end
		end
		for _, r in ipairs(top) do
			if r.metricValue >= 1 then addons[#addons + 1] = ("%s %.1f"):format(r.addOnName, r.metricValue) end
		end
		local list = db().spikes
		if dkb < -256 then ran[#ran + 1] = ("heap %+.0f MB"):format(dkb / 1024) end
		list[#list + 1] = { t = time(), ms = worst.metricValue, addons = table.concat(addons, ", "),
			spans = table.concat(ran, ", "), where = (GetRealZoneText() or "") .. (context() ~= "" and " [" .. context() .. "]" or "") }
		while #list > KEEP do table.remove(list, 1) end
	end)

	-- ours: every addon of the WowCompanion and Simple Controller suites but the slots
	local function ours(name)
		return (name:find("^WowCompanion") or name:find("^SimpleController")) and not name:find("^WowCompanion_S%d")
	end

	function P.Text(n)
		local out = {}
		local function add(s) out[#out + 1] = s end
		if not C_AddOnProfiler.IsEnabled() then add("the game's addon profiler is off") end
		add(("all addons: now %.2f ms/frame, session %.2f, peak %.0f (game %.1f)"):format(
			C_AddOnProfiler.GetOverallMetric(M.RecentAverageTime), C_AddOnProfiler.GetOverallMetric(M.SessionAverageTime),
			C_AddOnProfiler.GetOverallMetric(M.PeakTime), C_AddOnProfiler.GetApplicationMetric(M.RecentAverageTime)))
		add("== addons (ms/frame now, session; peak ms; frames over 5/50 ms) ==")
		local rows = {}
		for i = 1, C_AddOns.GetNumAddOns() do
			local name = C_AddOns.GetAddOnInfo(i)
			if C_AddOns.IsAddOnLoaded(i) then
				local s = C_AddOnProfiler.GetAddOnMetric(name, M.SessionAverageTime)
				if s >= 0.001 then rows[#rows + 1] = { name = name, s = s } end
			end
		end
		table.sort(rows, function(a, b) return a.s > b.s end)
		for _, r in ipairs(rows) do
			local g = function(m) return C_AddOnProfiler.GetAddOnMetric(r.name, m) end
			add(("%s%s %.3f %.3f; %.0f; %d/%d"):format(ours(r.name) and "* " or "", r.name, g(M.RecentAverageTime), r.s,
				g(M.PeakTime), g(M.CountTimeOver5Ms), g(M.CountTimeOver50Ms)))
		end
		add("== spans (total ms, calls, avg, max) ==")
		local list = {}
		for label, s in pairs(K.spans) do list[#list + 1] = { label = label, s = s } end
		table.sort(list, function(a, b) return a.s.total > b.s.total end)
		for i = 1, math.min(#list, 25) do
			local s = list[i].s
			add(("%s %.1f %d %.3f %.1f"):format(list[i].label, s.total, s.n, s.total / s.n, s.max))
		end
		local spikes = db().spikes
		add(("== spikes over %d ms (%d kept, newest first) =="):format(SPIKE_MS, #spikes))
		for i = #spikes, math.max(1, #spikes - (n or 30) + 1), -1 do
			local k = spikes[i]
			add(("%s %.0f ms: %s | %s | %s"):format(date("%H:%M:%S", k.t), k.ms, k.addons, k.spans ~= "" and k.spans or "no span", k.where))
		end
		return table.concat(out, "\n")
	end

	function P.Trace(kind, record)
		local all = db()
		all.traces = all.traces or {}
		local list = all.traces[kind] or {}
		all.traces[kind] = list
		list[#list + 1] = record
		while #list > TRACES do table.remove(list, 1) end
	end

	K.describe = K.describe or {}
	function P.Describe(kind, fn) K.describe[kind] = fn end

	function P.TraceText(kind, n)
		local list = db().traces and db().traces[kind] or {}
		local fn = K.describe[kind]
		if not fn then return ("%d %s traces kept; the addon that writes them is not loaded"):format(#list, kind) end
		local out = {}
		for i = #list, math.max(1, #list - (n or 5) + 1), -1 do
			local ok, text = pcall(fn, list[i])
			out[#out + 1] = ok and text or ("trace %d unreadable: %s"):format(i, tostring(text))
		end
		if #out == 0 then return "no " .. kind .. " traces" end
		return table.concat(out, "\n\n")
	end

	function P.Reset()
		wipe(K.spans)
		db().spikes = {}
		db().traces = nil
	end

	-- n runs of fn under the game's MeasureCall: median and worst ms, bytes made
	function P.Bench(fn, n, ...)
		local ms, bytes = {}, 0
		n = n or 20
		for i = 1, n do
			local r = C_AddOnProfiler.MeasureCall(fn, ...)
			ms[i] = r.elapsedMilliseconds
			bytes = bytes + (r.allocatedBytes or 0)
		end
		table.sort(ms)
		return ("median %.3f ms, worst %.3f, %d bytes a run"):format(ms[math.ceil(n / 2)], ms[n], bytes / n)
	end
end
