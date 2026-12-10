-- WowCompanion_Link: the companion's settings on our settings page. The
-- companion is their one truth (docs/proposals/settings-in-game.md): the rows
-- show what its last `status` says it runs with (WC.Link.Settings()) and change
-- them with commands on the strip (WowCompanion_Strip.Command, the Protocol
-- there). Nothing is kept here: a row shows "applying" until a status carries
-- the value it asked for, and the companion's answer (an error) in its note. A
-- command the companion never reads (it is not running: the strip gives it up)
-- ends the row's wait with UNREAD in its note; it said "Applying..." for ever.
-- While the companion is not heard the rows are greyed and take no change
-- (WC.Link.Unheard, the settings page's `off`).
--
-- Buttons are set by pressing, as in any game's key settings: confirming a row
-- draws `bind <key> <capture> start`; once the companion's status says it is collecting
-- (`binding`), the row says so and takes the press: a pad's button, a key or a
-- mouse button (the companion reads all three). The talk button is one button,
-- or one key held with Shift, Ctrl or Alt (Ctrl+P: the modifiers down first, the
-- key's press ends it; a modifier let go alone is the button itself); a
-- conversation's is a chord, every button that goes down from the first press
-- until all are let go. The row draws `bind <key> <capture> <NAMES>` (WoW names joined
-- with +); the companion takes the buttons that went down between the two, so
-- both sides learn it from the same press, and refuses a chord another key has
-- or one holding any of the talk button's buttons (its modifier too: talking
-- would always pick that conversation), saying so in the row's note. While the
-- row waits, the whole screen takes the press: Escape or a left or right click
-- lets it go. The talk button's tap is a WoW binding we write (Link.lua), so a
-- talk button WoW already binds to something else is refused here, never taken
-- from it.

local SECTION = "Companion"
local BIND_SECONDS = 30
-- the game keeps these to itself: Focus UI and the game menu
local REFUSED = { PADBACK = true, PADFORWARD = true }
-- a mouse button by WoW's name for it (Key Bindings': the middle one BUTTON3, ButtonN BUTTONN); left
-- and right are the pointer's, and cancel the press, as Escape does
local function mouseName(button)
	if button == "MiddleButton" then return "BUTTON3" end
	local n = button:match("^Button(%d+)$")
	return n and "BUTTON" .. n or button
end
local LET_GO = { LeftButton = true, RightButton = true, ESCAPE = true }
-- the keys a talk key may be held with
local MODIFIER = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true }

local UNREAD = "The companion did not read it."
-- unread(): the strip gave the command up unread
local function command(words, unread)
	if WowCompanion_Strip and WowCompanion_Strip.Command then
		WowCompanion_Strip.Command(words, unread and function(read) if not read then unread() end end)
	end
end
local function settings() return WC.Link.Settings() end
local function refresh() if WC.SettingsPage.Refresh then WC.SettingsPage.Refresh() end end

-- what each row asked for and has not seen yet, and the companion's last word
local K = WC.Kept("Link/CompanionSettings") -- kept across this file's second run (Startup.lua's WC.Kept)
K.pending, K.errors = K.pending or {}, K.errors or {}

-- ── buttons ────────────────────────────────────────────────────────────────
-- K.bindKey, K.waiting: the row binding now; true once the companion collects
-- the chord being pressed: every button down since the first, in order, and how
-- many are still held
K.pressed, K.holding, K.isDown = K.pressed or {}, K.holding or 0, K.isDown or {}
local capture = _G["WCBindCapture"] or CreateFrame("Frame", "WCBindCapture", UIParent)
capture:SetAllPoints(UIParent)
capture:SetFrameStrata("FULLSCREEN_DIALOG")
capture:Hide()
local function stopCapture()
	capture:Hide()
	capture:EnableGamePadButton(false)
	capture:EnableKeyboard(false)
	capture:EnableMouse(false)
	capture:SetScript("OnUpdate", nil)
	K.pressed, K.holding, K.isDown = {}, 0, {}
	WC.Send("BIND_CAPTURE", false)
end
local function cancelBind()
	if not K.bindKey then return end
	command(("bind %s %s cancel"):format(K.bindKey, K.capture))
	K.bindKey, K.waiting = nil, nil
	stopCapture()
	refresh()
end
capture:UnregisterAllEvents()
WC.Module("BindCapture"):On("COMBAT_CHANGED", function(inCombat)
	if inCombat then cancelBind() end
end)
-- what WoW binds the button to, by Key Bindings' name, when that is not our talk tap
local function takenBy(name)
	local action = GetBindingAction(name)
	if action == "" or action:find("^CLICK WCTalkKey:") then return nil end
	return GetBindingName(action) or action
end
local function startBind(key)
	if WC.InCombat() or InCombatLockdown() then
		K.errors[key] = "Set buttons out of combat."
		refresh()
		return
	end
	if K.bindKey then cancelBind() end
	K.serial = (K.serial or 0) + 1
	local id = ("%d.%d"):format(WowCompanionLinkDB.loads, K.serial)
	K.bindKey, K.capture, K.waiting, K.errors[key] = key, id, nil, nil
	K.attempt = K.attempt or {}
	K.attempt[key] = id
	command(("bind %s %s start"):format(key, id), function()
		if K.bindKey ~= key or K.capture ~= id or K.waiting then return end
		K.bindKey = nil
		stopCapture()
		K.errors[key] = UNREAD
		refresh()
	end)
	-- the companion collects for 30 s; the row gives up with it
	local started = GetTime()
	capture:SetScript("OnUpdate", function()
		if GetTime() - started > BIND_SECONDS then cancelBind() end
	end)
	capture:Show()
	WC.Send("BIND_CAPTURE", true)
	refresh()
end
-- a press refused here: the row says why and waits for another, the companion
-- collecting afresh too, so both sides see the same next press
local function retry(why)
	local key = K.bindKey
	startBind(key)
	K.errors[key] = why
	refresh()
end
local function finish()
	local key, names = K.bindKey, table.concat(K.pressed, "+")
	local binding = key == "talk" and WC.Link.Binding(names)
	local taken = binding and takenBy(binding)
	if taken then
		return retry(("%s is %s in Key Bindings. Unbind it there, or press another."):format(WowCompanion_Glyph(binding), taken))
	end
	local id = K.capture
	command(("bind %s %s %s"):format(key, id, names), function()
		if K.attempt[key] ~= id or K.pending[key] ~= names then return end
		K.pending[key], K.errors[key] = nil, UNREAD
		refresh()
	end)
	K.pending[key], K.errors[key] = names, nil
	K.bindKey, K.waiting = nil, nil
	stopCapture()
	refresh()
end
local function down(name)
	if not (K.bindKey and K.waiting) or K.isDown[name] then return end
	if LET_GO[name] then return cancelBind() end
	if REFUSED[name] then return retry(("%s is the game's own; press another."):format(name)) end
	K.isDown[name] = true
	K.pressed[#K.pressed + 1] = name
	K.holding = K.holding + 1
	-- the talk button is one button, after any modifiers held for it
	if K.bindKey == "talk" and not MODIFIER[name] then finish() end
end
local function up(name)
	if not (K.bindKey and K.waiting) or not K.isDown[name] then return end
	K.isDown[name] = nil
	K.holding = K.holding - 1
	if K.holding == 0 then finish() end
end
capture:SetScript("OnGamePadButtonDown", function(_, name) down(name) end)
capture:SetScript("OnGamePadButtonUp", function(_, name) up(name) end)
capture:SetScript("OnKeyDown", function(_, name) down(name) end)
capture:SetScript("OnKeyUp", function(_, name) up(name) end)
capture:SetScript("OnMouseDown", function(_, button) down(mouseName(button)) end)
capture:SetScript("OnMouseUp", function(_, button) up(mouseName(button)) end)

local function buttonText(key)
	return function()
		if K.bindKey == key then
			if not K.waiting then return "Waiting..." end
			return key == "talk" and "Press a button, or a key and its modifiers" or "Hold the buttons, then let go"
		end
		local now = settings()
		if not now then return "Not reported" end
		if K.pending[key] and now[key] ~= K.pending[key] then return "Applying..." end
		if not now[key] then return "Not set" end
		-- a chord: each button's glyph, joined
		local glyphs = {}
		for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name) end
		return table.concat(glyphs, " + ")
	end
end
-- what: a string, or a function for one that changes
local function note(key, what)
	return function()
		local text = type(what) == "function" and what() or what
		local now = settings()
		if K.errors[key] then return K.errors[key] end
		if not now then return text .. " The companion has not reported its settings yet." end
		return text
	end
end

-- a conversation's row, by the name the player gave it (Conversations.lua)
local function conversation(key, what)
	local function name() return WC.Conversations.Label(key) end
	return { key, function() return name() .. " conversation" end, function() return what:format(name()) end }
end
local BUTTON_ROWS = {
	{ "talk", "Talk button", "Hold to talk to the conversation the buttons held pick; tap to open the Companion window. A controller button, a key (with Shift, Ctrl or Alt if you like) or a mouse button: press the row, then it." },
	conversation("l1", "Held with the talk button, talks to %s. Press the row, then hold the buttons and let go."),
	conversation("l2", "Held with the talk button, talks to %s."),
	conversation("r1", "Held with the talk button, talks to %s."),
	conversation("r2", "Held with the talk button, talks to %s."),
	conversation("quick", "Held with the talk button, talks to %s."),
	{ "say", "Dictation", "Held with the talk button, what you say goes into chat as you said it." },
}
for i, def in ipairs(BUTTON_ROWS) do
	local key, label, what = def[1], def[2], def[3]
	WC.SettingsPage.Add({
		kind = "key", section = SECTION, order = 100 + i, key = key, label = label, off = WC.Link.Unheard,
		text = note(key, what),
		button = buttonText(key),
		onClick = function() if K.bindKey == key then cancelBind() else startBind(key) end end,
	})
end

-- ── values ─────────────────────────────────────────────────────────────────
local function current(key)
	local now = settings()
	if not now then return nil end
	if K.pending[key] and now[key] ~= K.pending[key] then return K.pending[key] end
	return now[key]
end
local function valueRow(key, order, label, what, options, section)
	WC.SettingsPage.Add({
		kind = "dropdown", section = section or SECTION, order = order, key = key, label = label, off = WC.Link.Unheard,
		text = function()
			local now = settings()
			if K.errors[key] then return K.errors[key] end
			if not now then return what .. " The companion has not reported its settings yet." end
			if K.pending[key] and now[key] ~= K.pending[key] then return what .. " Applying..." end
			return what
		end,
		options = options,
		get = function() return current(key) end,
		set = function(value)
			-- The player may change their choice again before the companion answers.
			if not settings() or value == current(key) then return end
			K.pending[key], K.errors[key] = value, nil
			command(("set %s %s"):format(key, value), function()
				if K.pending[key] ~= value then return end
				K.pending[key], K.errors[key] = nil, UNREAD
				refresh()
			end)
			refresh()
		end,
	})
end
-- rumble is a controller's: with none connected, beeps alone (a rumble chosen before stays listed,
-- so it can be stepped off)
valueRow("feedback", 110, "Talk feedback", "What you feel or hear when the companion starts and stops listening.",
	function()
		if WC.Pad.State() or (current("feedback") or "beep") ~= "beep" then return { "rumble", "beep", "both" } end
		return { "beep" }
	end)
valueRow("speech", 111, "Speech engine", "Whisper is more accurate; streaming is much faster; none: no speech, requests are typed.",
	function()
		local now = settings()
		return now and type(now.engines) == "table" and now.engines or {}
	end)
-- the inputs Windows lists now, which every status carries (re-sent when they change)
valueRow("mic", 112, "Microphone", "The input the companion listens on.",
	function()
		local list = {}
		local now = settings()
		for _, name in ipairs(now and type(now.mics) == "table" and now.mics or {}) do list[#list + 1] = name end
		local chosen = current("mic")
		if #list == 0 and chosen then list[1] = chosen end
		return list
	end)

for i, slot in ipairs(WC.Conversations.list) do
	valueRow("dev_load_" .. WC.Conversations.Wire(slot), 120 + i, function() return WC.Conversations.Label(slot) end,
		"Allow this conversation to run its edited addon files in the current game session. Applies at its next request.",
		function() return { "off", "on" } end, "Live addon edits")
end

-- ── the companion's answers ────────────────────────────────────────────────
local bus = WC.Module("CompanionSettings")
-- the companion lost: a press being collected for it ends; heard or lost, the rows greyed or not
bus:On("COMPANION_HEARD", function(heard)
	if not heard then cancelBind() end
	refresh()
end)
bus:On("COMPANION_STATUS", function(inbox)
	local now = type(inbox.settings) == "table" and inbox.settings or {}
	for key, value in pairs(K.pending) do
		if now[key] == value then K.pending[key] = nil end
	end
	-- collecting: the press can be taken now
	if K.bindKey and inbox.binding == K.capture then
		if WC.InCombat() or InCombatLockdown() then
			cancelBind()
		else
			K.waiting = true
			capture:EnableGamePadButton(true)
			capture:EnableKeyboard(true)
			capture:SetPropagateKeyboardInput(false)
			capture:EnableMouse(true)
		end
	end
	for _, field in ipairs({ "bind", "set" }) do
		local answer = inbox[field]
		if type(answer) == "table" and answer.key and (field == "set" or (K.attempt and answer.capture == K.attempt[answer.key])) then
			K.errors[answer.key] = tostring(answer.error or "The companion refused it.")
			K.pending[answer.key] = nil
		end
	end
	refresh()
end)

