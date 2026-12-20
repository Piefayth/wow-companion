-- The PC reports applied values. Keep a separate edit until confirmed or
-- replaced, including the refusal or interruption that made a retry necessary.
--
-- A binding capture starts on the PC. Its receipt arms the row, then both
-- sides record the same press until release. Escape or a click cancels it.
local SECTION = "Companion"
local BIND_SECONDS, APPLY_SECONDS = 30, 30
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
local K = WC.Kept("Link/CompanionSettings")
local function settings() return WC.Link.Settings() end
local function reported(key)
	local slot = K.modes[key]
	if slot then
		local agent = WC.Conversations.Agent(slot)
		return agent and agent.mode
	end
	local now = settings()
	return now and now[key]
end
local function refresh() if WC.SettingsPage.Refresh then WC.SettingsPage.Refresh() end end

K.pending, K.errors = K.pending or {}, K.errors or {}
function K.apply(key, value, capture)
	local edit = { value = value }
	K.pending[key], K.errors[key] = edit, nil
	local function failed(reason)
		if K.pending[key] == edit and not K.errors[key] then
			K.errors[key] = reason
			refresh()
		end
	end
	WC.Strip.Post({ kind = capture and "bind" or "set", field = key, capture = capture, value = value }, function(ok, receipt)
		if K.pending[key] ~= edit then return end
		if not ok then return failed(receipt and receipt.refused or UNREAD) end
		-- A no-op has no new status to confirm it.
		if reported(key) == value then
			K.pending[key], K.errors[key] = nil, nil
			return refresh()
		end
		C_Timer.After(APPLY_SECONDS, function() failed("Application unconfirmed. Retry your edit.") end)
	end)
	refresh()
end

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
	WC.Strip.Post({ kind = "bind", field = K.bindKey, capture = K.capture, value = "cancel" })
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
	local id = ("%d.%d"):format(WC.Link.Loads(), K.serial)
	K.bindKey, K.capture, K.waiting = key, id, nil
	if not K.pending[key] then K.errors[key] = nil end
	WC.Strip.Post({ kind = "bind", field = key, capture = id, value = "start" }, function(read, receipt)
		if read then return end
		if K.bindKey ~= key or K.capture ~= id or K.waiting then return end
		K.bindKey = nil
		stopCapture()
		K.errors[key] = receipt and receipt.refused or UNREAD
		refresh()
	end)
	if not K.bindKey then return end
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
	K.bindKey, K.waiting = nil, nil
	stopCapture()
	K.apply(key, names, id)
end
local function down(name)
	if not (K.bindKey and K.waiting) or K.isDown[name] then return end
	WC.Input()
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
	WC.Input()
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

-- ── the companion's answers ────────────────────────────────────────────────
local bus = WC.Module("CompanionSettings")
-- the companion lost: a press being collected for it ends; heard or lost, the rows greyed or not
bus:On("COMPANION_HEARD", function(heard)
	if not heard then
		cancelBind()
		for key in pairs(K.pending) do
			K.errors[key] = K.errors[key] or "Disconnected. Application unconfirmed."
		end
	end
	refresh()
end)
bus:On("COMPANION_STATUS", function(inbox)
	for key, edit in pairs(K.pending) do
		if reported(key) == edit.value then
			K.pending[key], K.errors[key] = nil, nil
		end
	end
	if inbox.settings and inbox.settings.agents then WC.AfterCombat(K.syncModes) end
	refresh()
end)
bus:On("COMPANION_ANSWER", function(inbox)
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
	refresh()
end)

-- The settings page keeps its mounted controls. Actions follow the current
-- capture and application handlers across a second file run.
function K.bind(key)
	if K.bindKey == key then cancelBind() else startBind(key) end
end
if K.page == WC.SettingsPage then return end
K.page = WC.SettingsPage
K.modes = {}

local function unavailable()
	return WC.Link.Status().error or WC.Link.Unheard()
end

local function buttonText(key)
	return function()
		if K.bindKey == key then
			if not K.waiting then return "Waiting..." end
			return key == "talk" and "Press a button, or a key and its modifiers" or "Hold the buttons, then let go"
		end
		local now = settings()
		if K.pending[key] then return K.pending[key].value end
		if not now then return "Not reported" end
		if not now[key] then return "Not set" end
		-- a chord: each button's glyph, joined
		local glyphs = {}
		for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name) end
		return table.concat(glyphs, " + ")
	end
end
local function note(key, what)
	return function()
		local edit = K.pending[key]
		if edit then
			local actual = reported(key)
			return (K.errors[key] or "Applying...") .. (actual and (" Current: " .. actual .. ".") or "")
		end
		return K.errors[key] or (type(what) == "function" and what() or what)
	end
end

-- A binding stays available for reassignment even when its pin is free.
local function shortcut(key)
	local function label()
		local slot = WC.Conversations.Pin(key)
		return slot and (WC.Conversations.Label(slot) .. " conversation") or (key:upper() .. " · Free")
	end
	local function help()
		local slot = WC.Conversations.Pin(key)
		if slot then return "Hold with Talk to speak to " .. WC.Conversations.Label(slot) .. "." end
		local action = (key == "l1" or key == "r1") and "Steps through tabs during Talk." or "Uses Main during Talk."
		return action .. " Assign a favorite in Chat under Organize tabs."
	end
	return { key, label, help }
end
local BUTTON_ROWS = {
	{ "talk", "Talk button", "Tap to open Companion. Hold for Main. Tap a shoulder for a favorite, repeat it to browse, then step with either shoulder. Release Talk to send." },
	shortcut("l1"), shortcut("l2"), shortcut("r1"), shortcut("r2"), shortcut("quick"),
	{ "say", "Dictation", "Held with the talk button, what you say goes into chat as you said it." },
}
for i, def in ipairs(BUTTON_ROWS) do
	local key, label, what = def[1], def[2], def[3]
	WC.SettingsPage.Add({
		kind = "key", section = SECTION, order = 100 + i, key = key, label = label, off = unavailable,
		text = note(key, what),
		button = buttonText(key),
		onClick = function() K.bind(key) end,
	})
end

-- ── values ─────────────────────────────────────────────────────────────────
local function current(key)
	return K.pending[key] and K.pending[key].value or reported(key)
end
local function valueRow(key, order, label, what, options, section)
	WC.SettingsPage.Add({
		kind = "dropdown", section = section or SECTION, order = order, key = key, label = label, off = unavailable,
		text = note(key, what),
		options = options,
		get = function() return current(key) end,
		set = function(value)
			if not settings() or (value == current(key) and not K.errors[key]) then return end
			K.apply(key, value)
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
		if chosen and not tContains(list, chosen) then list[#list + 1] = chosen end
		return list
	end)

-- Keep each dropdown mounted across reorders and read its position from the current tab list.
local MODES = "Conversation modes"
function K.syncModes()
	for key, slot in pairs(K.modes) do
		if not WC.Conversations.Index(slot) then
			WC.SettingsPage.Remove(MODES, key)
			K.modes[key] = nil
		end
	end
	for _, slot in ipairs(WC.Conversations.List()) do
		local key = WC.Conversations.ModeKey(slot)
		if not K.modes[key] then
			K.modes[key] = slot
			valueRow(key, function() return 120 + (WC.Conversations.Index(slot) or 0) end,
				function() return WC.Conversations.Label(slot) end,
				"Player helps with the game. Dev adds coding instructions and tools. Live also allows addon edits in this session.",
				WC.Conversations.Modes, MODES)
		end
	end
end
K.syncModes()
