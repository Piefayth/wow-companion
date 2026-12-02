-- WowCompanion_Link: the pad as the client maps it, and which conversation the
-- buttons held pick (a chord's buttons may be keys and mouse buttons too).
--   WC.Pad.State() -> modifiers (sorted names), bases ({ [PADDUP] = true, ... }) | nil
--   WC.Pad.Down()  -> every button down now, by WoW name: { PADSOCIAL = true, LSHIFT = true, ... }
--   WC.Pad.Chord(key) -> the button names of a companion key ("talk", "l1", ...;
--                     "" is Main's, the talk button), none until it has reported
--   WC.Pad.ChordDown(key) -> that whole chord is held
--   WC.Pad.Held()  -> the conversations whose whole chord is held: { l1 = true, ... }
--   WowCompanion_PadSlot() -> the conversation the buttons held now pick
--   WC.Pad.Latch() -> a pick followed through one hold: l:Update() each frame,
--                     l.slot the conversation
--
-- Every conversation key is a chord of one or more buttons, by the WoW names the
-- companion reports in its status (WC.Link.Settings(): "PADLTRIGGER+PADRTRIGGER").
-- The rule is the companion's (crates/voice, the voice loop), written once here:
-- at the press, the fully held chord with the most buttons wins (ties in KEYS
-- order), none held is Main; during the hold each newly pressed button picks the
-- fully held chord with the most buttons among those containing it, and letting
-- go keeps the pick.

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

-- the conversation keys in tie order; each key is also its conversation's slot
-- ("say" is WC.Conversations.DICTATION)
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
local function down()
	local set = {}
	local modifiers, bases = padState()
	for _, name in ipairs(modifiers or {}) do set[name] = true end
	for name in pairs(bases or {}) do set[name] = true end
	for _, key in ipairs(KEYS) do
		for _, name in ipairs(chordOf(key)) do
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
local function contains(chord, button)
	for _, name in ipairs(chord) do
		if name == button then return true end
	end
	return false
end

-- the fully held chord with the most buttons (ties in KEYS order), among those
-- containing `button` when given; nil when none
local function best(set, all, button)
	local pick, size = nil, 0
	for _, key in ipairs(KEYS) do
		local chord = all[key]
		if chord and #chord > size and whole(chord, set) and (not button or contains(chord, button)) then
			pick, size = key, #chord
		end
	end
	return pick
end

local function held()
	local out, set, all = {}, down(), chords()
	for key, chord in pairs(all) do
		if whole(chord, set) then out[key] = true end
	end
	return out
end

function WowCompanion_PadSlot()
	return best(down(), chords()) or ""
end

local Latch = {}
Latch.__index = Latch
function Latch:Update()
	local now, all = down(), chords()
	for name in pairs(now) do
		if not self.down[name] then
			self.slot = best(now, all, name) or self.slot
		end
	end
	self.down = now
	return self.slot
end

WC.Pad = {
	State = padState,
	Down = down,
	Chord = chordOf,
	ChordDown = function(key)
		local names = chordOf(key)
		return names[1] ~= nil and whole(names, down())
	end,
	Held = held,
	Latch = function()
		local now = down()
		return setmetatable({ down = now, slot = best(now, chords()) or "" }, Latch)
	end,
}
