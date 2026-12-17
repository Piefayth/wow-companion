-- First observed milestones of this UI run; never initiate work to obtain a timing.
-- First use includes time the player spent before asking. It isn't boot readiness.
-- Downstream addons declare their own milestones (WC.StartupDeclare) and optional
-- frame-interval watch cohorts (WC.StartupWatch) so Core names no leaf addon.
WC = WC or {}
-- kept >>> (tools/luagame.py gives every test's WC this block)
-- What a file keeps across its second run (Engine.lua's header): WC.Kept(name), the same table at
-- every run of the file named. Here, in the first file of ours to load, so every file has it.
WC.kept = WC.kept or {}
function WC.Kept(name)
	local k = WC.kept[name]
	if not k then
		k = {}
		WC.kept[name] = k
	end
	return k
end
-- A hook a file puts at its load, put once a session: it calls the newest fn a run of the file gave
-- under key in its kept table K. WC.KeptHook: frame:HookScript(script, fn); WC.KeptSecureHook:
-- hooksecurefunc(t, name, fn), or hooksecurefunc(name, fn) when t is nil.
function WC.KeptHook(K, key, frame, script, fn)
	K.hooks = K.hooks or {}
	if K.hooks[key] == nil then frame:HookScript(script, function(...) return K.hooks[key](...) end) end
	K.hooks[key] = fn
end
function WC.KeptSecureHook(K, key, t, name, fn)
	K.hooks = K.hooks or {}
	if K.hooks[key] == nil then
		local call = function(...) return K.hooks[key](...) end
		if t then hooksecurefunc(t, name, call) else hooksecurefunc(name, call) end
	end
	K.hooks[key] = fn
end
-- A keyed listener/updater frame kept across a file's second run: WC.KeptFrame(name[, parent])
-- returns the same frame each run; WC.KeptEvents(name, events, onEvent) unregisters stale events,
-- registers current ones (a string, list, or { [event] = true } set) and replaces OnEvent (or
-- clears an existing frame without creating one when both events and onEvent are nil);
-- WC.KeptUpdate(name, onUpdate) replaces OnUpdate on the keyed frame.
function WC.KeptFrame(name, parent)
	local frames = WC.Kept("Frames")
	local frame = frames[name]
	if not frame then
		frame = CreateFrame("Frame", nil, parent)
		frames[name] = frame
	end
	return frame
end
function WC.KeptEvents(name, events, onEvent)
	local frame = WC.Kept("Frames")[name]
	if frame then
		if frame.UnregisterAllEvents then frame:UnregisterAllEvents() end
	elseif events or onEvent then
		frame = WC.KeptFrame(name) -- a new frame has no events to drop
	else
		return
	end
	if type(events) == "string" then
		pcall(frame.RegisterEvent, frame, events)
	elseif type(events) == "table" then
		for k, v in pairs(events) do
			if v then pcall(frame.RegisterEvent, frame, type(k) == "number" and v or k) end
		end
	end
	frame:SetScript("OnEvent", onEvent)
	return frame
end
function WC.KeptUpdate(name, onUpdate)
	local frame = WC.KeptFrame(name)
	frame:SetScript("OnUpdate", onUpdate)
	return frame
end
-- an atlas's info, nil when this build lacks it
function WC.HasAtlas(name) return C_Texture.GetAtlasInfo(name) end
-- <<< kept
local clock = GetTimePreciseSec
-- this UI run's milestones and watches, kept across this file's second run (WC.Kept)
local K = WC.Kept("Startup")
K.start, K.marks = K.start or clock(), K.marks or {}
K.order = K.order or { "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD" }
K.declared = K.declared or { ADDON_LOADED = true, PLAYER_LOGIN = true, PLAYER_ENTERING_WORLD = true }

function WC.StartupDeclare(...)
	for i = 1, select("#", ...) do
		local key = select(i, ...)
		if key and not K.declared[key] then
			K.declared[key] = true
			K.order[#K.order + 1] = key
		end
	end
end

function WC.StartupMark(key, detail)
	if not K.declared[key] then WC.StartupDeclare(key) end
	if not K.marks[key] then K.marks[key] = { clock() - K.start, detail } end
end

-- Frame intervals, not addon charge: each registered watch keeps the whole cohort from
-- its start event until its stop milestone, including its last frame. If its cutoff
-- milestone lands first, close and label this cohort without reporting readiness or
-- timing frames for the rest of the session.
K.watches = K.watches or {}
K.events = K.events or CreateFrame("Frame")
local function sample(self)
	local now, active = clock(), false
	for _, w in ipairs(K.watches) do
		if w.running then
			local ms = (now - w.previous) * 1000
			w.previous, w.frames = now, w.frames + 1
			if ms > 1000/60 then w.late = w.late + 1 end
			if ms > 1000/30 then w.long = w.long + 1 end
			if ms > 50 then w.stalled = w.stalled + 1 end
			if ms > w.worst then w.worst, w.worstAt, w.worstWhen = ms, w.frames, now - K.start end
			if w.cutoffKey and K.marks[w.cutoffKey] and not K.marks[w.stopKey] then w.cutoff = w.cutoffLabel end
			if w.cutoff or K.marks[w.stopKey] then
				w.running = false
			else
				active = true
			end
		end
	end
	if not active then self:SetScript("OnUpdate", nil) end
end

local function armWatch(w)
	if w.previous or w.cutoff or K.marks[w.stopKey] then return end
	w.previous = clock()
	w.running = true
	K.events:SetScript("OnUpdate", sample)
end

function WC.StartupWatch(opts)
	if type(opts) ~= "table" or not opts.start or not opts.stop then return end
	local w = {
		startEvent = opts.start,
		stopKey = opts.stop,
		cutoffKey = opts.cutoff,
		label = opts.label or opts.stop,
		cutoffLabel = opts.cutoffLabel or (opts.label and (opts.label .. " waiting") or (opts.stop .. " waiting")),
		frames = 0, late = 0, long = 0, stalled = 0, worst = 0,
		running = false,
	}
	K.watches[#K.watches + 1] = w
	if K.marks[w.startEvent] then armWatch(w) end
end

-- each until it has come (a second run of the file comes after them all)
for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "ADDON_LOADED" }) do
	if not K.marks[event] then K.events:RegisterEvent(event) end
end
K.events:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" and name ~= "WowCompanion" then return end
	WC.StartupMark(event)
	for _, w in ipairs(K.watches) do
		if w.startEvent == event then armWatch(w) end
	end
	self:UnregisterEvent(event)
end)

function WC.StartupText()
	local out = { ("Core first file @ %.3f; elapsed seconds, first observation only"):format(K.start) }
	for _, key in ipairs(K.order) do
		local m = K.marks[key]
		out[#out + 1] = key .. ": " .. (m and ("%.3f%s"):format(m[1], m[2] and (" | " .. m[2]) or "") or "not observed")
	end
	for _, w in ipairs(K.watches) do
		if w.previous then
			-- which interval was the worst, and when it ended: the first runs from the start event to the first
			-- frame drawn after it (a loading screen's tail, at PLAYER_ENTERING_WORLD)
			out[#out + 1] = ("%s: %d frame intervals; over 16.7/33.3/50 ms: %d/%d/%d; worst %.1f ms (interval %d, ending at %.3f)"):format(
				w.cutoff or w.label, w.frames, w.late, w.long, w.stalled, w.worst, w.worstAt or 0, w.worstWhen or 0)
		end
	end
	return table.concat(out, "\n")
end
