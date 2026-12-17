-- WowCompanion_Link: the pad as the client maps it, and which conversation the
-- buttons held pick (a chord's buttons may be keys and mouse buttons too).
--   WC.Pad.State() -> modifiers (sorted names), bases ({ [PADDUP] = true, ... }) | nil
--   WC.Pad.Chord(key) -> the button names of a companion key ("talk", "l1", ...;
--                     "" is Main's, the talk button), none until it has reported
--   WowCompanion_PadSlot() -> the conversation the buttons held now pick
--   WC.Pad.Latch() -> a pick followed through one hold: l:Update() each frame,
--                     l.slot the conversation
--
-- The longest held chord wins. A repeated shoulder starts browsing in
-- tab order, mirroring the voice crate's Picker. Release keeps the pick.

-- The pad as the client maps it: modifiers held (triggers, shoulders, sticks,
-- sorted) and the d-pad and face buttons held. nil when there is no pad to read.
local function padState()
	if not (C_GamePad and C_GamePad.GetDeviceMappedState and C_GamePad.ButtonIndexToBinding) then
		return nil
	end
	local ok, state = pcall(C_GamePad.GetDeviceMappedState)
	if not ok or type(state) ~= "table" or type(state.buttons) ~= "table" then
		return nil
	end
	local modifiers, bases = {}, {}
	for index, down in pairs(state.buttons) do
		if down then
			-- state.buttons is a Lua array, from 1; ButtonIndexToBinding counts from 0.
			-- Measured: without the -1, L2 read as R2 and R2 as PADLSTICKUP.
			local name = C_GamePad.ButtonIndexToBinding(index - 1)
			if name then
				if name:find("^PADD") or name:find("^PAD%d") then
					bases[name] = true
				else
					modifiers[#modifiers + 1] = name
				end
			end
		end
	end
	table.sort(modifiers)
	return modifiers, bases
end

-- Shortcut keys in tie order, independent of conversation IDs.
local KEYS = { "l1", "l2", "r1", "r2", "quick", "say" }

local function chordOf(key)
	local settings = WC.Link and WC.Link.Settings and WC.Link.Settings()
	local value = settings and settings[key == "" and "talk" or key]
	local names = {}
	if type(value) == "string" then
		for name in value:gmatch("[^+]+") do names[#names + 1] = name end
	end
	return names
end

-- every pad button down now, and every key or mouse button of the companion's
-- chords that is down (`LSHIFT`, `BUTTON4`), by WoW name
local function down(all)
	local set = {}
	local modifiers, bases = padState()
	for _, name in ipairs(modifiers or {}) do set[name] = true end
	for name in pairs(bases or {}) do set[name] = true end
	for _, chord in pairs(all) do
		for _, name in ipairs(chord) do
			if not name:find("^PAD") and IsKeyDown(name) then set[name] = true end
		end
	end
	return set
end

-- the conversations' chords: { key = { names... } }, the unset left out
local function chords()
	local out = {}
	for _, key in ipairs(KEYS) do
		local names = chordOf(key)
		if names[1] then out[key] = names end
	end
	return out
end

local function whole(chord, set)
	for _, name in ipairs(chord) do
		if not set[name] then return false end
	end
	return true
end
-- At most one newly completed chord per sample, in binding order.
local function best(set, all, previous)
	local pick, size = nil, 0
	for _, key in ipairs(KEYS) do
		local chord = all[key]
		if chord and #chord > size and whole(chord, set) and (not previous or not whole(chord, previous)) then
			pick, size = key, #chord
		end
	end
	return pick
end

local Latch = {}
Latch.__index = Latch

function Latch:Index()
	for i, slot in ipairs(self.list) do if slot == self.slot then return i end end
	return 1
end

function Latch:Press(key)
	local pin = self.pins[key]
	self.browsing = (key == "l1" or key == "r1") and (self.browsing or not pin or pin == self.slot)
	if self.browsing then
		self.slot = self.list[(self:Index() - 1 + (key == "l1" and -1 or 1)) % #self.list + 1]
	else
		self.slot = key == "say" and "say" or pin or ""
	end
end

function Latch:Hint()
	local function glyph(key)
		local names = {}
		for i, name in ipairs(self.all[key] or {}) do names[i] = WowCompanion_Glyph(name, 14) end
		return table.concat(names, "+")
	end
	local keys = {}
	for _, key in ipairs({ "l1", "r1" }) do
		if self.all[key] then keys[#keys + 1] = glyph(key) end
	end
	if not keys[1] then return "Set shoulder shortcuts in Settings" end
	local prompt = self.browsing and "switch" or "repeat to browse"
	return ("%d/%d   %s %s"):format(self:Index(), #self.list, table.concat(keys, " / "), prompt)
end

function Latch:Update()
	if not WC.Conversations.Served() then return WC.Conversations.DICTATION end
	local now = down(self.all)
	local key = best(now, self.all, self.down)
	if key then self:Press(key) end
	self.down = now
	return self.slot
end

local function latch()
	local c = WC.Conversations
	local all = chords()
	local pick = setmetatable({ down = down(all), slot = "", all = all, list = c.List(), pins = c.Pins() }, Latch)
	if not c.Served() then pick.slot = c.DICTATION return pick end
	local key = best(pick.down, pick.all)
	if key then pick:Press(key) end
	return pick
end

-- The board and release must read the same latched selection.
local active
local talk = WC.Module("TalkSelection")
local function selection()
	active = active or latch()
	return active
end
talk:On("TALK_DOWN", selection)
talk:On("TALK_UP", function()
	active = nil
end)

function WowCompanion_PadSlot()
	if active then return active:Update() end
	return latch().slot
end

WC.Pad = { State = padState, Chord = chordOf, Latch = selection }
