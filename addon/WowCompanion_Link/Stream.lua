-- Only live Mail can arm a watch. Saved state can only rule paths out.
-- STREAM_VIEW(nil) retires live job previews when the stream pauses.
local K = WC.Kept("Link/Stream")
local S = WC.Kept("Link/StreamAPI")
WC.Stream = S
local root = "Interface\\AddOns\\WowCompanion_Link\\"
local now = GetTimePreciseSec
local function integer(n, low, high)
	return type(n) == "number" and n >= low and n <= high and n % 1 == 0
end

local function cancel()
	local p = K.play
	K.play = nil
	if p then
		K.after = math.max(K.after, now()+0.25)
		return pcall(StopSound, p.handle)
	end
	return true
end

function S.Stop(reason)
	local armed = K.watch
	cancel()
	K.watch, K.reason = nil, reason
	if armed then WC.Send("STREAM_VIEW", nil) end
end

-- On replacement, invalidate the old timer by identity. An admitted batch
-- keeps its decoder and never needs another confirmation.
if K.watch then
	K.watch.streak = 0
	if not cancel() then S.Stop("sound") end
end

local function eligible()
	if K.loading or InCombatLockdown() or WC.Held() or WC.Link.Unheard() then return false end
	local get = C_CVar.GetCVar
	local volume = tonumber(get("Sound_MasterVolume"))
	local bg = get("Sound_EnableSoundWhenGameIsInBG")
	return get("Sound_EnableAllSound") == "1" and volume and volume > 0 and volume <= 1
		and (bg == "1" or (bg == "0" and IsWindowFocused and IsWindowFocused()))
end

function S.Bootstrap(repeated, descriptor)
	K.repeated = repeated
	K.boot = type(descriptor) == "table" and descriptor.generation
end

local function exclude(slot)
	K.spent = math.max(K.spent, slot)
	WowCompanionLinkDB.stream = { generation = K.gen, spent = K.spent }
end

function S.Resync()
	local w = K.watch
	if not w or w.requested or not WowCompanion_Strip then return end
	w.requested = true
	WowCompanion_Strip.Command("stream")
end

-- Mail v2 identifies the stream contract, including its records. A UI
-- install or WoW patch can change the build stamp without changing this contract;
-- Cal.ttf verifies font-metric compatibility at runtime.
local function join(j, write)
	if not integer(write, 1, 512) or write <= (K.write or 0) then return false end
	K.write = write
	if type(j) ~= "table" or j.v ~= 2 or type(j.build) ~= "string" or j.build == ""
		or not integer(j.generation, 1, 4294967295) or (K.gen and j.generation ~= K.gen)
		or j.capacity ~= 8192 or not integer(j.next_slot, 1, 8193) or not integer(j.next_seq, 1, 8193) then
		S.Stop("unavailable")
		return false
	end
	local k, q = j.next_slot, j.next_seq
	local slots, batches = k-(K.first or 1), q-(K.seq or 1)
	if batches < 0 or slots < batches or slots > 6*batches then
		S.Stop("cursor")
		return false
	end
	if not K.gen then
		K.gen = j.generation
		K.capacity = j.capacity
		K.dir = root .. ("Stream\\%08x\\"):format(K.gen)
		local saved = WowCompanionLinkDB.stream
		local known = type(saved) == "table" and saved.generation == K.gen and integer(saved.spent, 0, 8192)
		K.spent = known and saved.spent or 0
		if K.repeated or (K.boot == K.gen and not known) then exclude(math.min(k, 8192)) end
	end
	K.capacity = j.capacity
	if k > j.capacity or not eligible() then
		S.Stop("inactive")
		K.first, K.seq = k, q
		return false
	end
	-- Mail can announce the very next cursor while this batch is decoding.
	-- Finishing it reaches that cursor with all partial assemblies intact.
	local w = K.watch
	if w and (K.first == k or w.last and k == w.last + 1 and q == w.seq + 1) then return true end
	if k <= K.spent then S.Stop("spent") return false end
	if not cancel() then S.Stop("sound") return false end
	local resume = K.first ~= nil or k > 1
	K.first, K.seq, K.reason = k, q, nil
	K.watch = { slot = k, seq = q, generation = K.gen, capacity = j.capacity, seen = {}, streak = 0 }
	if resume then S.Resync() end
	return true
end

function S.Join(j, lastWrite)
	local ok, accepted = WC.Perf.Call("Link stream", join, j, lastWrite)
	if not ok then S.Stop("join") end
	return ok and accepted
end

local function confirm(p)
	if K.play ~= p then return end
	local t = now()
	if not eligible() or t < p.at+0.12 or t >= p.at+0.5 then return S.Stop("late or inactive") end
	local playing = C_Sound.IsPlaying(p.handle)
	K.play = nil
	StopSound(p.handle)
	K.after = math.max(K.after, now()+0.25)
	local w = K.watch
	w.streak = playing and w.streak+1 or 0
end

local function poll(w)
	local t = now()
	if K.play or t < (K.after or 0) then return end
	local played, h = PlaySoundFile(root .. ("Signals\\s-%02d.wav"):format(1+(w.seq-1)%16), "Master")
	K.after = t+0.4
	if not h or h == 0 then w.streak = 0 return end
	if not played then StopSound(h) w.streak = 0 return end
	local p = { handle = h, at = t }
	K.play = p
	C_Timer.After(0.15, function()
		local ok = WC.Perf.Call("Link stream", confirm, p)
		if not ok then S.Stop("sound") end
	end)
end

local function meter()
	if K.meter then return end
	local frame = WC.KeptFrame("Link/StreamMeter", UIParent)
	frame:SetSize(4096, 128)
	frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT")
	local m = frame:CreateFontString(nil, "ARTWORK")
	m:SetPoint("TOPLEFT", frame, "TOPLEFT")
	m:SetWordWrap(false)
	m:SetNonSpaceWrap(false)
	m:SetAlpha(0)
	frame:Show()
	K.font = CreateFont("WowCompanionStreamMeterFont")
	K.meter = m
end

local function tick(busy, deadline)
	if not eligible() then return S.Stop("inactive") end
	if busy or debugprofilestop() >= deadline then return end
	local w = K.watch
	local scale = UIParent:GetEffectiveScale()
	assert(scale > 0 and scale < math.huge)
	if w.scale ~= scale then
		if w.scale then
			K.scale = nil
			return S.Stop("scale")
		end
		w.scale = scale
	end
	if w.views then
		while w.views[w.index] do
			if debugprofilestop() >= deadline then return end
			local view = w.views[w.index]
			w.index = w.index + 1
			if view.gap then
				S.Resync()
			else
				view.gen = w.generation
				WC.Send("STREAM_VIEW", view)
			end
			if K.watch ~= w then return end
		end
		w.views = nil
		if w.slot < w.last then
			w.slot = w.slot+1
		elseif w.last == w.capacity then
			S.Stop("exhausted")
		else
			w.slot, w.seq = w.last+1, w.seq+1
			K.first, K.seq = w.slot, w.seq
			w.streak, w.last, w.seen, w.requested = 0, nil, {}, nil
		end
		return
	end
	if not w.task then
		local cal = K.scale ~= scale
		if not cal and not w.last and w.streak < 2 then return poll(w) end
		if WC.Perf.Used() > 3 then return end
		meter()
		if debugprofilestop() >= deadline then return end
		if cal then
			w.calibration, w.path = true, K.dir .. "Cal.ttf"
		else
			w.path = K.dir .. ("Bank\\%05d.ttf"):format(w.slot)
			exclude(w.slot)
		end
		w.task = WC.StreamDecode.Start(w, K.meter, K.font)
		return
	end
	local status, views = WC.StreamDecode.Step(w.task, deadline)
	if w.last and w.last > K.spent then exclude(w.last) end
	if status == "pending" then return end
	if status == "reject" then return S.Stop(views) end
	w.task = nil
	if w.calibration then
		K.scale, w.calibration = scale, nil
		return
	end
	w.views, w.index = views, 1
end

function S.Tick(elapsed, mailBusy, deadline)
	if not K.watch then return end
	local ok = WC.Perf.Call("Link stream", tick, mailBusy, math.min(deadline, debugprofilestop()+5))
	if not ok then S.Stop("decode") end
end

function S.State()
	local w = K.watch
	return { armed = w ~= nil, reason = K.reason, generation = K.gen, spent = K.spent,
		next_slot = K.first, next_seq = K.seq, calibrated = K.scale, streak = w and w.streak,
		slot = w and w.slot, decoding = w and w.task ~= nil, playing = K.play ~= nil }
end

local function rearm()
	if K.watch or not eligible() or not (K.gen and K.first and K.seq and K.capacity) then return end
	if K.first > K.capacity or K.first <= K.spent then return end
	if not cancel() then return S.Stop("sound") end
	K.reason = nil
	K.watch = { slot = K.first, seq = K.seq, generation = K.gen, capacity = K.capacity, seen = {}, streak = 0 }
	S.Resync()
end

local bus = WC.Module("Stream")
bus:On("COMPANION_HEARD", function(heard)
	if heard then rearm() else S.Stop("heartbeat") end
end)
WC.KeptEvents("Link/Stream", { "LOADING_SCREEN_ENABLED", "LOADING_SCREEN_DISABLED",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "PLAYER_LOGOUT" }, function(_, event)
	if event == "LOADING_SCREEN_ENABLED" then K.loading = true end
	if event == "LOADING_SCREEN_DISABLED" then K.loading = false rearm() return end
	if event == "PLAYER_REGEN_ENABLED" then rearm() return end
	if event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then K.scale = nil end
	S.Stop(event)
end)
if WC.Link and WC.Link.SetStream then WC.Link.SetStream(S) end
