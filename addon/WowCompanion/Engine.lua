-- WowCompanion (Core): the shared code every WoW Companion addon depends on
-- (## Dependencies: WowCompanion). Nothing here needs the PC. Files share
-- nothing local: they talk through globals (WC, WowCompanion_*).
-- Also here: WC.Mouse(), the one input-mode truth (below; off, our windows are clicked: no
-- pad glyphs or legends, no pad key turned into a button; a tool page is ToolMouse.lua's one
-- contract (a thing is selected, a place is a door, verbs are named buttons); a row under the
-- pointer lights faintly (WC.Style.RowHover), a right click opens the menu of what it is on, the
-- Chat tab has a request box, the chat wheel aims at the pointer; the talk and chord buttons work in either mode); capabilities (other addons'
-- features behind fixed interfaces, Providers/); WC.Saved, each addon's saved table, and its
-- guard that keeps every save file of ours loadable (below; python -I tools/guard.py tools/test_saveguard.py).
-- Saved: WowCompanionDB (Core's own: problems, perf spikes, the load list, capabilities); WowCompanionAimDB (this character's guidance).

---------------------------------------------------------------------------
-- WC, the engine modules hang off (the shape of the
-- big UI packs: one table, a module registry with a lifecycle, a message bus,
-- per-module settings). Agent modules in player/modules/*.lua register here:
--
--   local M = WC.Module("Name", { after = { "Other" }, combat = "wait" })
--   function M:Enable() ... end      -- build frames, listen; runs at login and on replace
--   function M:Disable() ... end     -- optional: undo what Enable did
--   M:On("BAGS_CHANGED", fn)         -- bus message; dropped on Disable
--   M:Event("BAG_UPDATE_DELAYED", fn)-- game event via one shared frame; dropped on Disable
--   M.db = WC.Settings("Name", { defaults })   -- the module's own saved table, defaults filled
--                                    (WowCompanion_Agent's ModuleSaves.lua: modules run there)
--   WC.Send("MSG", ...)              -- to every listener, each under pcall
--   WC.AfterCombat(fn[, held])       -- now, or once held() is false (InCombatLockdown by default):
--                                    the one queue a fight holds back
--   WC.Safely(label, fn, ...)        -- caught, a failure to the game's error handler once
--   WC.MarkFocusable(f), WC.MarkIgnored(f), WC.HoldCursor(f), WC.MarkTextScroll(s),
--   WC.ShowPanel(f), WC.HidePanel(f), WC.PanelShown(f), WC.FrameHidden(f), WC.OutOfCycle(f), WC.PopupShown(f), WC.IsFocused(f): the
--   controller's focus API, safe in a fight
--
-- Re-registering a name (a module step replacing its code) disables the old
-- one first, so its listeners and events go away instead of doubling up.
-- Frames it made stay (frames cannot be destroyed): Enable reuses them by name.
--
-- A file of ours runs a second time when a developer's change to it is run in the running game
-- (wow-companion dev-load: Link.lua's dev_load). So what a file builds at load that must outlive
-- that run (a registry, a frame listening for events, a hook, state a load event or another file's
-- call fills) is kept, never made anew: in the file's published table, or in WC.Kept(name), the
-- same table at every run of the file, as `K.bus = K.bus or CreateFrame("Frame")`; a frame kept
-- gets its scripts again from the new code, a hook kept calls the newest function. A file that
-- only defines functions and values needs none of it. `python -I tools/guard.py tools/load_all.py --again` runs
-- every file a second time and fails on one that leaves the session otherwise than it was.
-- (WC.Kept is Startup.lua's, the first file of ours to load.)
---------------------------------------------------------------------------
WC = WC or {}
-- gate >>> (tools/luagame.py loads this block for the tests)
-- Whose call it is: the player's press, or agent code. Every act of the player's (what spends, sends,
-- pays a COD, deletes or returns a mail, posts, bids, buys, cancels, scans) and every query of the house
-- passes one of two questions at the bottom, in the code that would do it, once, whatever table or
-- name it was reached through (a list of names refused to agent code, kept beside an open namespace,
-- was added to three times and still left the pages' own tables: the refusal belongs where the act is).
--   WC.AgentCode() -> agent code is running: inside a run of it or a callback the sandbox wrapped
--     (WC.AsAgent, the dynamic extent: a tail call or a pcall does not leave it), or a chunk of it is on
--     the stack (every chunk of agent code is compiled under WC.AGENT_CHUNK, which the stack names:
--     "[=code]:6: in function", measured 2026-12-06). A query of the house asks this and refuses.
--   WC.Press(what, fn, ...) runs fn as the player's press: the entry of every press (a tool page's secure
--     buttons' macro, the WCAH... presses a macro names). Refused, an error saying so, when agent code
--     is running, or when what called the entry is the game's C code or a tail call (a press handed
--     straight to a timer, a script or a hook, or tail-called out of a callback: its caller is no macro's
--     chunk and no code of ours). WC.Pressing() -> inside one: an act asks this and does nothing outside.
-- A press is the player's only outside agent code: inside one, WC.Pressing() is false while agent code
-- runs (a module's listener on the bus a press tells), and no press opens within it.
-- The gate is this block's locals: nothing here looks itself up through WC, every file that asks takes
-- the function at its load (local pressing = WC.Pressing), and the sandbox refuses agent code's write
-- of a name the gate holds (WC.Sealed), so a module that sets WC.Pressing changes nothing.
-- A stack that cannot be read (secret, in a fight or a restriction of the game's) reads as agent code:
-- a press or a query then is refused, never let through.
-- What this cannot see is in Sandbox.lua's header (a guard against a mistake, not an adversary).
-- Made once a session: the file run again keeps the gate every file took at its load (two gates
-- would count agent code apart), so a change to this block shows only after a reload.
if not WC.AGENT_CHUNK then
	local CHUNK = "=agent "
	local agent, pressing = 0, 0
	local function leave(counter, ok, ...)
		if counter == "agent" then agent = agent - 1 else pressing = pressing - 1 end
		if not ok then error((...), 0) end
		return ...
	end
	-- fn run as agent code (the sandbox's: a chunk's run, each callback it wraps)
	local function asAgent(fn, ...)
		agent = agent + 1
		return leave("agent", pcall(fn, ...))
	end
	local function agentCode()
		if agent > 0 then return true end
		local stack = debugstack(2, 100, 100)
		if type(stack) ~= "string" or (issecretvalue and issecretvalue(stack)) then return true end
		return stack:find("[" .. CHUNK, 1, true) ~= nil
	end
	local function press(what, fn, ...)
		if agentCode() then error(("%s is the player's press: offer it as a panel action, never call it"):format(what), 0) end
		if pressing == 0 then
			-- what called the entry (this function's caller's caller): a macro's chunk or code of ours
			local caller = debugstack(3, 1, 0)
			if type(caller) ~= "string" or (issecretvalue and issecretvalue(caller))
				or caller:find("^%[C%]") or caller:find("^%[tail call%]") or caller == "" then
				error(("%s is the player's press: it is not called from a timer, a script or a hook"):format(what), 0)
			end
		end
		pressing = pressing + 1
		return leave("press", pcall(fn, ...))
	end
	local gate = { AGENT_CHUNK = CHUNK, AsAgent = asAgent, AgentCode = agentCode, Press = press,
		Pressing = function() return pressing > 0 and not agentCode() end }
	-- name is the gate's: never replaced
	function gate.Sealed(name) return gate[name] ~= nil end
	for name, value in pairs(gate) do WC[name] = value end
end
-- <<< gate
do
	-- every registry and frame of this block, kept across the file's second run (above)
	local E = WC.Kept("Engine")
	local function kept(key)
		E[key] = E[key] or {}
		return E[key]
	end
	local mods, order = kept("mods"), kept("order")
	local listeners = kept("listeners") -- message -> { [owner] = fn }
	local events = kept("events")       -- event -> { [owner] = fn }
	local labels = kept("labels")       -- event or message -> { [owner] = "Module EVENT" }, for WC.Perf
	local atLogin = kept("atLogin")
	-- The one queue of calls a fight holds back, in the order queued, each with
	-- what holds it (held() true: wait). Asked again as the fight ends and a
	-- frame after any restriction of the game's changes (one reads as off during
	-- its own event's dispatch).
	local waiting = kept("waiting") -- { fn, held }
	local function wake()
		local queued = {}
		for i, w in ipairs(waiting) do queued[i] = w end
		for i = #waiting, 1, -1 do waiting[i] = nil end
		for _, w in ipairs(queued) do
			if w.held() then
				waiting[#waiting + 1] = w
			else
				local ok, err = pcall(w.fn)
				if not ok then geterrorhandler()(err) end
			end
		end
	end
	local bus = E.bus or CreateFrame("Frame")
	E.bus = bus
	E.inCombat = InCombatLockdown() and true or false
	E.keyLayers = E.keyLayers or {}
	local function setCombat(on, runWake)
		on = on and true or false
		if E.inCombat == on then
			if runWake then wake() end
			return
		end
		E.inCombat = on
		if on then
			for k in pairs(E.keyLayers) do E.keyLayers[k] = nil end
			if E.keyOwner and not InCombatLockdown() then ClearOverrideBindings(E.keyOwner) end
		elseif runWake then
			wake()
		end
		if WC.Send then WC.Send("COMBAT_CHANGED", on) end
	end
	bus:RegisterEvent("PLAYER_LOGIN")
	bus:RegisterEvent("PLAYER_REGEN_DISABLED")
	bus:RegisterEvent("PLAYER_REGEN_ENABLED")
	pcall(bus.RegisterEvent, bus, "ADDON_RESTRICTION_STATE_CHANGED")
	bus:SetScript("OnEvent", function(_, event, ...)
		if event == "PLAYER_LOGIN" then WC.StartSecureModules() end
		if event == "PLAYER_REGEN_DISABLED" then setCombat(true) end
		if event == "PLAYER_REGEN_ENABLED" then setCombat(false, true) end
		if event == "ADDON_RESTRICTION_STATE_CHANGED" then
			local kind, state = ...
			local types, states = Enum.AddOnRestrictionType, Enum.AddOnRestrictionState
			if types and states and kind == types.Combat then
				if state == states.Activating then setCombat(true)
				elseif state == states.Inactive and not InCombatLockdown() then setCombat(false) end
			end
			C_Timer.After(0, wake)
		end
		for owner, fn in pairs(events[event] or {}) do
			local ok, err = WC.Perf.Call(labels[event][owner], fn, event, ...)
			if not ok then geterrorhandler()(("%s %s: %s"):format(tostring(owner.name or owner), event, tostring(err))) end
		end
	end)

	-- First-class combat state: flips true at ADDON_RESTRICTION_STATE_CHANGED (Combat, Activating),
	-- while lockdown is not yet enforced so tabs/bindings/drags can leave cleanly, and false when
	-- combat ends. Also honours InCombatLockdown() directly if already in a fight at load.
	function WC.InCombat()
		return E.inCombat == true or InCombatLockdown() == true
	end
	-- First-class combat availability check for any row, action, or menu entry: "Fight" or nil.
	function WC.CombatOff(it)
		if not (it and WC.InCombat()) then return nil end
		if it.noCombat or it.secure or it.macro then return "Fight" end
		local press = it.press
		if press and (press.noCombat or press.secure or press.macro) then return "Fight" end
		local go = it.go
		if go and go.noCombat then return "Fight" end
		return nil
	end
	-- Shared menu opener (registered by WowCompanion_Agent/ConvMenu.lua) so mouse menus can fall
	-- back to our non-protected drawer in combat without Core depending on Agent.
	function WC.SetMenu(fn) E.menu = fn end
	function WC.ShowMenu(list, owner)
		if E.menu then return E.menu(list, owner) end
	end

	-- What keeps code that is not the player's press from running now: a fight, or a restriction of
	-- the game's, which outlasts the fight with secret values (five reads failed so out of combat
	-- lockdown, 2026-11-22; Chat's restricts only addon messages). -> why, or nil. Agent code waits
	-- on it (Sandbox.lua), and a developer's files run again refuse on it (Link.lua's dev_load).
	function WC.Held()
		if InCombatLockdown() then return "the player is in a fight" end
		local active, types = C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive, Enum.AddOnRestrictionType
		if active and types then
			for name, value in pairs(types) do
				if name ~= "Chat" and active(value) then return "the game's " .. name .. " restriction is on" end
			end
		end
	end

	-- fn now, or once held() is false: InCombatLockdown, what refuses protected
	-- calls, unless another rule is given (WC.Held: agent code's, Sandbox.lua)
	function WC.AfterCombat(fn, held)
		held = held or InCombatLockdown
		if held() then waiting[#waiting + 1] = { fn = fn, held = held } else fn() end
	end

	-- Single protected owner for all Companion out-of-combat override bindings (Rows, WindowKeys,
	-- Jobs, ConvMenu). Layered so modules never clobber each other and one secure ClearBindings()
	-- on fight entry or window close releases every ordinary override even if PLAYER_REGEN_DISABLED
	-- arrives already locked.
	local KEY_ORDER = { "rows", "window", "jobs", "menu" }
	local function ensureKeyOwner()
		if E.keyOwner then return E.keyOwner end
		if InCombatLockdown() then return nil end
		local ok, owner = pcall(CreateFrame, "Frame", "WCOverrideKeys", UIParent, "SecureHandlerStateTemplate")
		if ok and owner then
			owner:SetAttribute("_onstate-fight", [[
				if newstate == "combat" then self:ClearBindings() end
			]])
			RegisterStateDriver(owner, "fight", "[combat] combat; free")
			E.keyOwner = owner
			return owner
		end
	end
	WC.AfterCombat(ensureKeyOwner)
	local function applyKeys()
		local owner = ensureKeyOwner()
		if not owner or InCombatLockdown() then return end
		ClearOverrideBindings(owner)
		if WC.InCombat() then return end
		local merged = {}
		for _, name in ipairs(KEY_ORDER) do
			local map = E.keyLayers[name]
			if map then
				for k, target in pairs(map) do merged[k] = target end
			end
		end
		for k, target in pairs(merged) do
			SetOverrideBindingClick(owner, true, k, target)
		end
	end
	function WC.KeyOwner() return ensureKeyOwner() end
	function WC.Keys(layer, map)
		E.keyLayers[layer] = map
		applyKeys()
	end

	-- fn(...) caught, so the caller goes on; a failure goes to the game's error
	-- handler (Logs\General.log, which the PC reads for the agents), once per
	-- label and error, so a per-frame caller does not flood it. Whether it ran.
	local reported = kept("reported")
	function WC.Safely(label, fn, ...)
		local ok, err = pcall(fn, ...)
		if not ok then
			local text = ("%s: %s"):format(label, tostring(err))
			if not reported[text] then
				reported[text] = true
				geterrorhandler()(text)
			end
		end
		return ok
	end

	-- The controller or the keyboard and mouse: WoW's own interface style, the one its
	-- bars follow (Options > Controls > Enable Controller sets it; GamePadEnable stays 1
	-- when it is unticked, measured 2026-12-01), read and never set. Mkb, our windows are
	-- worked with the mouse: a button to click where the controller has a key and its
	-- glyph. INPUT_MODE(mouse) goes out on a change.
	function WC.Mouse()
		return WC.mousePreview == true or C_InputInterfaceStyle.GetCurrentStyle() == Enum.InputDeviceInterfaceType.Mkb
	end
	-- A shift-click on a thing's row (Blizzard's CHATLINK modifier) puts its link in the chat box the
	-- player has open, as Blizzard's item buttons do; with none open, nothing (our code never opens
	-- the box). link: a hyperlink, or "item:<id>", "spell:<id>", "quest:<id>". -> whether it went in
	function WC.ChatLink(link)
		if not (link and IsModifiedClick("CHATLINK")) then return false end
		local box = ChatFrameUtil and ChatFrameUtil.GetActiveWindow()
		if not (box and box:HasFocus() and box:IsVisible()) then return false end
		-- an item string of any form (a version's bonus IDs too) is the game's to link
		local kind, id = link:match("^(%a+):(%d+)")
		id = tonumber(id)
		if kind == "item" then link = select(2, C_Item.GetItemInfo(link))
		elseif kind == "spell" then link = C_Spell.GetSpellLink(id)
		elseif kind == "quest" then link = GetQuestLink(id) end
		if not (link and link:find("|H")) then return false end
		box:Insert(link)
		return true
	end
	-- WC.Pointed(frames) -> the one of frames (a table's values) the pointer is on, with the mouse:
	-- the topmost frame taking the mouse there, or one it is inside; a frame clipped away by its
	-- scroll or under another frame is not
	function WC.Pointed(frames)
		local f = WC.Mouse() and GetMouseFoci()[1]
		while f do
			for _, fr in pairs(frames) do if fr == f then return f end end
			f = f:GetParent()
		end
	end
	local mode = E.mode or CreateFrame("Frame")
	E.mode = mode
	mode:RegisterEvent("INPUT_DEVICE_INTERFACE_TRANSITION")
	-- A look at mouse mode with the controller on (the player, 2026-12-08: they want to see mouse
	-- mode in game, not offline drawings): WC.mousePreview, which WC.Mouse() honours, turned on and
	-- off by /wc mousepreview (WowCompanion_Link). No key, never saved (a reload ends it), turned on
	-- only out of a fight, and ended as one begins. The game's interface style is never set: the
	-- controller's own pointer and focus stay Blizzard's. Known side effects while it is on: the Ask
	-- box takes the keyboard on the Chat tab (Window.lua focusAsk), the pad glyphs go and the
	-- controller's cursor lights no row (the mouse's selection does). The keyboard is let go as it
	-- ends (its INPUT_MODE handler, and PLAYER_REGEN_DISABLED's in a fight).
	-- WC.MousePreview(on) -> whether it is now as asked
	function WC.MousePreview(on)
		on = on and true or nil
		if on and InCombatLockdown() then return false end
		if WC.mousePreview == on then return true end
		local was = WC.Mouse()
		WC.mousePreview = on
		if WC.Mouse() ~= was then WC.Send("INPUT_MODE", WC.Mouse()) end
		return true
	end
	mode:RegisterEvent("PLAYER_REGEN_DISABLED")
	mode:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then
			if WC.mousePreview then
				WC.MousePreview(false)
				if WC.Say then WC.Say("Companion: mouse preview off (a fight began)") end
			end
			return
		end
		WC.Send("INPUT_MODE", WC.Mouse())
	end)

	-- The controller's focus API, for the whole addon. SmartNavigation's
	-- SecureHelper wraps these: called by addon code in a fight they do nothing
	-- and show "Interface action failed", which pcall does not stop.
	-- So nothing outside this block calls them: each helper runs
	-- its call now out of combat, and in a fight keeps the latest call per frame
	-- and makes it when the fight ends (WC.AfterCombat's queue). tools/luarules.py
	-- holds the rest of the addon to that.
	local owed = kept("owed") -- key -> fn, the latest deferred call for that frame and kind
	-- An owed call waits out the lockdown and the game's Combat restriction,
	-- which is what SecureHelper refuses it on. It is owed whatever the moment
	-- reads: as a fight begins, neither reads as on yet.
	local combat = Enum.AddOnRestrictionType and Enum.AddOnRestrictionType.Combat
	local function fight()
		return InCombatLockdown() or combat and C_RestrictedActions.IsAddOnRestrictionActive(combat)
	end
	local function owe(k, fn)
		if not owed[k] then
			waiting[#waiting + 1] = { held = fight, fn = function()
				local f = owed[k]
				owed[k] = nil
				if f then f() end
			end }
		end
		owed[k] = fn
	end
	local function later(k, fn)
		if fight() then return owe(k, fn) end
		owed[k] = nil
		local ok, err = pcall(fn)
		if not ok then geterrorhandler()(err) end
	end
	local function key(kind, frame) return kind .. tostring(frame) end
	local function manager()
		local m = GamepadMode and GamepadMode.FrameControlsManager
		if m and InputUtil and InputUtil.IsGamepadUIEnabled() then return m end
	end

	-- the controller's cursor, on frame, sits at x past the left edge of to (frame itself when nil), not
	-- frame's centre (Blizzard's settings rows: SettingsListElementMixin:SetSmartNavCursorAnchor)
	function WC.SetCursorAnchor(frame, x, to)
		if not (frame and SmartNavigation_SetCustomCursorAnchorPointForFrame and CreateAnchor) then return end
		later(key("anchor", frame), function()
			SmartNavigation_SetCustomCursorAnchorPointForFrame(frame, CreateAnchor("RIGHT", to or frame, "LEFT", x))
		end)
	end
	-- an atlas's info, nil when this build lacks it
	function WC.HasAtlas(name) return C_Texture.GetAtlasInfo(name) end
	-- the controller's cursor may land on frame
	function WC.MarkFocusable(frame)
		if not (frame and SmartNavigation_MarkFrameFocusable) then return end
		later(key("focusable", frame), function() SmartNavigation_MarkFrameFocusable(frame) end)
	end
	-- The cursor re-reads the window holding parent; refused in a fight, so it
	-- then waits for the fight's end.
	function WC.RereadCursor(parent)
		later(key("reread", parent), function() SmartNavigation:UpdateParent(parent) end)
	end
	-- Every frame made after its window was built. CreateFrame given a parent
	-- runs SmartNavigation's hook on it, which re-reads the window holding that
	-- parent (7 ms a row, measured 2026-11-23); in a fight that re-read is
	-- refused, "Interface action failed" for each frame (a reply drawn in the
	-- Companion window mid-fight, nine at a time, 2026-12-01). So the frame is
	-- made with no parent, which runs nothing of Blizzard's, and parented after;
	-- the re-read is WC.RereadCursor's, which waits out a fight. quiet: no
	-- re-read (nothing in it for the cursor, or its maker re-reads once for a
	-- batch). name and template as CreateFrame's.
	function WC.ChildFrame(kind, parent, quiet, name, template)
		local frame = CreateFrame(kind, name, nil, template)
		frame:SetParent(parent)
		frame:SetFrameLevel(parent:GetFrameLevel() + 1)
		if not quiet then WC.RereadCursor(parent) end
		return frame
	end
	-- the controller's cursor, on frame, never leaves it by the d-pad: a page that is one stop
	-- and walks its own cursor (the Compendium) holds Blizzard's there, so a d-pad press its
	-- bindings missed (the binding stack taking them back a moment) moves nothing, never up
	-- onto the window's tabs (2026-12-04). Blizzard's own "ignore this direction" override
	-- (SmartNavigation_AddIgnoreInputNavigationOverride), set out of a fight like the marks.
	function WC.HoldCursor(frame)
		if not (frame and SmartNavigation_AddIgnoreInputNavigationOverride and SMART_NAV_INPUT_DIRECTION) then return end
		later(key("hold", frame), function()
			for _, direction in pairs(SMART_NAV_INPUT_DIRECTION) do
				SmartNavigation_AddIgnoreInputNavigationOverride(frame, direction)
			end
		end)
	end
	-- the controller's cursor skips frame (and its children)
	function WC.MarkIgnored(frame)
		if not (frame and SmartNavigation_MarkFrameIgnored) then return end
		later(key("ignored", frame), function() SmartNavigation_MarkFrameIgnored(frame) end)
	end
	-- a scroll frame of text: scrolling it keeps the cursor where it was
	-- (Blizzard's flag for "message text", MaintainPreviousButtonOnScroll)
	function WC.MarkTextScroll(scroll)
		if not (scroll and SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll) then return end
		later(key("text", scroll), function() SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll(scroll) end)
	end
	-- the cursor moves to button in frame, now focused (Blizzard's wrapped calls);
	-- the target is cleared so a later focus returns to where the cursor last was
	function WC.AimCursor(frame, button)
		later(key("aim", frame), function()
			SmartNavigation:UpdateParent(frame)
			SmartNavigation:SetTargetButtonForFrame(frame, button)
			SmartNavigation:SetTargetButtonForFrame(frame, nil)
		end)
	end
	-- Whether SmartNavigation's current button lives inside ancestor (never hide an ancestor
	-- while it holds the live cursor; wait for AimCursor to transfer after combat restriction lifts).
	function WC.HoldsCursor(ancestor)
		if not (ancestor and SmartNavigation) then return false end
		local cur = SmartNavigation.GetCurrentButton and SmartNavigation:GetCurrentButton() or SmartNavigation.currentButton
		while cur do
			if cur == ancestor then return true end
			cur = cur.GetParent and cur:GetParent() or nil
		end
		return false
	end
	function WC.AfterCursor(fn) return WC.AfterCombat(fn, fight) end

	-- Our windows in a fight. SmartNavigation hooks the hide of every window it
	-- has focused, and that hook is one of the wrapped calls: a window of ours
	-- hidden in a fight said "Interface action failed" and left the pad on it,
	-- the bars dead, until the fight ended (2026-11-14). So as a fight begins,
	-- every window WC.ShowPanel opened leaves the controller's focus cycle and
	-- stays to be read; one closed in a fight is stowed off screen, not hidden,
	-- until the fight ends. The moment a fight begins is
	-- ADDON_RESTRICTION_STATE_CHANGED (Combat, Activating), during whose dispatch
	-- the restriction is not yet enforced, so the manager still takes the call.
	-- A window that had the controller then gets it back when the fight ends; one
	-- only open stays out of the cycle until it is opened again, since rejoining
	-- takes the controller (FrameShown) and only Blizzard's code may call that in
	-- a fight. A window that takes the pad in a fight by its own secure means (the
	-- bags) says instead whether it holds it as the fight ends. A protected window
	-- (the Companion window) keeps the controller in a fight: shown and hidden then
	-- by secure code of its own, so these leave it alone.
	local panels = kept("panels") -- every window WC.ShowPanel opened -> true, or its holds()
	local stowed = kept("stowed") -- frame -> its points and clamping, while stowed
	local function unstow(frame)
		local was = stowed[frame]
		if not was then return end
		stowed[frame] = nil
		frame:ClearAllPoints()
		for _, point in ipairs(was.points) do frame:SetPoint(unpack(point)) end
		frame:SetClampedToScreen(was.clamped)
	end
	-- the window back in the controller's focus cycle, if it is open
	local function rejoin(frame)
		return function()
			local holds = panels[frame]
			if frame:IsShown() and not stowed[frame] and (holds == true or holds()) then
				frame:Hide()
				ShowUIPanel(frame)
			end
		end
	end
	local fight = E.fight or CreateFrame("Frame")
	E.fight = fight
	if Enum.AddOnRestrictionType and Enum.AddOnRestrictionState
		and pcall(fight.RegisterEvent, fight, "ADDON_RESTRICTION_STATE_CHANGED") then
		fight:SetScript("OnEvent", function(_, _, kind, state)
			if kind ~= Enum.AddOnRestrictionType.Combat or state ~= Enum.AddOnRestrictionState.Activating then return end
			local m = manager()
			if not m then return end
			for frame in pairs(panels) do
				if frame:IsShown() and not stowed[frame] and not frame:IsProtected() then
					local held = m.isUIFocused and m.focusedFrame == frame
					pcall(m.FrameHidden, m, frame)
					if held or panels[frame] ~= true then owe(key("panel", frame), rejoin(frame)) end
				end
			end
		end)
	end
	-- Show a window of ours as a UI panel, so the controller's focus cycle
	-- reaches it. In a fight it is shown plainly (or brought back, if it was
	-- closed in this fight) and joins the cycle when the fight ends; with
	-- holds, only if holds() then. A protected window is left to its own
	-- secure code in a fight.
	function WC.ShowPanel(frame, holds)
		panels[frame] = holds or true
		if InCombatLockdown() and frame:IsProtected() then return end
		unstow(frame)
		owed[key("panel", frame)] = nil
		local name = frame:GetName()
		local panel = name and UIPanelWindows and UIPanelWindows[name]
		if panel and not InCombatLockdown() then
			ShowUIPanel(frame)
		end
		if not frame:IsShown() then frame:Show() end
		if panel and InCombatLockdown() then owe(key("panel", frame), rejoin(frame)) end
	end
	-- Close a window WC.ShowPanel opened: hidden, or in a fight stowed off
	-- screen and hidden when the fight ends.
	function WC.HidePanel(frame)
		if not InCombatLockdown() then
			owed[key("panel", frame)] = nil
			unstow(frame)
			return frame:Hide()
		end
		if not frame:IsShown() or stowed[frame] or frame:IsProtected() then return end
		local points = {}
		for i = 1, frame:GetNumPoints() do points[i] = { frame:GetPoint(i) } end
		stowed[frame] = { points = points, clamped = frame:IsClampedToScreen() }
		frame:SetClampedToScreen(false)
		frame:ClearAllPoints()
		frame:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", -64, -64)
		owe(key("panel", frame), function()
			unstow(frame)
			frame:Hide()
		end)
	end
	-- whether a window WC.ShowPanel opened is open: shown, and not stowed
	function WC.PanelShown(frame)
		return frame:IsShown() and not stowed[frame]
	end
	-- Tell the controller's manager a window of ours closed; in a fight, when
	-- the fight ends, if it is still hidden.
	function WC.FrameHidden(frame)
		local m = manager()
		if not m then return end
		later(key("hidden", frame), function()
			if not frame:IsShown() then m:FrameHidden(frame) end
		end)
	end
	-- Take a Blizzard window that stays shown out of the controller's cycle (the auction house's
	-- frame or the mailbox's, unseen while ours stands in for it: WowCompanion_Bags' StandIn.lua): the manager's
	-- own FrameHidden, which acts on a shown frame too (measured 2026-12-05: the cycle then went
	-- between ours and the bags alone). Their next show puts it back, so it is asked at each one;
	-- in a fight, when the fight ends, if it is still shown.
	function WC.OutOfCycle(frame)
		local m = manager()
		if not m then return end
		later(key("out", frame), function()
			if frame:IsShown() then m:FrameHidden(frame) end
		end)
	end
	-- Give a shown popup the controller's focus, as Blizzard's role poll does;
	-- in a fight, when the fight ends, if it is still shown.
	function WC.PopupShown(frame)
		local m = manager()
		if not m then return end
		later(key("popup", frame), function()
			if frame:IsShown() then m:HandlePopupShown(frame) end
		end)
	end
	-- read only: whether the controller's focus is on frame now: frame is the focused window, or
	-- shown inside it (a tab's page: its parent is the window's well, never the window)
	function WC.IsFocused(frame)
		local m = manager()
		if not (m and m.isUIFocused) then return false end
		while frame do
			if not frame:IsShown() then return false end
			if frame == m.focusedFrame then return true end
			frame = frame:GetParent()
		end
		return false
	end
	-- The controller's focus onto a shown window: FrameShown, a manager call
	-- Blizzard wraps for insecure callers. Out of combat only, where it is refused.
	-- FrameShown returns at once for a window already in the cycle (FrameControlsManager.lua: an
	-- open window of ours asked to take the focus from the bags kept none, the player, 2026-12-05),
	-- so one that is there without the focus is taken out first, by the manager's own FrameHidden
	-- (wrapped too), and comes back in with it.
	function WC.ReturnFocus(frame)
		local m = manager()
		if not (m and frame and frame:IsShown()) or InCombatLockdown() or WC.IsFocused(frame) then return end
		pcall(m.FrameHidden, m, frame)
		pcall(m.FrameShown, m, frame, false, true)
	end

	function WC.Send(msg, ...)
		for owner, fn in pairs(listeners[msg] or {}) do
			local ok, err = WC.Perf.Call(labels[msg][owner], fn, ...)
			if not ok then geterrorhandler()(("%s on %s: %s"):format(tostring(owner.name or owner), msg, tostring(err))) end
		end
	end

	-- (kept: a module made before the file's second run takes the new methods)
	local proto = kept("proto")
	proto.__index = proto
	function proto:On(msg, fn)
		listeners[msg] = listeners[msg] or {}
		listeners[msg][self] = fn
		labels[msg] = labels[msg] or {}
		labels[msg][self] = tostring(self.name) .. " " .. msg
	end
	-- A module enables a frame after its file loads, after a login's or reload's PLAYER_LOGIN
	-- and first PLAYER_ENTERING_WORLD have fired; a module listening for them then is told
	-- once, on the next frame, as if it had heard them (the Prices tab waited for an event
	-- that had passed, 2026-12-02)
	local ARRIVED = { PLAYER_LOGIN = true, PLAYER_ENTERING_WORLD = true }
	function proto:Event(event, fn)
		if not events[event] then
			events[event] = {}
			if event ~= "PLAYER_REGEN_ENABLED" then pcall(bus.RegisterEvent, bus, event) end
		end
		events[event][self] = fn
		labels[event] = labels[event] or {}
		labels[event][self] = tostring(self.name) .. " " .. event
		if ARRIVED[event] and IsLoggedIn() then
			local owner = self
			C_Timer.After(0, function()
				if events[event][owner] ~= fn then return end
				local ok, err = WC.Perf.Call(labels[event][owner], fn, event)
				if not ok then geterrorhandler()(("%s %s: %s"):format(tostring(owner.name), event, tostring(err))) end
			end)
		end
	end
	function proto:Drop()
		for _, t in pairs(listeners) do t[self] = nil end
		for _, t in pairs(events) do t[self] = nil end
	end

	local function enable(m)
		if m.enabled then return end
		for _, dep in ipairs(m.after or {}) do
			local d = mods[dep]
			if d and not d.enabled then enable(d) end
		end
		local function go()
			if m.enabled or m.retired then return end
			m.enabled = true
			if m.Enable then
				local ok, err = pcall(m.Enable, m)
				if not ok then
					m.enabled = false
					m:Drop()
					geterrorhandler()(("module %s: %s"):format(m.name, tostring(err)))
				end
			end
		end
		-- a module that builds secure frames or bindings waits out a fight
		if m.combat == "wait" then WC.AfterCombat(go) else go() end
	end

	local function disable(m)
		if not m.enabled then return end
		m.enabled = false
		if m.Disable then WC.Safely("module " .. m.name .. " Disable", m.Disable, m) end
		m:Drop()
	end

	-- Start the combat = "wait" modules registered so far. Called at PLAYER_LOGIN,
	-- and by whoever loads modules during it: after a /reload in a fight, that
	-- event is the last moment before the lockdown.
	function WC.StartSecureModules()
		local starts = atLogin
		atLogin = {}
		for _, start in ipairs(starts) do start() end
	end

	-- Register (or replace) a module. Enable runs on the next frame, so the rest
	-- of the module's file has defined its methods by then.
	function WC.Module(name, opts)
		local old = mods[name]
		if old then
			disable(old)
			old.retired = true
		else
			order[#order + 1] = name
		end
		local m = setmetatable({ name = name }, proto)
		for k, v in pairs(opts or {}) do m[k] = v end
		mods[name] = m
		local function start() if mods[name] == m then enable(m) end end
		if m.combat == "wait" then atLogin[#atLogin + 1] = start end
		C_Timer.After(0, start)
		return m
	end

	-- name, enabled, for /wc and the agents
	function WC.List()
		local out = {}
		for _, name in ipairs(order) do
			out[#out + 1] = { name = name, enabled = mods[name].enabled and true or false }
		end
		return out
	end

	-- Capabilities: other addons are factored into what
	-- they do, so a feature works with whatever is installed. A capability is a
	-- small fixed interface named by its job:
	--   price: auction(itemID) -> copper per item | nil, vendor(itemID) -> copper | nil (what a vendor pays), merchant(itemID) -> copper | nil (what one charges)
	--   nav:   aim(map, x, y, label) -> true | nil (x, y the 0-100 coordinates
	--          players quote), release() (WowCompanion_Nav's Arrow.lua); nearest(kind, line) -> place
	--          { name, npc | object, map, x, y } | nil, find{...} (the Compendium's,
	--          Harvest_Checklist/Provide.lua); travel(fromMap, fromX, fromY, toMap, toX, toY) seconds,
	--          jumps(), world(map, x, y) / here() -> continent, a, b yards
	--   gear:  slots(), upgrades(slotName, n)          (Providers/Gear.lua)
	--   itemSource: sources(itemID), npcName(id), npc(id), object(id) (the Compendium's, Provide.lua)
	--   guide: current() -> { title, step, steps, stepTitle }, upcoming(n) (Providers/Guide.lua)
	--   pins:  set(layer, points), clear(layer); point { map, x, y, label }; route(lines, marks), the arrow's way
	--          (Providers/Pins.lua; WowCompanion_Pins' Route.lua)
	-- A module may declare WC.Module("Name", { wants = { "nav" } }): when nothing
	-- provides one, the board says what it needs, and WC.List() shows it.
	-- A provider is one file in Providers/ (WC.Provide below); one tied to an
	-- addon counts only while that addon is loaded, checked at each call, so the
	-- load order between us and it never matters. Every call into the other addon
	-- happens inside its provider, under pcall.
	--
	--   local price = WC.Use("price")    -- nil when nothing provides it
	--   price.auction(link)              -- the first provider with an answer, best first
	--   WC.Has("price", "auction")       -- does any loaded provider do this one?
	--   WC.Capabilities()                -- { { name, using = { provider names, best first } } }
	-- Best first: WowCompanionDB.capabilities[cap] when it names a loaded
	-- provider, then rank (higher first). Built-ins rank 0.
	local providers = kept("providers") -- capability -> { { name, impl, addon, rank } }
	function WC.Provide(cap, name, impl, opts)
		opts = opts or {}
		local list = providers[cap] or {}
		providers[cap] = list
		for i = #list, 1, -1 do
			if list[i].name == name then table.remove(list, i) end
		end
		list[#list + 1] = { name = name, impl = impl, addon = opts.addon, rank = opts.rank or 0, check = opts.check }
	end
	-- A provider may pass opts.check: a function saying whether the other addon
	-- still has what the provider calls (ok, or false and why). It runs once its
	-- addon is loaded; a failure takes the provider out of use for the session and
	-- is reported (WC.ProviderProblems: Settings' Status and the export), so an agent
	-- repairs it instead of the feature degrading silently.
	local function checked(p)
		if not p.check then return true end
		if p.ok == nil then
			local ran, ok, why = pcall(p.check)
			p.ok = ran and ok ~= false and ok ~= nil
			p.problem = not p.ok and tostring(ran and why or ok or "check failed") or nil
		end
		return p.ok
	end
	local function live(p)
		if p.addon then
			local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, p.addon)
			if not (ok and loaded) then return false end
		end
		return checked(p)
	end
	-- { { cap, provider, why }, ... } for providers whose check or method failed
	function WC.ProviderProblems()
		local out = {}
		for cap, list in pairs(providers) do
			for _, p in ipairs(list) do
				if p.addon and select(2, pcall(C_AddOns.IsAddOnLoaded, p.addon)) then checked(p) end
				if p.problem then out[#out + 1] = { cap = cap, provider = p.name, why = p.problem } end
			end
		end
		table.sort(out, function(a, b) return a.cap .. a.provider < b.cap .. b.provider end)
		return out
	end
	local function ranked(cap)
		local out = {}
		for _, p in ipairs(providers[cap] or {}) do
			if live(p) then out[#out + 1] = p end
		end
		-- read, never created here: this may run before the save file is loaded
		local saved = WowCompanionDB and WowCompanionDB.capabilities
		local chosen = saved and saved[cap]
		table.sort(out, function(a, b)
			if (a.name == chosen) ~= (b.name == chosen) then return a.name == chosen end
			return a.rank > b.rank
		end)
		return out
	end
	function WC.Has(cap, method)
		for _, p in ipairs(ranked(cap)) do
			if type(p.impl[method]) == "function" then return p.name end
		end
	end
	-- Return the first answer. Report a crash before trying the next provider.
	local facades = setmetatable({}, { __mode = "k" })
	function WC.Use(cap)
		if #ranked(cap) == 0 then return nil end
		if not facades[cap] then
			facades[cap] = setmetatable({}, { __index = function(_, method)
				if not WC.Has(cap, method) then return end
				return function(...)
					for _, p in ipairs(ranked(cap)) do
						local fn = p.impl[method]
						if type(fn) == "function" then
							local r = { pcall(fn, ...) }
							if not r[1] then
								p.problem = ("%s: %s"):format(method, tostring(r[2]))
								WC.Problem(("%s/%s: %s"):format(cap, p.name, p.problem))
							elseif r[2] ~= nil then
								return select(2, unpack(r))
							end
						end
					end
				end
			end })
		end
		return facades[cap]
	end
	function WC.Capabilities()
		local names = {}
		for cap in pairs(providers) do names[#names + 1] = cap end
		table.sort(names)
		local out = {}
		for _, cap in ipairs(names) do
			local using = {}
			for _, p in ipairs(ranked(cap)) do using[#using + 1] = p.name end
			out[#out + 1] = { name = cap, using = using }
		end
		return out
	end

	-- An addon's own saved table: WC.Saved("WowCompanion_Pins", "WowCompanionPinsDB")
	-- makes _G.WowCompanionPinsDB at that addon's ADDON_LOADED (its saved
	-- variables are read just before), before the addon's own handlers run. An addon
	-- with several saved tables names each (they share its one save file);
	-- WC.Saved(addon, global, shrink) also gives the guard below a way to make that
	-- file smaller (shrink(count): drop what it can, telling the player with WC.Problem).
	--
	-- The guard: the game reads a save file back as one Lua chunk, and Lua 5.1 refuses a
	-- chunk of more than 262,143 distinct constants (measured with Lua 5.1's loadstring: every
	-- string and number a saved table writes, keys and values, once each; an array's
	-- positions are not constants): past it the game loads none of the file
	-- ("constant table overflow"), every setting in it lost for that session (a module's
	-- saved queue did it to Core's save, 2026-12-04). At every logout or reload each of
	-- our save files is counted (about 45 ms for all of them, measured on the player's,
	-- 2026-12-04): past half the limit a problem says so; past SAFE the file's shrink is
	-- asked, and the count again; still past it, a problem says the file will not load.
	local LIMIT = 262143
	local SAFE = math.floor(LIMIT * 0.75)
	local files = E.files or { WowCompanion = { globals = { "WowCompanionDB" } } } -- addon -> { globals, shrink }
	E.files = files
	-- the distinct constants a save of these would write: a string names a saved global (the
	-- name a constant too, its table walked), a table is walked as it is
	function WC.SaveConstants(...)
		local seen, n = {}, 0
		local function walk(t)
			local size = #t
			for k, v in pairs(t) do
				if issecretvalue and (issecretvalue(k) or issecretvalue(v)) then k, v = nil, nil end
				local tk = type(k)
				if (tk == "string" or tk == "number") and not seen[k]
					and not (tk == "number" and k >= 1 and k <= size and k % 1 == 0) then
					seen[k] = true
					n = n + 1
				end
				local tv = type(v)
				if tv == "table" then
					pcall(walk, v) -- a table holding secret keys cannot be walked (2026-12-04)
				elseif (tv == "string" or tv == "number") and not seen[v] then
					seen[v] = true
					n = n + 1
				end
			end
		end
		for i = 1, select("#", ...) do
			local what = select(i, ...)
			if type(what) == "table" then
				walk(what)
			else
				if not seen[what] then
					seen[what] = true
					n = n + 1
				end
				if type(_G[what]) == "table" then walk(_G[what]) end
			end
		end
		return n
	end
	WC.SAVE_LIMIT, WC.SAVE_SAFE = LIMIT, SAFE
	local function guard()
		for addon, f in pairs(files) do
			local n = WC.SaveConstants(unpack(f.globals))
			if n > SAFE and f.shrink then
				pcall(f.shrink, n)
				n = WC.SaveConstants(unpack(f.globals))
			end
			if n > SAFE then
				WC.Problem(("%s's save holds %d of the %d values a save file can hold: past that the game loads none of it"):format(addon, n, LIMIT))
			elseif n > LIMIT / 2 then
				WC.Problem(("%s's save holds %d of the %d values a save file can hold"):format(addon, n, LIMIT))
			end
		end
	end
	-- run after every other logout handler that writes a saved table (a module packing its
	-- data at PLAYER_LOGOUT): registered anew at each PLAYER_ENTERING_WORLD, after the
	-- modules' own registrations at login (which handler runs first between frames
	-- registered in that order is unmeasured here)
	local guardFrame = E.guardFrame or CreateFrame("Frame")
	E.guardFrame = guardFrame
	guardFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
	guardFrame:SetScript("OnEvent", function(self, event)
		if event == "PLAYER_ENTERING_WORLD" then
			self:UnregisterEvent("PLAYER_LOGOUT")
			self:RegisterEvent("PLAYER_LOGOUT")
			return
		end
		local ok, err = pcall(guard)
		if not ok then geterrorhandler()(err) end
	end)

	local saved = kept("saved")
	local loader = E.loader or CreateFrame("Frame")
	E.loader = loader
	loader:RegisterEvent("ADDON_LOADED")
	-- Which of our addons loaded this session, written to WowCompanionDB.addons:
	-- the PC learns what is running from this (never from the game's AddOns.txt,
	-- which says what is enabled), shows options and gives agents rules only
	-- for these. The slots are left out.
	local loaded = kept("loaded")
	loader:RegisterEvent("PLAYER_LOGOUT")
	loader:SetScript("OnEvent", function(_, event, name)
		if event == "PLAYER_LOGOUT" then
			WowCompanionDB = WowCompanionDB or {}
			table.sort(loaded)
			WowCompanionDB.addons = loaded
			return
		end
		if name:find("^WowCompanion") and not name:find("^WowCompanion_S%d+$") then loaded[#loaded + 1] = name end
		local list = saved[name]
		if not list then return end
		saved[name] = nil
		for _, s in ipairs(list) do _G[s] = _G[s] or {} end
	end)
	-- (a global named again, its file run again by wow-companion dev-load, is the one it was)
	function WC.Saved(addon, global, shrink)
		saved[addon] = saved[addon] or {}
		files[addon] = files[addon] or { globals = {} }
		files[addon].shrink = shrink or files[addon].shrink
		for _, g in ipairs(files[addon].globals) do if g == global then return end end
		table.insert(saved[addon], global)
		table.insert(files[addon].globals, global)
	end
	-- Legacy agent-module tables formerly stored in WowCompanionDB.mods (migrated once by
	-- WowCompanion_Agent/ModuleSaves.lua, preserving its two-phase _moved /reload guard;
	-- Core's Problems stays for Board.lua and PriceChart is discarded).
	function WC.LegacyMods()
		local old = WowCompanionDB and WowCompanionDB.mods
		if not old then return nil end
		old.PriceChart = nil
		if next(old) == nil then
			WowCompanionDB.mods = nil
			return nil
		end
		local out = {}
		for name, db in pairs(old) do
			if name ~= "Problems" then out[name] = db end
		end
		return next(out) and out or nil
	end
	function WC.ClearLegacyMod(name)
		local old = WowCompanionDB and WowCompanionDB.mods
		if not old or name == "Problems" then return end
		old[name] = nil
		if next(old) == nil then WowCompanionDB.mods = nil end
	end
end

-- Which auction house the NPC being talked to runs (the player's faction's, or
-- "Neutral"), and its share of a sale: 5% at a faction's, 15% at a neutral one
-- (ConquestCapped's guide, read off the Forever client, 2026-11-13).
WC.House = {
	Here = function()
		local mine = UnitFactionGroup("player")
		local theirs = UnitExists("npc") and UnitFactionGroup("npc")
		return theirs == mine and mine or "Neutral"
	end,
	Cut = function(house) return house == "Neutral" and 0.15 or 0.05 end,
}
-- what a sale of `total` at a house pays its seller: the sale less the house's share, the one rule
-- for a sale's money not yet in a mail (the deposit comes back with it; the house does not say it)
function WC.House.Pays(total, house) return math.floor(total * (1 - WC.House.Cut(house))) end

-- A quest objective's text as the game gives it ("2/8 Wolves slain", "Wolves slain: 2/8") without its
-- count: the name, and whether a count was there (the one reading of it: the bags, Loot and the
-- Compendium read an objective's name by it)
function WC.ObjectiveName(text)
	if type(text) ~= "string" then return nil, false end
	local name = text:match("^%d+/%d+ (.+)$") or text:match("^(.-): %d+/%d+$")
	if name then return name, true end
	return text, false
end
