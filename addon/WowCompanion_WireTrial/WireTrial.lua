-- Trial (2026-11-22, removed after): a channel carried by addon enable states,
-- as Wisp (github.com/fedeya/wisp-ai) does it, measured beside ours. Up: the
-- game turns WowCompanion_WireU01..16 on or off and calls C_AddOns.SaveAddOns(),
-- which writes the character's AddOns.txt; tools/wiretrial.py on the PC reads
-- it and echoes the value into WowCompanion_WireD01..16 in the same file; the
-- game rereads the file with C_AddOns.ResetAddOns(). One value in flight at a
-- time, so the two sides never write the file at once. Off until started from
-- the PC (WCWireTrial.Start); each round trip and each call's cost go to
-- WowCompanionWireTrialDB.

local BITS, TIMEOUT, POLL = 16, 5, 0.02
local UP, DOWN = {}, {}
for i = 1, BITS do
	UP[i] = ("WowCompanion_WireU%02d"):format(i)
	DOWN[i] = ("WowCompanion_WireD%02d"):format(i)
end

-- 12 bits of counter and a 4-bit check, so a half-written file reads as junk
local function encode(count)
	local c = count % 4096
	local check = bit.bxor((c % 16 + math.floor(c / 16) % 16 + math.floor(c / 256)) % 16, 10)
	return c * 16 + check
end

local me
local mode, stopAt, count, sentValue, sentAt, nextSendAt, polls, pollAt
local io, waitFrame

local function db()
	WowCompanionWireTrialDB = WowCompanionWireTrialDB or { trips = {}, errors = {} }
	return WowCompanionWireTrialDB
end

local function note(text)
	local errors = db().errors
	errors[#errors + 1] = date("%H:%M:%S ") .. text
	while #errors > 100 do table.remove(errors, 1) end
end

local function send()
	count = count + 1
	sentValue = encode(count)
	local t0 = debugprofilestop()
	for i = 1, BITS do
		if bit.band(sentValue, 2 ^ (i - 1)) ~= 0 then
			C_AddOns.EnableAddOn(UP[i], me)
		else
			C_AddOns.DisableAddOn(UP[i], me)
		end
	end
	local t1 = debugprofilestop()
	C_AddOns.SaveAddOns()
	local t2 = debugprofilestop()
	io = { toggle = t1 - t0, save = t2 - t1, reset = 0, read = 0 }
	sentAt, polls, waitFrame = GetTimePreciseSec(), 0, true
end

local function read()
	local t0 = debugprofilestop()
	C_AddOns.ResetAddOns()
	local t1 = debugprofilestop()
	local value = 0
	for i = 1, BITS do
		if C_AddOns.GetAddOnEnableState(DOWN[i], me) == 2 then value = value + 2 ^ (i - 1) end
	end
	io.reset = math.max(io.reset, t1 - t0)
	io.read = math.max(io.read, debugprofilestop() - t1)
	polls = polls + 1
	return value
end

local function record(rtt, frameAfterSave)
	local trips = db().trips
	-- rtt ms, toggle ms, save ms, worst reset ms, worst read ms, polls, the frame after the save ms, in a fight
	trips[#trips + 1] = ("%.1f %.2f %.2f %.2f %.2f %d %.1f %d"):format(rtt * 1000, io.toggle, io.save, io.reset,
		io.read, polls, frameAfterSave or -1, InCombatLockdown() and 1 or 0)
	while #trips > 5000 do table.remove(trips, 1) end
end

local frameAfterSave
local driver = CreateFrame("Frame")
driver:Hide()
driver:SetScript("OnUpdate", function(_, elapsed)
	local ok, err = pcall(function()
		local now = GetTimePreciseSec()
		if waitFrame then
			frameAfterSave, waitFrame = elapsed * 1000, false
		end
		if stopAt and now >= stopAt then
			WCWireTrial.Stop()
			return
		end
		if not sentValue then
			if now >= nextSendAt then send() end
			return
		end
		if now - sentAt > TIMEOUT then
			note(("timeout on %d after %d polls"):format(sentValue, polls))
			sentValue, nextSendAt = nil, now
			return
		end
		if now < pollAt then return end
		pollAt = now + POLL
		if read() == sentValue then
			record(now - sentAt, frameAfterSave)
			sentValue = nil
			nextSendAt = mode == "burst" and now or sentAt + 1
		end
	end)
	if not ok then
		note(tostring(err))
		WCWireTrial.Stop()
	end
end)

WCWireTrial = {
	-- "burst": the next value as soon as the echo comes; "slow": one a second
	Start = function(how, seconds)
		-- the character as the game files it: a name alone (Forever gives only the
		-- first) matches no character, and nothing is written
		me = UnitGUID("player")
		mode, count, sentValue, pollAt = how, 0, nil, 0
		nextSendAt = GetTimePreciseSec()
		stopAt = seconds and nextSendAt + seconds or nil
		db().runs = db().runs or {}
		table.insert(db().runs, date("%H:%M:%S ") .. how .. " from trip " .. (#db().trips + 1))
		driver:Show()
	end,
	Stop = function()
		driver:Hide()
		sentValue, mode, stopAt = nil, nil, nil
	end,
}
