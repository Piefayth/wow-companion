-- The PC reports applied values. Keep a separate edit until confirmed or
-- replaced, including the refusal or interruption that made a retry necessary.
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
local function settings() return WC.Link.Settings() end
local function refresh() if WC.SettingsPage.Refresh then WC.SettingsPage.Refresh() end end

local K = WC.Kept("Link/CompanionSettings")
K.pending, K.errors = K.pending or {}, K.errors or {}
function K.apply(key, value, words)
	local edit = { value = value }
	K.pending[key], K.errors[key] = edit, nil
	local function failed(reason)
		if K.pending[key] == edit and not K.errors[key] then
			K.errors[key] = reason
			refresh()
		end
	end
	edit.key = WowCompanion_Strip.Command(words, function(read, receipt)
		if not read then return failed(receipt and receipt.text or UNREAD) end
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
	WowCompanion_Strip.Command(("bind %s %s cancel"):format(K.bindKey, K.capture))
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
	K.bindKey, K.capture, K.waiting = key, id, nil
	if not K.pending[key] then K.errors[key] = nil end
	WowCompanion_Strip.Command(("bind %s %s start"):format(key, id), function(read, receipt)
		if read then return end
		if K.bindKey ~= key or K.capture ~= id or K.waiting then return end
		K.bindKey = nil
		stopCapture()
		K.errors[key] = receipt and receipt.text or UNREAD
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
	K.apply(key, names, ("bind %s %s %s"):format(key, id, names))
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
	local now = type(inbox.settings) == "table" and inbox.settings or {}
	if now.agents then WC.AfterCombat(K.syncRows) end
	for key, edit in pairs(K.pending) do
		local refusal = inbox.set or inbox.bind
		if not inbox.submission or inbox.submission == edit.key then
			if refusal and refusal.key == key then
				K.errors[key] = refusal.error or "The companion refused it."
			elseif now[key] == edit.value then
				K.pending[key], K.errors[key] = nil, nil
			end
		end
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
	local refusal = inbox.bind
	if refusal and K.bindKey == refusal.key and refusal.capture == K.capture then
		K.bindKey, K.waiting = nil, nil
		stopCapture()
		K.errors[refusal.key] = refusal.error or "The companion refused it."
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
-- what: a string, or a function for one that changes
local function note(key, what)
	return function()
		local text = type(what) == "function" and what() or what
		local now = settings()
		local edit = K.pending[key]
		if edit then
			local actual = now and now[key]
			return (K.errors[key] or "Applying...") .. (actual and (" Current: " .. actual .. ".") or "")
		end
		if K.errors[key] then return K.errors[key] end
		if not now then return text .. " The companion has not reported its settings yet." end
		return text
	end
end

-- A binding stays available for reassignment even when its pin is free.
local function shortcut(key)
	local function label()
		local slot = WC.Conversations.pins[key]
		return slot and (WC.Conversations.Label(slot) .. " conversation") or (key:upper() .. " · Free")
	end
	local function help()
		local slot = WC.Conversations.pins[key]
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
		kind = "key", section = SECTION, order = 100 + i, key = key, label = label, off = WC.Link.Unheard,
		text = note(key, what),
		button = buttonText(key),
		onClick = function() K.bind(key) end,
	})
end

-- ── values ─────────────────────────────────────────────────────────────────
local function current(key)
	local now = settings()
	return K.pending[key] and K.pending[key].value or now and now[key]
end
local function valueRow(key, order, label, what, options, section)
	return WC.SettingsPage.Add({
		kind = "dropdown", section = section or SECTION, order = order, key = key, label = label, off = WC.Link.Unheard,
		text = note(key, what),
		options = options,
		get = function() return current(key) end,
		set = function(value)
			if not settings() or (value == current(key) and not K.errors[key]) then return end
			K.apply(key, value, ("set %s %s"):format(key, value))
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

local function addConversation(i, slot)
	local model = WC.SettingsPage.Add({
		kind = "button", section = "Models", order = i, key = "agent_model_" .. WC.Conversations.Wire(slot),
		label = function() return WC.Conversations.Label(slot) end,
		button = function() return WC.Conversations.ModelName(WC.Conversations.Agent(slot)) end,
		text = function()
			local agent = WC.Conversations.Agent(slot)
			if not agent then return "Waiting for model settings." end
			return WC.Conversations.ModelTitle(agent) .. "\nApplies to the next request. Each engine resumes its own thread."
		end,
		off = function()
			if not WC.ConvMenu then return "Agent disabled" end
			return WC.Link.Unheard() or not WC.Conversations.Agent(slot) and "Not reported" or nil
		end,
		onClick = function() WC.ConvMenu.Models(slot) end,
	})
	local permission = valueRow("dev_load_" .. WC.Conversations.Wire(slot), 120 + i, function() return WC.Conversations.Label(slot) end,
		"Allow this conversation to run its edited addon files in the current game session. Applies at its next request.",
		function() return { "off", "on" } end, "Live addon edits")
	return { model = model, permission = permission, order = i }
end

local mounted = {}
function K.syncRows()
	local current = {}
	for i, slot in ipairs(WC.Conversations.list) do
		local rows = mounted[slot] or addConversation(i, slot)
		if rows.order ~= i then
			rows.order, rows.model.order, rows.permission.order = i, i, 120 + i
		end
		current[slot] = rows
	end
	for slot in pairs(mounted) do
		if not current[slot] then
			local wire = WC.Conversations.Wire(slot)
			WC.SettingsPage.Remove("Models", "agent_model_" .. wire)
			WC.SettingsPage.Remove("Live addon edits", "dev_load_" .. wire)
		end
	end
	mounted = current
end
K.syncRows()

