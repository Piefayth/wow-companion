-- Link delivers authoritative Mail first. Stream.lua reads disposable previews
-- only after joining from a fresh write. The companion writes Mail.lua and
-- "rings" a bell sound file; we hear the bell and load the next slot addon
-- (WowCompanion_S001...), which reads the inbox. Every message is handed to the
-- handler registered for its kind (WC.Link.Handle): this file handles the
-- channel's own and the chat box's (Chat.lua); WowCompanion_Agent registers the
-- agents'. Addon files run again (dev_load) are no handler's: only a write
-- of the PC's reaches them (below). Agent Off keeps the Compendium window host and dictation.
-- The PC runs no agent and sends no conversation history in this mode.
-- Link needs Core. WowCompanion_Mailbox (needs Link) holds the inbox, Mail.lua, written by
-- the PC; Signals/ the bells, written there by the PC (src/bells.rs); Build.lua (WowCompanion_Build) is the build
-- install stamped, its commit and a hash of the installed files (install::build_id), never
-- in the repository. The Simple Controller suite never ships with the companion: what of
-- ours uses it takes it as an optional integration (OptionalDeps), present only when loaded.
-- Also here: the talk button (WoW's binding of it written from the companion's settings.talk,
-- below) and /wc (WC.Link.Slash). Saved: WowCompanionLinkDB.
-- dev-load: never (the channel, never changed in the live game: CLAUDE.md, Changing the channel)
--   WC.Link.Handle(kind, fn)    fn(inbox) -> outcome string
--   WC.Link.Run(step)           a step through its handler: ok, outcome
--   WC.Link.Current()           the conversation slot of the message being handled
--   WC.Link.Slash(word, fn)     a /wc subcommand
--   WC.Link.Slots()             slots taken this session, and how many there are
--   WC.Link.PreviewOwner()      holder of the preview with UI rollback, or "none"
--   WC.Link.Settings()          the companion's settings as its last status said
--                               (talk, and the chords l1, l2, r1, r2, quick, say,
--                               as WoW names joined with +; feedback, speech, mic,
--                               engines, mics: the inputs Windows lists now), or
--                               nil while it has said none
--   WC.Link.Status()            that last status message itself
-- Bus messages sent: TALK_DOWN, TALK_RELEASE(held), TALK_UP, TALK_ENDED (the
-- talk button's press and release), JOB_MESSAGE(inbox) (a handled message that
-- names a job or lists jobs: their states for whoever keeps them),
-- LINK_STEP(step, ok, outcome) (a follow-up step ran), MAILBOX_JOBS(jobs),
-- COMPANION_STATUS(inbox) (the held status, newest only), COMPANION_ANSWER(inbox)
-- (the answer to one settings command, after the status it depends on).

local SLOTS_PREFIX = "WowCompanion"
local SIGNALS = "Interface\\AddOns\\WowCompanion_Link\\Signals\\"

WC.Saved("WowCompanion_Link", "WowCompanionLinkDB")

local nextSlot = 1
-- the slots the client found at launch (folders made since are invisible to it
-- until a full restart), counted as polling begins
local slotCount = 0
-- the last of this session's writes handled; its bells go up to BELLS
local applied = 0
local BELLS = 512
-- at this many left (slots or bells), a reload is asked for once
local RELOAD_AT = 16
-- the poll's counts, saved at every reload (empty: rings that found nothing
-- newer); and when this session's polling began
local channel = { plays = 0, taken = 0, slowed = 0, empty = 0 }
local enteredAt = 0

local function say(message)
	WC.Say("Companion: " .. message)
end

-- a message that could not be handled, said in chat
local function report(key, value)
	say(key .. ": " .. tostring(value))
end

local function slotName(n)
	return ("%s_S%03d"):format(SLOTS_PREFIX, n)
end

local function wire(slot)
	return (slot == nil or slot == "") and "main" or slot
end

-- The game's half of the audit trail (src/audit.rs; tools/audit.py merges
-- both): what arrived, what was drawn, what the window predicted. Kept in
-- WowCompanionLinkDB.audit, the newest 600 lines, readable after a reload.
local function audit(what, slot, detail)
	if type(WowCompanionLinkDB) ~= "table" then return end
	local log = WowCompanionLinkDB.audit or {}
	WowCompanionLinkDB.audit = log
	log[#log + 1] = ("%.0f game %s %s %s"):format(time() * 1000, wire(slot), what, tostring(detail or ""))
	while #log > 600 do table.remove(log, 1) end
end

-- Every kind of message the PC sends, by name; WC.Link.Handle adds to it, and steps and follow-ups
-- reach only what is here (dev_load, below, is not).
local handlers = {}
-- the conversation of the message being handled, so what its steps report (code
-- ran, a panel opened, a failure) lands in that conversation
local current

-- The talk button in the game. The companion holds which button it is
-- (settings.talk in its status, set on our settings page,
-- docs/proposals/settings-in-game.md); WoW's binding of it to our button is a
-- copy we write (writeTalkBinding below), never in WoW's Keybindings screen,
-- where a change would come with no press for the companion to see. It runs on
-- press and release, so a tap is told from a hold: a tap is the Companion
-- button's (WC.Tap.Fire, Core's Tap.lua), a hold does nothing here (the PC's
-- push-to-talk, its clip named by the PC's `heard`). TALK_DOWN and TALK_UP go
-- out on both edges so the board and chat wheel can follow the hold.
local TAP_MAX = 0.35
local downAt
local onStatus, strip, stream

local fightTap
local function talkEdge(keystate)
	if keystate == "down" then
		downAt = GetTime()
		WC.Send("TALK_DOWN")
		return
	end
	local held = downAt and GetTime() - downAt
	downAt = nil
	WC.Send("TALK_RELEASE", held)
	WC.Send("TALK_UP")
	WC.Send("TALK_ENDED")
	if held and held < TAP_MAX and not fightTap() then WC.Tap.Fire() end
end
-- In a fight a tap shows or hides the window given as the button's frame ref
-- "fightTap" (the Companion window, WindowKeys.lua), from secure code: our
-- code may not show a protected window then. Secure code has no clock, but the
-- state driver is one: every 0.2 s it sets "state-tick" back to its value when
-- anything changed it (SecureStateDriver.lua's resolveDriver), and each set-back
-- counts a step while the button is held; let go before the second step is a
-- tap (taps of 91 to 150 ms counted 0 or 1, a 2 s talk 10; docs/history.md,
-- 2026-11-26).
local talkButton
fightTap = function()
	return InCombatLockdown() and talkButton and talkButton:GetAttribute("frameref-fightTap") ~= nil
end
WC.AfterCombat(function()
	talkButton = _G.WCTalkKey or CreateFrame("Button", "WCTalkKey", UIParent, "SecureHandlerClickTemplate")
	talkButton:RegisterForClicks("AnyDown", "AnyUp")
	talkButton:SetAttribute("ticks", 0)
	local clock = _G.WCTalkClock or CreateFrame("Frame", "WCTalkClock", UIParent, "SecureHandlerAttributeTemplate")
	SecureHandlerSetFrameRef(talkButton, "clock", clock)
	SecureHandlerSetFrameRef(clock, "key", talkButton)
	clock:SetAttribute("_onattributechanged", [[
		if name ~= "state-tick" or value ~= 0 then return end
		local key = self:GetFrameRef("key")
		if not key:GetAttribute("held") then return end
		key:SetAttribute("ticks", key:GetAttribute("ticks") + 1)
		self:SetAttribute("state-tick", 1)
	]])
	talkButton:SetAttribute("_onclick", [[
		local window = self:GetFrameRef("fightTap")
		if not (window and PlayerInCombat()) then return end
		if down then
			self:SetAttribute("ticks", 0)
			self:SetAttribute("held", true)
			self:GetFrameRef("clock"):SetAttribute("state-tick", 1)
			return
		end
		if not self:GetAttribute("held") then return end
		self:SetAttribute("held", false)
		if self:GetAttribute("ticks") >= 2 then return end
		local panel = self:GetFrameRef("panel")
		if window:IsShown() then
			if panel and panel:IsShown() then
				panel:Hide()
			end
			window:Hide()
		else
			if panel and window:GetAttribute("tab") == window:GetAttribute("panelTab") and window:GetAttribute("panelWant") then
				panel:Show()
			end
			window:Show()
		end
	]])
	RegisterStateDriver(clock, "tick", "0")
	talkButton:HookScript("OnClick", function(_, _, down) talkEdge(down and "down" or "up") end)
end)
local TALK_ACTION = "CLICK WCTalkKey:LeftButton"

-- A clip let go, named by the job the PC made for it: its state goes out as
-- every job's does (JOB_MESSAGE), to the window's model and dictation's wait.
function handlers.heard()
	return "heard"
end

-- The talk button's names as WoW binds a key: a key held with modifiers
-- ("LCTRL+P") is "CTRL-P", its modifiers in WoW's order (either side's Ctrl
-- presses it, as in Key Bindings); one button is its own name.
local MODIFIER = { LALT = "ALT", RALT = "ALT", LCTRL = "CTRL", RCTRL = "CTRL", LSHIFT = "SHIFT", RSHIFT = "SHIFT" }
local function binding(names)
	local held, key = {}, nil
	for name in tostring(names):gmatch("[^+]+") do
		if MODIFIER[name] then held[MODIFIER[name]] = true else key = name end
	end
	-- modifiers alone: the last of them is the key
	if not key then return (tostring(names):match("([^+]+)$")) end
	local out = {}
	for _, m in ipairs({ "ALT", "CTRL", "SHIFT" }) do
		if held[m] then out[#out + 1] = m end
	end
	out[#out + 1] = key
	return table.concat(out, "-")
end

-- WoW's binding of the talk button, written from the companion's settings.talk
-- (out of combat): the button the companion reports, and no other, clicks ours.
-- A key that holds ours and is no longer the talk button is cleared. A talk
-- button WoW binds to something else keeps it (our settings row refuses such a
-- button; this is one bound since): its tap then opens nothing, and we say so.
local told
local function writeTalkBinding(talk)
	local changed = false
	for _, key in ipairs({ GetBindingKey(TALK_ACTION) }) do
		if key ~= talk then
			SetBinding(key)
			changed = true
		end
	end
	local action = talk and GetBindingAction(talk) or ""
	if talk and action == "" then
		SetBindingClick(talk, "WCTalkKey")
		changed = true
	elseif talk and action ~= TALK_ACTION and told ~= talk then
		told = talk
		say(("the talk button (%s) is %s in Key Bindings, so its tap opens nothing; unbind it there or set another talk button.")
			:format(WowCompanion_Glyph(talk), GetBindingName(action) or action))
	end
	if changed then SaveBindings(GetCurrentBindingSet()) end
end

-- The companion's state, its last `status` (docs/proposals/settings-in-game.md,
-- Protocol): `mic` false while the chosen microphone is gone (unplugged, or the
-- headset taken by a phone), assumed there at every load until the companion
-- says otherwise (Status.lua draws it); `settings` the values it runs with (none
-- until it has reported them: our settings page says so); `binding`, `bind`,
-- `set` its answers to the page's bind and set commands.
local mic = true
local lastStatus = {}
function handlers.status(inbox)
	if inbox.mic ~= nil then mic = inbox.mic and true or false end
	lastStatus = inbox
	if onStatus then onStatus(inbox.settings) end
	local talk = type(inbox.settings) == "table" and inbox.settings.talk
	if talk then WC.AfterCombat(function() writeTalkBinding(binding(talk)) end) end
	WC.Send("COMPANION_STATUS", inbox)
	return "status: mic " .. tostring(mic)
end

-- The companion's answer to one settings command (src/settings_page.rs): a
-- refusal, `binding` (collecting a press), `created` or `restored`. The status
-- it depends on is held and applied before it.
function handlers.answer(inbox)
	WC.Send("COMPANION_ANSWER", inbox)
	return "answer"
end

-- A refusal releases its command immediately. The PC supplies the reason.
function handlers.notice(inbox)
	if inbox.rejected then WC.Link.StripReceipt(inbox) end
	local text = tostring(inbox.text or "")
	WC.Say("|cffff7777" .. text .. "|r")
	return "notice shown"
end

-- dev_load >>> (tools/test_preview.py loads this block)
-- Addon files run again from the PC command (src/dev_load.rs), which checks a conversation's
-- permission. Only a PC write reaches this dispatch. Each file runs as its
-- addon's own code: compiled under the name the game gives it (its errors and the stack name the file,
-- so Core's gate takes what it defines as ours, never agent code), called with its addon's name and a
-- private table that refuses use (the game hands the real one only to the addon's own load). A table
-- the file puts in _G or WC where another stood becomes that one: the old table takes the new one's
-- fields (and metatable), and the new one, which the file's own functions hold, reads and writes
-- through to it; so whatever took the old (`local S = WC.Style`) sees the new code. A function another
-- file took into a local at its load stays the old one; what the file kept is its own (WC.Kept, Engine.lua). Refused in a fight or a restriction of the
-- game's (WC.Held). Every batch compares its predecessor and build, compiles
-- both directions, and arms rollback before executing any replacement.
local PRIVATE = setmetatable({}, {
	__index = function() error("this file reads its addon's private table, which the game hands only to the addon's own load", 2) end,
	__newindex = function() error("this file writes its addon's private table, which the game hands only to the addon's own load", 2) end,
})
-- A replacement definition owns its complete set of exports.
local function adopt(old, new)
	for k in pairs(old) do rawset(old, k, nil) end
	for k, v in pairs(new) do rawset(old, k, v == new and old or v) end
	setmetatable(old, getmetatable(new))
	for k in pairs(new) do rawset(new, k, nil) end
	setmetatable(new, { __index = old, __newindex = old })
end
local function keepTables(t, before, remember)
	for k, old in pairs(before) do
		local new = rawget(t, k)
		if type(old) == "table" and type(new) == "table" and not rawequal(new, old) then
			if remember then remember(old) end
			adopt(old, new)
			rawset(t, k, old)
		end
	end
end
-- An installed file cannot remove an export it never defined. Record the
-- bindings changed during the synchronous load, before play resumes.
local function watchExports()
	local before, metas = {}, {}
	local function remember(t)
		if before[t] then return end
		local fields = {}
		for k, v in pairs(t) do fields[k] = v end
		before[t] = fields
		metas[t] = getmetatable(t)
	end
	remember(_G)
	remember(WC)
	for _, v in pairs(WC) do if type(v) == "table" then remember(v) end end
	return remember, function(undo)
		local function changed(t, k, old, new)
			undo(function() if rawequal(rawget(t, k), new) then rawset(t, k, old) end end)
		end
		for t, fields in pairs(before) do
			local oldMeta, newMeta = metas[t], getmetatable(t)
			if not rawequal(oldMeta, newMeta) then
				undo(function() if rawequal(getmetatable(t), newMeta) then setmetatable(t, oldMeta) end end)
			end
			for k, old in pairs(fields) do
				local new = rawget(t, k)
				if not rawequal(old, new) then changed(t, k, old, new) end
			end
			for k, new in pairs(t) do if fields[k] == nil then changed(t, k, nil, new) end end
		end
	end, before
end
-- Restore published bindings on failure before adopting a replacement table.
-- Session owners with callbacks or in-flight transactions require a reload.
local function runFile(fn, addon, remember)
	local _, changed, before = watchExports()
	local ok, err = pcall(fn, addon, PRIVATE)
	if not ok then
		changed(function(undo) undo() end)
		error(err, 0)
	end
	keepTables(_G, before[_G], remember)
	keepTables(WC, before[WC], remember)
end
-- An attachment is not necessarily an allocation: an addon can reparent an existing
-- widget into the window. Read the public hierarchy at the two lease boundaries.
-- Nothing outside the borrowed window and the lease's own overlay is ours to hide.
local unknownParent = {}
local function widgetParents()
	local parents = {}
	local frame = EnumerateFrames()
	while frame do
		parents[frame] = unknownParent
		if not frame:IsForbidden() then
			local parent = frame:GetParent()
			if not issecretvalue(parent) then parents[frame] = parent or false end
			for _, region in ipairs({ frame:GetRegions() }) do
				if not issecretvalue(region) then parents[region] = frame end
			end
		end
		frame = EnumerateFrames(frame)
	end
	return parents
end
local function checkAttachments(frame, parents)
	assert(not frame:IsForbidden(), "cannot inspect a forbidden frame in the Companion window")
	for _, region in ipairs({ frame:GetRegions() }) do
		assert(not issecretvalue(region) and parents[region] == frame, "unaccounted region in the Companion window")
	end
	for _, child in ipairs({ frame:GetChildren() }) do
		assert(not issecretvalue(child) and parents[child] == frame, "unaccounted child frame in the Companion window")
		checkAttachments(child, parents)
	end
end
local function within(parents, object, root)
	while object do
		if object == root then return true end
		object = parents[object]
	end
	return false
end
local parked
local function previewOwner()
	return WCPreview and WCPreview.id or "none"
end
local function watchWindow(window)
	if not parked then
		parked = CreateFrame("Frame")
		parked:Hide()
	end
	local before = widgetParents()
	assert(before[window] ~= nil and before[window] ~= unknownParent, "cannot inspect the Companion window")
	checkAttachments(window, before)
	local overlay
	local function overlayParent()
		if not overlay then
			overlay = CreateFrame("Frame", nil, UIParent)
			overlay:SetFrameStrata("FULLSCREEN")
			overlay:SetAllPoints(window)
		end
		return overlay
	end
	return function(perform, uncertain)
		local function retire(child)
			perform(function() child:Hide() end)
			perform(function() child:ClearAllPoints() end)
			perform(function()
				child:SetParent(parked)
				assert(child:GetParent() == parked, "the game refused to detach a preview widget")
			end)
		end
		if overlay then retire(overlay) end
		local after = widgetParents()
		local retired = {}
		local added, moved, outside, named = 0, 0, 0, 0
		for child, old in pairs(before) do
			if old ~= after[child] and (within(before, child, window)
				or within(after, child, window) or within(after, child, overlay)) then
				moved = moved + 1
				perform(function()
					assert(old ~= unknownParent, "the original widget parent is restricted")
					child:SetParent(old or nil)
					assert(child:GetParent() == (old or nil), "the game refused to restore a widget's parent")
				end)
			end
		end
		if moved > 0 then after = widgetParents() end
		for child, parent in pairs(after) do
			if before[child] == nil then
				if within(after, child, overlay) then
					retired[#retired + 1] = child
					perform(function() if child:GetName() then named = named + 1 end end)
				elseif within(after, child, window) then
					retired[#retired + 1] = child
					if before[parent] ~= nil then
						added = added + 1
						retire(child)
					end
				else
					outside = outside + 1
				end
			end
		end
		-- Hide and reparent can themselves run widget scripts.
		perform(function() checkAttachments(window, before) end)
		if added > 0 then
			uncertain(("%d new widget attachment(s) on the shared window. Addon caches can still hold them."):format(added))
		end
		if moved > 0 then uncertain("Existing widgets changed parents. Their layout can still have changed.") end
		if named > 0 then uncertain("The overlay created named widgets. Their names survive until /reload.") end
		if outside > 0 then uncertain("New widgets appeared outside the preview window. Their owner could not be verified.", true) end
		return function()
			local reclaimed = false
			for _, child in ipairs(retired) do
				perform(function()
					local ancestor = child
					while ancestor and ancestor ~= parked do ancestor = ancestor:GetParent() end
					if ancestor ~= parked then
						retire(child)
						reclaimed = true
					end
				end)
			end
			assert(not reclaimed, "a retired widget was attached to the live UI after restoring the installed files")
		end
	end, overlayParent
end
-- The PC can disappear after any write. Keep the undo list and installed
-- chunks here, armed before the first changed chunk or window action runs.
local function beginPreview(inbox, back)
	local old = WCPreview
	if old and old.restore then old.restore() end
	if WCPreview and WCPreview.incomplete then return nil, WCPreview.result end
	local available, restoreWindow, overlayParent
	if not inbox.holder then
		available = WC.Link and WC.Link.PreviewWindow
		if not available then return nil, "the Companion window addon is not loaded" end
		local ok, window, why = pcall(available)
		if not ok then return nil, tostring(window) end
		if not window then return nil, why or "window unavailable" end
		ok, restoreWindow, overlayParent = pcall(watchWindow, window)
		if not ok then return nil, "could not inspect the installed window: " .. tostring(restoreWindow) end
	end
	local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
	local from = #errors
	local P = { id = inbox.preview, available = available, holder = inbox.holder, build = inbox.build }
	if WCPreview and WCPreview.result and WCPreview.result:match("^RESTORE UNVERIFIED") then
		P.previousResult = WCPreview.result
	end
	local seconds = inbox.lease
	local undo, deadline, closing = {}, seconds and GetTime() + seconds, false
	function P.Undo(fn) undo[#undo + 1] = fn end
	function P.active() return WCPreview == P and not closing and (not deadline or GetTime() < deadline) end
	function P.overlayParent()
		assert(P.active() and not WC.Held(), "preview unavailable")
		return overlayParent()
	end
	function P.restore()
		if WCPreview ~= P or not P.restore then return end
		closing = true
		if WC.Held() then
			if not P.deferred then
				P.deferred = true
				WC.AfterCombat(P.restore, WC.Held)
			end
			return "restore pending until the game is free"
		end
		P.restore = nil
		local restored = "RESTORED: installed files and window attachments. Use /reload to clear private Lua state or permanent hooks left without an undo."
		local result = { restored }
		local blocked = false
		local function incomplete(reason)
			result[1] = "RELOAD REQUIRED: Use /reload to restore the installed UI."
			blocked = true
			result[#result + 1] = reason
		end
		local function uncertain(reason, outside)
			if result[1] == restored then result[1] = "RESTORE UNVERIFIED: Use /reload for a guaranteed fresh UI." end
			if not outside then blocked = true end
			result[#result + 1] = reason
		end
		local function perform(fn)
			local ok, err = pcall(fn)
			if not ok then incomplete(tostring(err)) end
		end
		local rollbackFrom = #errors
		for i = #undo, 1, -1 do perform(undo[i]) end
		local verify
		if restoreWindow then perform(function() verify = restoreWindow(perform, uncertain) end) end
		for _, fn in ipairs(back) do perform(fn) end
		if verify then perform(verify) end
		if #errors > rollbackFrom then incomplete("The game reported a Lua error during restore.") end
		for i = from + 1, #errors do
			result[#result + 1] = ("x%s %s"):format(tostring(errors[i].count), tostring(errors[i].message):sub(1, 600))
		end
		local said = table.concat(result, "\n"):sub(1, 6000)
		WCPreview = { id = P.holder and ("restored-" .. P.id) or P.id, result = said, incomplete = blocked }
		return said
	end
	function P.renew(minimum)
		if not seconds or not P.active() or (P.owns and not P.owns()) then return false end
		deadline = GetTime() + math.max(seconds, minimum or 0)
		return true
	end
	local function expire()
		if WCPreview ~= P or closing then return end
		local left = deadline - GetTime()
		if left > 0 then C_Timer.After(left, expire) else P.restore() end
	end
	WCPreview = P
	if seconds then C_Timer.After(seconds, expire) end
	return P
end
local function devLoad(inbox)
	if time() >= (tonumber(inbox.due) or 0) then return "dev_load: past its due, nothing run" end
	local function answer(text)
		WC.Link.StripSend(("WCREQ %s\n%s"):format(tostring(inbox.key), text):sub(1, 6000), 8)
		return text
	end
	if inbox.owner then
		local P = WCPreview
		if not P or P.holder or P.id ~= inbox.owner then return answer("no matching preview") end
		if inbox.release then return answer(P.result or P.restore()) end
		return answer(P.renew and P.renew() and "RENEWED" or "preview inactive")
	end
	local why = WC.Held()
	if why then return answer("BUSY " .. why) end
	if not inbox.previous or inbox.previous ~= previewOwner() then return answer("OWNER " .. previewOwner()) end
	if not inbox.build or inbox.build ~= WowCompanion_Build then return answer("BUSY the running game has not loaded the installed build") end
	local current = WCPreview
	if current and current.restore and (inbox.holder ~= current.holder or current.build ~= inbox.build) then
		return answer("BUSY another owner holds the live addon files")
	end
	if inbox.restore then
		if not inbox.holder or not current or not current.restore then return answer("BUSY no matching edit") end
		return answer(current.restore())
	end
	if not inbox.preview or inbox.preview == inbox.previous or not inbox.changes
		or not inbox.holder and (not inbox.lease or inbox.lease <= 0) then return answer("BUSY invalid edit") end
	local prepared, back, paths = {}, {}, {}
	for i, file in ipairs(inbox.changes) do
		local path = file.path
		local addon = path:match("^[^/]+")
		if not addon or not C_AddOns.IsAddOnLoaded(addon) then return answer("BUSY addon not loaded: " .. path) end
		local chunk = "@Interface\\AddOns\\" .. path:gsub("/", "\\")
		local fn, err = loadstring(file.text, chunk)
		if not fn then return answer("BUSY " .. tostring(err)) end
		local installed, problem = loadstring(file.installed, chunk)
		if not installed then return answer("BUSY rollback: " .. tostring(problem)) end
		paths[i] = path
		prepared[i] = function(remember)
			back[i] = function() runFile(installed, addon) end
			runFile(fn, addon, remember)
		end
	end
	local preview, reason = beginPreview(inbox, back)
	if not preview then return answer("BUSY " .. reason) end
	local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
	local from = #errors
	local out = {}
	if #prepared > 0 then
		local remember, exports = watchExports()
		for _, apply in ipairs(prepared) do
			local ok, err = pcall(apply, remember)
			if not ok then out[#out+1] = "x1 " .. tostring(err):sub(1, 600) end
			if not ok or #errors > from then break end
		end
		exports(preview.Undo)
	end
	for i = from + 1, #errors do
		out[#out + 1] = ("x%s %s"):format(tostring(errors[i].count), tostring(errors[i].message):sub(1, 600))
	end
	if #out > 0 then
		local restored = preview.restore()
		return answer("BUSY preview files failed\n" .. restored .. "\n" .. table.concat(out, "\n"))
	end
	out[1] = (inbox.holder and "LOADED " or "PREVIEW ") .. table.concat(paths, " ")
	if preview.previousResult then out[#out + 1] = "Previous preview: " .. preview.previousResult end
	return answer(table.concat(out, "\n"))
end
-- <<< dev_load

-- One message, as if it had come alone (from a write or the mailbox's lines).
-- Ledger lines acknowledge text. Only a live copy can spend the session's
-- separate receipt for its action, identified by conversation and line number.
local actions = {}
local HELD = "held already"
local function dispatch(inbox, label)
	local handler = inbox.kind == "dev_load" and devLoad or handlers[inbox.kind or ""]
	if not handler then
		report(label, "unknown kind: " .. tostring(inbox.kind))
		return
	end
	current = inbox.slot
	do
		local list = {}
		for _, e in ipairs(type(inbox.list) == "table" and inbox.list or {}) do
			if type(e) == "table" then list[#list + 1] = ("%.0f=%s"):format(tonumber(e.job) or 0, tostring(e.state)) end
		end
		audit("recv", inbox.slot, ("%s%s%s%s%s%s"):format(tostring(inbox.kind),
			inbox.job and (" job=%.0f"):format(inbox.job) or "", inbox.state and (" " .. inbox.state) or "",
			inbox.who and (" who=" .. inbox.who) or "", #list > 0 and (" list{" .. table.concat(list, ",") .. "}") or "",
			inbox.text and (" " .. tostring(inbox.text):sub(1, 60)) or ""))
	end
	local ok, result = WC.Perf.Call("Link handle " .. tostring(inbox.kind), handler, inbox)
	if not ok then
		current = nil
		report(label, "error: " .. tostring(result))
		return
	end
	if result ~= HELD and (inbox.job or inbox.list) then WC.Send("JOB_MESSAGE", inbox) end
	-- A reply and the action it describes are one thought, so they ride in one
	-- message: two sends would mean two bells and two seconds of waiting between
	-- reading the answer and seeing what it did.
	local following = inbox.andThen
	if following then
		local slot = inbox.slot or ""
		actions[slot] = actions[slot] or {}
		local id = tostring(inbox.n)
		if actions[slot][id] then
			current = nil
			return
		end
		actions[slot][id] = true
		local done, outcome = pcall(handlers[following.kind or ""], following)
		if not done then
			report(label .. " follow-up", "error: " .. tostring(outcome))
		end
		WC.Send("LINK_STEP", following, done, outcome)
	end
	current = nil
end

-- The inbox, read through the next slot: every write of this session newer than
-- the last handled is handled, in order. A ring that finds none newer was
-- false (the game reads an empty bell as playing at a busy moment,
-- docs/proposals/reliable-channel.md): a slot spent, nothing lost. Writes of an
-- earlier session are never handled again. `bell` is what the poll saw when it
-- took the slot (check); every take is audited with it.
local floor
-- A load count only orders writes within an account. Never learn an owner
-- from Mail.lua, which is shared by every login on this client.
local function ourMail(mail)
	local id = WowCompanionLinkDB.mailOwner
	return type(id) == "string" and id:match("^Player%-.+") and type(mail) == "table" and mail.owner == id
end

-- The inbox's held state (src/inbox.rs `hold`: the settings page's status, the
-- usage footer): the newest of each key, numbered, read at the load and at every
-- slot, each number handled once, before the writes so an answer finds the state
-- it depends on.
local held = {}
local function hold(state, label)
	for _, s in ipairs(type(state) == "table" and state or {}) do
		if type(s) == "table" and type(s.key) == "string" and type(s.v) == "number"
			and type(s.msg) == "table" and s.v > (held[s.key] or 0) then
			held[s.key] = s.v
			dispatch(s.msg, label)
		end
	end
end

-- This load's name (its GetTime at the load, in ms: no two loads share one) and
-- the PC's knowledge of it. Writes run only from an inbox the PC stamped with
-- this load (src/inbox.rs `send_with`), so a dead process's writes never run in
-- a relaunched game, whoever wins the race to the inbox. The PC learns the name,
-- with this UI session's number, from the screen's corner (Strip.lua `Name`),
-- shown while the companion is heard and the load unstamped, and hidden at
-- logout: nothing asks, waits for an answer or says it again; the PC stamps
-- when it sees it, and answers with a write of its own.
-- Until stamped, the bells already rung in what was read are passed over (`quiet`).
local name, token, stamped, quiet, heard = nil, nil, false, 0, false
local function show()
	if not strip then return end
	if heard and not stamped and name then
		strip.Name(WowCompanionLinkDB.loads, name)
	else
		strip.Name(nil)
	end
end
-- the next bell to wait for: past the writes applied, or, unstamped, past the
-- bells passed over too. Kept as they change, so the poll reckons nothing.
local due = 1
local function reckon()
	due = (stamped and applied or math.max(applied, quiet)) + 1
end

-- Running low on slots or bells (a reload refills both): a reload asked for once
-- (the Agent's panel takes it), while some remain for what is on its way.
local asked = false
local function askReload()
	if asked or math.min(slotCount - (nextSlot - 1), BELLS - (due - 1)) > RELOAD_AT then return end
	asked = true
	if handlers.reload then
		local ok, err = pcall(handlers.reload, { kind = "reload" })
		if ok then return end
		report("Reload request failed", err)
	end
	say("Messages from the companion are running low for this session: reload soon.")
end

local function receive(bell)
	local slot = nextSlot
	nextSlot = nextSlot + 1
	WowCompanion_Mail = nil
	local _, loaded, reason = WC.Perf.Call("Link slot load", C_AddOns.LoadAddOn, slotName(slot))
	local inbox = WowCompanion_Mail
	WowCompanion_Mail = nil
	if not loaded or type(inbox) ~= "table" then
		report("slot " .. slot, "failed: " .. tostring(reason))
		return
	end
	if ourMail(inbox) then hold(inbox.state, "state") end
	local ours = ourMail(inbox) and inbox.session == WowCompanionLinkDB.loads
	local last = ours and tonumber(inbox.bell) or 0
	if ours and inbox.load ~= token then
		-- written before the PC knew this load: none of it runs here
		local was = stamped
		stamped, quiet = false, math.max(quiet, last)
		reckon()
		if was then show() end
		audit("take", "", ("slot=%d not stamped for this load: past %d %s"):format(slot, quiet, bell))
		return askReload()
	end
	if ours and not stamped then stamped = true reckon() show() end
	if last <= applied then
		channel.empty = channel.empty + 1
		audit("take", "", ("slot=%d nothing newer than %d %s"):format(slot, applied, bell))
		return askReload()
	end
	audit("take", "", ("slot=%d writes %d-%d %s"):format(slot, applied + 1, last, bell))
	local from = applied
	applied = last
	reckon()
	for _, write in ipairs(type(inbox.writes) == "table" and inbox.writes or {}) do
		if type(write) == "table" and type(write.n) == "number" and write.n > from and write.n <= last then
			for _, message in ipairs(type(write.messages) == "table" and write.messages or {}) do
				if type(message) == "table" then dispatch(message, "write " .. write.n) end
			end
		end
	end
	if floor and last > floor and stream then stream.Join(inbox.stream, last) end
	askReload()
end

-- An error anywhere in polling or handling a message is caught, said once, and
-- polling goes on. Unguarded, one error could stop the companion hearing
-- anything until a /reload.
local reportedFailures = {}
local function safely(label, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		local key = label .. tostring(err)
		if not reportedFailures[key] then
			reportedFailures[key] = true
			WC.Problem(("%s failed: %s"):format(label, tostring(err)))
		end
	end
end

-- The bells (docs/proposals/reliable-channel.md): bell n rings when write n of
-- the session is in the inbox, a set per session (loads % 3), each empty until
-- then and never emptied while its session runs. Every 0.1 s the bell after the
-- last write handled is played and asked 20 ms later (the short bell plays
-- within 2 ms); a ring takes the next slot, which reads every newer write.
-- The game opens a sound file in the background, and an empty bell reads as
-- playing until its open has failed: within a frame at most moments, for a few
-- frames at a busy one; such a ring finds nothing newer (receive) and spends a
-- slot. So the next bell waits for the next 0.1 s like any other: asked at
-- once, the same empty bell read as playing again, up to nine slots in a second
-- at a quest giver's (2026-11-14).
-- Asked every frame, the game holds its sound files open; at 0.1 s it does
-- not. While the heartbeat is stale (Status.lua), which is what
-- held files look like, it asks every 0.5 s. Polled from
-- OnUpdate, which WoW keeps calling whatever happened the frame before, rather
-- than a C_Timer ticker, which a callback error may cancel for good.
local EVERY, SLOW, ASK = 0.1, 0.5, 0.02
local set -- this session's set, from ADDON_LOADED
local every = EVERY
local clock, handle, willPlay, playedAt = 0, nil, nil, 0
local function bellPath(n)
	return SIGNALS .. ("g%d-%03d.wav"):format(set, n)
end
local function check(elapsed)
	clock = clock + elapsed
	if handle then
		if clock < ASK then return end
		local playing = C_Sound.IsPlaying(handle)
		StopSound(handle)
		local bell = ("will=%s handle=%s asked=%.3f frame=%.3f up=%.1f"):format(tostring(willPlay), tostring(handle),
			GetTime() - playedAt, elapsed, GetTime() - enteredAt)
		handle = nil
		if playing then
			channel.taken = channel.taken + 1
			safely("a message from the companion", receive, bell)
		end
	end
	if clock < every then return end
	clock = 0
	-- every slot or every bell spent: nothing more can arrive until a reload
	if nextSlot > slotCount or due > BELLS then return end
	channel.plays = channel.plays + 1
	willPlay, handle = PlaySoundFile(bellPath(due), "Master")
	playedAt = GetTime()
end
local UNHEARD = "companion not heard from"
local function heartbeat(fresh)
	heard = fresh and true or false
	show()
	local was = every
	every = fresh and EVERY or SLOW
	if not fresh and was ~= SLOW then channel.slowed = channel.slowed + 1 end
end

local pollFrame = CreateFrame("Frame")

-- /wc: subcommands registered by Link and the Agent
local slash = {}
SLASH_WOWCOMPANION1 = "/wc"
SlashCmdList.WOWCOMPANION = function(command)
	local word, rest = command:match("^(%S*)%s*(.-)$")
	local fn = slash[word]
	if fn then return fn(rest, command) end
	local words = {}
	for w in pairs(slash) do if w ~= "" then words[#words + 1] = "/wc " .. w end end
	table.sort(words)
	say(table.concat(words, ", "))
end
-- /wc mousepreview: our windows worked as with the mouse while the controller stays on, and again
-- to end it (WC.MousePreview, Engine.lua: its side effects there). A slash command, never a key
-- (the player's terms: no new binding); a fight ends it, a reload too.
slash.mousepreview = function()
	local on = not WC.mousePreview
	if not WC.MousePreview(on) then return say("mouse preview starts out of a fight") end
	if not on then return say("mouse preview off") end
	if C_InputInterfaceStyle.GetCurrentStyle() == Enum.InputDeviceInterfaceType.Mkb then
		return say("mouse preview on (the game is in mouse mode already); /wc mousepreview again ends it")
	end
	say("mouse preview on: the windows as with the mouse; /wc mousepreview again, or a fight, ends it")
end
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
-- fires on /reload as well as logout, just before SavedVariables is written
frame:RegisterEvent("PLAYER_LOGOUT")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" and ... == "WowCompanion_Link" then
		local db = WowCompanionLinkDB
		-- loads of this save, counted here only: 1 after a higher count means the
		-- save was lost and the addon loaded empty (read by src/backups.rs)
		db.loads = (db.loads or 0) + 1
		set = db.loads % 3
	elseif event == "PLAYER_ENTERING_WORLD" then
		-- the first only, after every addon's PLAYER_LOGIN (the Agent's window is
		-- built and refilled by then): this load named (shown to the PC, which
		-- stamps the inbox for it); the inbox (the mailbox's Mail.lua,
		-- src/inbox.rs): its held state, then its lines (every one the game has not
		-- saved yet) applied as a write's; then the bells, polled until the session
		-- ends, past the ones already rung while the inbox is not stamped for this load
		local mail = ourMail(WowCompanion_Mail) and WowCompanion_Mail
		if not WowCompanionLinkDB.mailOwner then
			WowCompanionLinkDB.mailOwner = UnitGUID("player")
			say("Use /reload once to save this account before receiving companion messages.")
		end
		if type(mail) == "table" and type(mail.session) == "number" and mail.session >= 1
			and mail.session % 1 == 0 and type(mail.bell) == "number" and mail.bell % 1 == 0
			and mail.bell >= 0 and mail.bell <= BELLS and stream then
			local repeated = mail.session == WowCompanionLinkDB.loads
			floor = repeated and mail.bell or 0
			stream.Bootstrap(repeated, mail.stream)
		end
		WowCompanion_Mail = nil
		name = math.floor(GetTime() * 1000) % 68719476736
		token = ("%.0f"):format(name)
		if ourMail(mail) and mail.session == WowCompanionLinkDB.loads then quiet = tonumber(mail.bell) or 0 end
		reckon()
		if type(mail) == "table" then
			hold(mail.state, "state")
			for _, line in ipairs(type(mail.lines) == "table" and mail.lines or {}) do
				if type(line) == "table" then dispatch(line, "mailbox") end
			end
			WC.Send("MAILBOX_JOBS", mail.jobs)
		end
		for index = 1, C_AddOns.GetNumAddOns() do
			local name = C_AddOns.GetAddOnInfo(index)
			if name and name:find("^" .. SLOTS_PREFIX .. "_S%d+$") then slotCount = slotCount + 1 end
		end
		show()
		-- a load's slots are all fresh; a crashed load before it may have spent
		-- every bell, and then nothing can arrive until a reload
		if due > BELLS then askReload() end
		enteredAt = GetTime()
		pollFrame:SetScript("OnUpdate", function(_, elapsed)
			local slot = nextSlot
			WC.Perf.Call("Link bells", safely, "slot bells", check, elapsed)
			if floor and stream then
				local used, streamUsed = WC.Perf.Used("Link stream")
				stream.Tick(elapsed, nextSlot ~= slot, debugprofilestop() + math.min(5-streamUsed, 8-used))
			end
		end)
		frame:UnregisterEvent("PLAYER_ENTERING_WORLD")
	elseif event == "PLAYER_LOGOUT" then
		-- this load's name never outlives it on screen: a reload's last frame
		-- would name it to the PC after the next session began
		if strip then strip.Name(nil) end
		WowCompanionLinkDB.channel = channel
		WowCompanionLinkDB.actionReceipts = actions
	end
end)

WC.Link = {
	PreviewOwner = previewOwner,
	-- Status.lua: the heartbeat went stale (false) or fresh again (true)
	Heartbeat = heartbeat,
	UNHEARD = UNHEARD,
	Unheard = function() return not heard and UNHEARD or nil end,
	Loads = function() return WowCompanionLinkDB and WowCompanionLinkDB.loads or 0 end,
	OnStatus = function(fn) onStatus = fn end,
	SetStrip = function(api) strip = api show() end,
	StripSend = function(text, seconds) return strip and strip.Send(text, seconds) end,
	StripReceipt = function(inbox) if strip then return strip.Receipt(inbox) end end,
	SetStream = function(api) stream = api end,
	MailOwner = function() return WowCompanionLinkDB.mailOwner end,
	-- this load's name, as the PC reads it off the corner (src/inbox.rs `send_with`)
	Token = function() return token end,
	HELD = HELD,
	Handle = function(kind, fn) handlers[kind] = fn end,
	Run = function(step)
		local handler = handlers[step.kind or ""]
		if not handler or step.kind == "batch" then return false, "unknown kind" end
		return pcall(handler, step)
	end,
	Current = function() return current end,
	-- run fn(...) as part of the conversation `slot`, as a message of it would be
	As = function(slot, fn, ...)
		local was = current
		current = slot
		local ok, err = pcall(fn, ...)
		current = was
		if not ok then error(err, 0) end
	end,
	Slash = function(word, fn) slash[word] = fn end,
	say = say,
	Slots = function() return nextSlot - 1, slotCount end,
	Audit = audit,
	-- the talk button as WoW binds it ("PADSOCIAL", "CTRL-P"), for prompts that
	-- name it, or nil while the companion has reported none
	TalkKey = function()
		local talk = type(lastStatus.settings) == "table" and lastStatus.settings.talk
		return talk and binding(talk) or nil
	end,
	Binding = binding,
	Settings = function() return type(lastStatus.settings) == "table" and lastStatus.settings or nil end,
	Status = function() return lastStatus end,
	-- false while the companion has no microphone (handlers.status)
	Mic = function() return mic end,
}
