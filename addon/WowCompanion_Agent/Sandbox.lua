-- WowCompanion_Agent: agent code (the `lua` and `module` steps) and the blocked-action
-- notices. Its CreateFrame makes plain widget types only (secure templates on them allowed:
-- modules made at login build secure handler frames): Blizzard's own frame types, its
-- action-bar button templates and any frame that comes out forbidden are refused, with
-- C_AuraContainerUtil (a module's AuraContainer ran Blizzard's buff frame tainted until the
-- game disabled the Agent, 2026-12-04). python -I tools/test_sandbox.py.
-- What this needs from Agent.lua comes
-- through its named functions (WC.Companion.<verb>); what Agent.lua calls here is WC.Sandbox.

local effectiveModules = WC.Companion.modules
local remember = WC.Companion.remember
local handlers = {}
-- Core's gate, taken at load (Engine.lua)
local asAgent, sealed, AGENT_CHUNK = WC.AsAgent, WC.Sealed, WC.AGENT_CHUNK

-- "Interface action failed because of an AddOn" is shown by this function, and it
-- fires even when ADDON_ACTION_BLOCKED does not reach us. hooksecurefunc runs after
-- the original without tainting it. Every hit is kept with its time.
local blockedTaintTaken
if hooksecurefunc and DisplayInterfaceActionBlockedMessage then
	hooksecurefunc("DisplayInterfaceActionBlockedMessage", function()
		WowCompanionAgentDB.blockedNotices = WowCompanionAgentDB.blockedNotices or {}
		local stamp = date("%H:%M:%S")
		-- who asked: SecureHelper's wrapped calls (FrameHidden, MarkFrame*) fail
		-- here without ADDON_ACTION_BLOCKED, so the stack is the only name for it
		local stack = debugstack and debugstack(2, 40, 0) or ""
		-- a stack through secret values comes back secret itself (2026-11-29): unreadable
		if issecretvalue and issecretvalue(stack) then stack = "" end
		local ours = stack:match("(WowCompanion[%w_]*[/%.%w_]*:%d+)")
		-- where the controller's cursor was: its window and the button it moved from
		local sn = SmartNavigation
		local at = ""
		pcall(function()
			local f, b = sn.activeInfo and sn.activeInfo.frame, sn.currentButton
			at = (" in %s from %s"):format(f and f:GetDebugName() or "?", b and b:GetDebugName() or "?")
		end)
		table.insert(WowCompanionAgentDB.blockedNotices, stamp .. (ours and (" " .. ours) or "") .. at)
		-- the whole stack, kept apart: the caller is often Blizzard code run for us
		WowCompanionAgentDB.blockedStacks = WowCompanionAgentDB.blockedStacks or {}
		table.insert(WowCompanionAgentDB.blockedStacks, stamp .. " " .. (stack:gsub("\n", " | ")):sub(1, 6000))
		while #WowCompanionAgentDB.blockedStacks > 10 do table.remove(WowCompanionAgentDB.blockedStacks, 1) end
		while #WowCompanionAgentDB.blockedNotices > 40 do table.remove(WowCompanionAgentDB.blockedNotices, 1) end
		-- who holds what in Blizzard's state, audited once the fight is over (TaintAudit.lua)
		if WowCompanion_TaintAudit then WowCompanion_TaintAudit.OnBlocked() end
		-- the controller cursor's state, which of it is tainted and by whom, once
		-- a session: its Navigate fails as soon as it reads one tainted value
		if not blockedTaintTaken and SmartNavigation then
			blockedTaintTaken = true
			local found = {}
			local function scan(t, path, depth)
				for k, v in pairs(t) do
					if type(k) == "string" or type(k) == "number" then
						local ok, by = issecurevariable(t, k)
						if not ok then found[#found + 1] = ("%s.%s (by %s)"):format(path, tostring(k), tostring(by)) end
						if depth > 0 and type(v) == "table" and not (type(v[0]) == "userdata") then
							scan(v, path .. "." .. tostring(k), depth - 1)
						end
					end
					if #found >= 40 then return end
				end
			end
			pcall(scan, SmartNavigation, "SmartNavigation", 2)
			WowCompanionAgentDB.blockedTaint = stamp .. " " .. (#found > 0 and table.concat(found, "; ") or "nothing tainted")
		end
	end)
end

-- Code the agent writes, run here.
--
-- This replaces "the model never writes Lua" with something that holds up better
-- than a rule: the client's own security. Insecure addon code cannot cast, target,
-- move or use protected actions at all -- that is what protection is -- so code
-- from the agent can do no more for the player than any addon they install. What
-- is left to guard is what the client does *not* protect, and two failure modes we
-- have actually hit:
--
--  * Things an addon may do that are not ours to do: delete items, send chat as the
--    player, spend gold, leave groups. This is a guard against a mistake by an agent that means
--    well, not against one that sets out to get round it: one Lua state cannot hold that.
--    What it holds, exactly:
--    - The game's own such calls are refused by name in the environment the code runs in
--      (REFUSED, REFUSED_IN), and the environment itself is never handed out: every door the
--      language or the client gives to an environment, to a global by name or to code from text
--      is refused, securecall's by-name form resolves through this environment, and what the
--      chunk defines (scripts, timers, hooks) keeps it whoever calls it.
--    - The client's own tables (C_..., Enum, Constants) are read through and never written.
--    - Our own acts (a post, a bid, a buy, a cancel, a scan, a mail sent, returned or deleted, a
--      COD paid) do nothing, and our queries of the house are not sent, while agent code runs:
--      they refuse it themselves, where they act (Core's gate, Engine.lua). Agent code runs
--      while a chunk of it or a callback this file wrapped is running (C_Timer's After, NewTimer
--      and NewTicker; SetScript and HookScript called on a frame this CreateFrame made), and
--      while any function a chunk defined is on the stack, whoever called it (every chunk is
--      compiled under the one name the stack shows): a module's listener on the bus hears a
--      press of the player's and still cannot act in it.
--    - The gate's own names on WC (WC.Sealed) are not replaced from agent code; every other
--      write into WC goes through.
--    What it does not hold (none met in an agent's code; each takes setting out to do it):
--    - A function of ours handed over raw, with no agent function round it, to something this
--      file does not wrap, runs as our own code: a query is then sent, and inside a press of the
--      player's an act acts. What is not wrapped: a script set on a frame agent code did not
--      make here (WC.ChildFrame's, any existing frame, a made frame's SetScript taken off its
--      metatable), C_Timer's other members, RunNextFrame, hooksecurefunc, EventRegistry, and
--      our own registries (WC.AfterCombat, WC.First, WC.Background, a module's On and Event,
--      WC.Trade.Gate), which keep no mark of who registered.
--    - Blizzard's own Lua, which agent code may call and which runs in the real environment,
--      can do a refused thing for it: code from text (SlashCmdList's SCRIPT, a chat box's
--      SetText("/run ...") and SendText, a popup's OnAccept), and a function of theirs that
--      calls what it is given by a plain call (TimerUtil's, CallMethodOnNearestAncestor) is, to
--      a press's entry, a caller like a macro's chunk. No list of names closes these.
--    - Our secure buttons are globals agent code can reach (WowCompanionDo, WCToolCross...,
--      WCToolHold...): their macrotext can be set out of a fight, and a Click of one scheduled.
--    - A stack longer than the 200 frames read (the top and bottom hundred) can hide a chunk's
--      name in its middle.
--    Under all of it is the game's own boundary, which none of the above gets past: agent code
--    is tainted (it runs ForceTaint_Strong), and what it defines or registers stays so, so a
--    protected call reached from it is blocked by the game (SendMail from agent code: blocked,
--    measured 2026-12-06), as are the hardware-only calls outside a real press.
--    What can refuse a real press: a stack that comes back secret (a fight, a restriction of
--    the game's) reads as agent code, so a press or a query then is refused, never let through;
--    and a macro that names a press with `return` (/run return WCAHBuy(...)) tail-calls it,
--    which the entry refuses: a macro calls its press as a statement.
--  * Taint and crashes. Nothing runs in combat, and an action Blizzard refuses is
--    recorded with its stack (the blocked-action record above). A C-level crash
--    cannot be caught.
--
-- Code arrives two ways: `lua` runs once and reports what it printed and returned;
-- `module` is also written as a file (player/modules/, src/modules.rs) and run again at
-- every login, which is as close to the agent writing its own addon as the client
-- allows without a restart (new addon folders are only seen at launch).

local REFUSED = {
	DeleteCursorItem = true, SendChatMessage = true, BNSendWhisper = true,
	BNSendGameData = true, SendMail = true, DeleteInboxItem = true, ReturnInboxItem = true, TakeInboxItem = true,
	AcceptTrade = true, InitiateTrade = true,
	BuyMerchantItem = true, BuybackItem = true, RepairAllItems = true,
	PlaceAuctionBid = true, Logout = true, Quit = true, ForceQuit = true,
	LeaveParty = true, GuildLeave = true, GuildDisband = true, GuildUninvite = true,
	AbandonQuest = true, SetAbandonQuest = true,
	C_TradeInfo = true, C_Mail = true,
	-- (Nothing of ours is refused by name: our own presses and queries of the house refuse agent code
	-- themselves, at the bottom, whatever table reached them: Core's gate, Engine.lua. These names are
	-- the game's own calls, which pass no gate of ours.)
	-- the aura container's setup: only Blizzard's untainted code may build aura display
	-- (AllowedWhenUntainted; see forbiddenFrame below)
	C_AuraContainerUtil = true,
	-- the doors: what reaches the real environment, a global by name, or code from text (which
	-- runs in the real environment). The caller-asking ones answer the real environment when
	-- their caller is a C function: securecallfunction(GetCurrentEnvironment) did, from agent
	-- code (2026-12-05). debug is refused whether or not the client has it.
	getfenv = true, setfenv = true, GetCurrentEnvironment = true, GetGlobalEnvironment = true,
	SwapToGlobalEnvironment = true, getglobal = true, setglobal = true, debug = true,
	loadstring = true, load = true, RunScript = true,
}
-- inside namespaces we otherwise allow
local REFUSED_IN = {
	-- every call that acts at the house or asks it anything (docs/api-surface.tsv: its hardware,
	-- restricted and change tiers); what it has answered is read freely
	C_AuctionHouse = { PostItem = true, PostCommodity = true, ConfirmPostItem = true, ConfirmPostCommodity = true,
		PlaceBid = true, StartCommoditiesPurchase = true, ConfirmCommoditiesPurchase = true,
		CancelCommoditiesPurchase = true, CancelAuction = true, CancelSell = true, CloseAuctionHouse = true,
		ReplicateItems = true,
		SetFavoriteItem = true,
		-- and every query to the house: two browses sent from agent code were counted sent and never
		-- answered, and the house's message throttle then waited for them until the game was quit,
		-- every press at the house refused; the same words sent from an addon's own file were answered
		-- in 0.13 s (2026-12-05, the auction plan's 8.7; why agent code's go unanswered is not known)
		SendBrowseQuery = true, SendSearchQuery = true, SendSellSearchQuery = true, QueryOwnedAuctions = true, QueryBids = true,
		RefreshCommoditySearchResults = true, RefreshItemSearchResults = true, RequestMoreCommoditySearchResults = true,
		RequestMoreItemSearchResults = true, RequestMoreBrowseResults = true, RequestOwnedAuctionBidderInfo = true,
		SearchForFavorites = true, SearchForItemKeys = true },
	C_ChatInfo = { SendAddonMessage = true, SendChatMessage = true },
	C_Container = { UseContainerItem = true },
	C_PartyInfo = { LeaveParty = true, ConfirmLeaveParty = true },
	C_Macro = { RunMacroText = true },
}

-- globals that modules created, so a module may update its own but never replace
-- one of Blizzard's: overwriting a Blizzard global is a textbook taint source
local moduleGlobals = {}

local function refuse(name)
	return function()
		error(("%s is not available to companion code"):format(name), 2)
	end
end

-- Frames and tickers agent code makes keep running after its run, in a fight too,
-- where the sandbox's combat wait no longer covers them. A recorder's OnUpdate
-- compared a secret value in combat, errored 1269 times, held the pad and left the
-- gamepad bars blocked until a reload (L1, 2026-11-30). So every script agent code
-- sets runs under pcall: its first error stops the frame (script gone, pad and
-- keyboard let go, hidden) and says so once; and when a fight starts, every agent
-- frame gives the pad and keyboard back.
local agentFrames = setmetatable({}, { __mode = "k" })
local stopped = setmetatable({}, { __mode = "k" })

-- each check under pcall: a frame in the forbidden table (an intrinsic AuraContainer an
-- agent module made, 2026-12-04) errors on any method call, and its answers can come back
-- secret, which a boolean test refuses (General.log 19:31): either reads as "no"
local secret = issecretvalue or function() return false end
local function on(frame, method)
	local ok, f = pcall(function() return frame[method] end)
	if not ok or type(f) ~= "function" then return false end
	local fine, v = pcall(f, frame)
	if not fine or secret(v) then return false end
	return v == true
end

local function letGo(frame)
	if on(frame, "IsGamePadButtonEnabled") then pcall(frame.EnableGamePadButton, frame, false) end
	if on(frame, "IsGamePadStickEnabled") then pcall(frame.EnableGamePadStick, frame, false) end
	if on(frame, "IsKeyboardEnabled") then pcall(frame.EnableKeyboard, frame, false) end
end

-- a note after the run, in its record (agent output never enters a conversation)
local function note(run, text)
	run.printed = run.printed == "" and text or run.printed .. "\n" .. text
end

local function stop(frame, run, script, err)
	if stopped[frame] then return end
	stopped[frame] = true
	local set = agentFrames[frame]
	if set then pcall(set, frame, script, nil) end
	letGo(frame)
	pcall(frame.Hide, frame)
	note(run, ("its %s errored, so that frame was stopped (script removed, pad let go, hidden): %s")
		:format(tostring(script), tostring(err)))
end

local function guarded(frame, run, script, fn)
	local function pass(ok, ...)
		if ok then return ... end
		stop(frame, run, script, (...))
	end
	return function(...)
		if stopped[frame] then return end
		return pass(pcall(asAgent, fn, ...))
	end
end

local function guardFrame(frame, run)
	if type(frame) ~= "table" or agentFrames[frame] then return frame end
	local set, hook = frame.SetScript, frame.HookScript
	if type(set) ~= "function" then return frame end
	agentFrames[frame] = set
	frame.SetScript = function(self, script, fn, ...)
		if type(fn) == "function" then fn = guarded(self, run, script, fn) end
		return set(self, script, fn, ...)
	end
	if type(hook) == "function" then
		frame.HookScript = function(self, script, fn, ...)
			if type(fn) == "function" then fn = guarded(self, run, script, fn) end
			return hook(self, script, fn, ...)
		end
	end
	return frame
end

-- What agent code may create: plain widgets only, never a protected or forbidden frame.
-- An agent module made Blizzard's intrinsic AuraContainer (a forbidden frame); made from
-- tainted code, it ran Blizzard's buff frame tainted, which threw on secret aura IDs every
-- few seconds until the game came back with WowCompanion_Agent disabled for every character
-- (2026-12-04, Logs\General.log 19:04-19:33). Two checks, each exact for what it covers: the
-- frame type against the plain widget types (no intrinsic type: AuraContainer, ItemButton,
-- EventFrame... are Blizzard's own, defined with their code), and the made frame itself:
-- IsForbidden (or a method that throws) means a forbidden frame, hidden, cut loose and refused.
-- Secure templates and protected frames stay allowed: a module made at login (combat "wait",
-- WC.StartSecureModules) builds secure handler frames on purpose (the group frames' targeting,
-- the wheels); refusing them broke the player's group frames in a battleground (19:50).
local PLAIN = {}
for _, kind in ipairs({ "Frame", "Button", "CheckButton", "EditBox", "ScrollFrame", "Slider",
	"StatusBar", "Cooldown", "GameTooltip", "MessageFrame", "ScrollingMessageFrame", "Model",
	"PlayerModel", "DressUpModel", "CinematicModel", "TabardModel", "ModelScene", "ColorSelect",
	"SimpleHTML" }) do
	PLAIN[kind:lower()] = true
end
-- Blizzard's action-button templates join its button lists, walked by its own secure code
-- (docs/game-code-rules.md: never from our code); refused by name, before anything is made
local function actionTemplate(template)
	if type(template) ~= "string" then return nil end
	for name in template:gmatch("[^,%s]+") do
		local low = name:lower()
		-- Blizzard's bar buttons (ActionButtonTemplate, ActionBarButtonTemplate and what inherits them);
		-- SecureActionButtonTemplate is the secure click button, not a bar button: allowed
		if low:sub(1, 12) == "actionbutton" or low:find("actionbarbuttontemplate", 1, true) then return name end
	end
end
local function forbiddenFrame(frame)
	local okF, forbidden = pcall(frame.IsForbidden, frame)
	return not okF or forbidden == true
end
local function create(run)
	return function(kind, name, parent, template, ...)
		if type(kind) ~= "string" or not PLAIN[kind:lower()] then
			return refuse(("CreateFrame(%q), a frame type of Blizzard's own (only plain widgets),"):format(tostring(kind)))()
		end
		local bad = actionTemplate(template)
		if bad then
			return refuse(("CreateFrame with %s, an action-button template,"):format(bad))()
		end
		local frame = CreateFrame(kind, name, parent, template, ...)
		if forbiddenFrame(frame) then
			pcall(frame.Hide, frame)
			pcall(frame.ClearAllPoints, frame)
			pcall(frame.SetParent, frame, nil)
			return refuse(("CreateFrame(%q, %s), which made a forbidden frame,"):format(kind, tostring(template)))()
		end
		return guardFrame(frame, run)
	end
end

-- The record of what the game ran for the agent (WowCompanionAgentDB.runs, the
-- export's "steps run", the newest 50): each chunk of agent code, each bar and macro
-- step (Steps.lua), a fight letting go of agent frames. Returns the entry, whose
-- printed and outcome a code run fills as it goes.
local function record(label, outcome)
	local run = { at = time(), label = label, printed = "", outcome = outcome }
	WowCompanionAgentDB.runs = WowCompanionAgentDB.runs or {}
	table.insert(WowCompanionAgentDB.runs, run)
	while #WowCompanionAgentDB.runs > 50 do
		table.remove(WowCompanionAgentDB.runs, 1)
	end
	return run
end

local fightWatch = CreateFrame("Frame")
fightWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
fightWatch:SetScript("OnEvent", function()
	local n = 0
	for frame in pairs(agentFrames) do
		local held = on(frame, "IsGamePadButtonEnabled") or on(frame, "IsGamePadStickEnabled")
			or on(frame, "IsKeyboardEnabled")
		if held then letGo(frame); n = n + 1 end
	end
	if n > 0 then
		record("fight", ("a fight started: %d frame(s) of agent code let go of the pad and keyboard"):format(n))
	end
end)

-- C_Timer for agent code: a ticker's callback that errors cancels the ticker
local function guardedTimers(run)
	local T = _G.C_Timer
	local function wrap(fn, ticker)
		if type(fn) ~= "function" then return fn end
		local dead
		return function(handle, ...)
			if dead then if handle and handle.Cancel then handle:Cancel() end return end
			local ok, err = pcall(asAgent, fn, handle, ...)
			if not ok then
				dead = true
				if ticker and handle and handle.Cancel then pcall(handle.Cancel, handle) end
				note(run, ("a timer errored%s: %s"):format(ticker and ", so its ticker was cancelled" or "", tostring(err)))
			end
		end
	end
	return setmetatable({
		After = function(s, fn) return T.After(s, wrap(fn)) end,
		NewTimer = function(s, fn) return T.NewTimer(s, wrap(fn)) end,
		NewTicker = function(s, fn, n) return T.NewTicker(s, wrap(fn, true), n) end,
	}, { __index = T })
end

-- run: its record (runCode), whose printed lines a print adds to, during the
-- run and after it (from a slash command or an event the code set up)
local function sandbox(run)
	local env = {}
	rawset(env, "CreateFrame", create(run))
	rawset(env, "C_Timer", guardedTimers(run))
	-- securecall takes a function or a global's name, which the client resolves in the real
	-- environment: a name is resolved here
	rawset(env, "securecall", function(f, ...)
		if type(f) == "string" then f = env[f] end
		return securecall(f, ...)
	end)
	-- C functions that take or return a vector or a color look its mixin up in
	-- the calling code's environment directly, so the proxy below is not
	-- enough: "unable to find mixin or metatable (Vector2DMixin)". Put the
	-- mixins the API needs into the environment itself.
	for _, name in ipairs({ "Vector2DMixin", "Vector3DMixin", "ColorMixin", "ItemLocationMixin",
		"ItemTransmogInfoMixin", "PlayerLocationMixin", "TransmogLocationMixin" }) do
		if _G[name] ~= nil then rawset(env, name, _G[name]) end
	end
	-- A table handed out through a proxy: a namespace with refused names in it (REFUSED_IN), and
	-- every one of the client's own (its namespaces, each named C_..., and its constants, Enum and
	-- Constants), which is read-only with every table within it: a function of agent code put into
	-- one runs Blizzard's code that calls it as agent code (docs/game-code-rules.md: never replace
	-- their globals). Into ours (WC) writes go through, but for the names Core's gate holds
	-- (WC.Sealed). pairs and next walk a proxy's table, each value read through the proxy.
	local wrapped, reals = {}, setmetatable({}, { __mode = "k" })
	local function guarded(path, value, blocked, readOnly)
		if not wrapped[path] then
			local proxy = setmetatable({}, {
				__index = function(_, name)
					local b = blocked and blocked[name]
					if b == true then return refuse(path .. "." .. name) end
					local v = value[name]
					if type(v) == "table" and (readOnly or type(b) == "table") then
						return guarded(path .. "." .. tostring(name), v, type(b) == "table" and b or nil, readOnly)
					end
					return v
				end,
				__newindex = function(_, name, v)
					if readOnly then error(("%s is the game's: companion code never writes into it"):format(path), 2) end
					if value == WC and sealed(name) then error(("WC.%s is Core's gate: companion code never replaces it"):format(name), 2) end
					if value == WC and sealed(name) then error(("WC.%s is Core's gate: companion code never replaces it"):format(name), 2) end
					value[name] = v
				end,
			})
			wrapped[path], reals[proxy] = proxy, value
		end
		return wrapped[path]
	end
	local function walk(t, k)
		local real = reals[t]
		if not real then return next(t, k) end
		local key = next(real, k)
		if key ~= nil then return key, t[key] end
	end
	rawset(env, "next", walk)
	rawset(env, "pairs", function(t)
		if reals[t] then return walk, t, nil end
		return pairs(t)
	end)
	local function clients(key)
		return type(key) == "string" and (key:sub(1, 2) == "C_" or key == "Enum" or key == "Constants")
	end
	setmetatable(env, {
		__index = function(_, key)
			if key == "_G" then
				return env
			elseif key == "print" then
				return function(...)
					local parts = {}
					for i = 1, select("#", ...) do
						parts[#parts + 1] = tostring((select(i, ...)))
					end
					local text = table.concat(parts, " ")
					run.printed = run.printed == "" and text or run.printed .. "\n" .. text
				end
			end
			if REFUSED[key] then
				return refuse(key)
			end
			local value = _G[key]
			local blocked, readOnly = REFUSED_IN[key], clients(key)
			if (blocked or readOnly or value == WC) and type(value) == "table" then return guarded(key, value, blocked, readOnly) end
			return value
		end,
		__newindex = function(_, key, value)
			if rawget(_G, key) ~= nil and not moduleGlobals[key] then
				error(("refusing to replace the global %s"):format(tostring(key)), 2)
			end
			moduleGlobals[key] = true
			rawset(_G, key, value)
		end,
	})
	return env
end

local function results(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[#parts + 1] = tostring((select(i, ...)))
	end
	return table.concat(parts, ", ")
end

-- A live read (its code opens its strip with "WCREQ <id>\n": src/strip.rs
-- `tagged`, or an agent's own tag for a detached `strip --watch`): what keeps it
-- from answering goes back on that strip at once, so the PC is not left to wait
-- out its whole timeout on "nothing seen" (49 of 572 reads, 2026-11-22).
local function tellRead(code, text)
	local id = code:match("WCREQ ([%w_%-%.]+)\\n")
	local strip = WowCompanion_Strip
	if id and strip and strip.Send then strip.Send("WCREQ " .. id .. "\n" .. text) end
end

-- Run one chunk. Returns the outcome line. What it printed and how it ended go to
-- the record (above), which the agent reads live (WowCompanion_ExportText("steps
-- run")) or in the export after a reload; never the conversation, which is the
-- player's. A live read hears its errors on its strip (tellRead).
-- No taint scan around it: one walked every global before
-- and after each run (~10 s at 0.5 ms a frame), runs waited on it, and in 20 kept
-- results it flagged 3, all false (addons' own globals and slash commands); what
-- shows real harm is the blocked-action record above, and tools/taint_audit.py on
-- demand (2026-12-01).
local function runCode(label, code)
	local run = record(label)
	-- every chunk of agent code under the one name the stack then shows for it (Core's gate reads it)
	local chunk, syntax = loadstring(code, AGENT_CHUNK .. label)
	if not chunk then
		run.outcome = "did not compile: " .. tostring(syntax)
		tellRead(code, "LUA SYNTAX ERROR: " .. tostring(syntax))
		return "syntax error: " .. tostring(syntax)
	end
	setfenv(chunk, sandbox(run))
	local ok, outcome = (function(okay, ...)
		return okay, okay and results(...) or tostring((...))
	end)(pcall(asAgent, chunk))
	if not ok then tellRead(code, "LUA ERROR: " .. outcome) end
	run.outcome = ok and ("ran" .. (outcome ~= "" and (", returned " .. outcome) or ""))
		or ("failed: " .. outcome)
	return run.outcome
end

-- Agent code runs one chunk at a time; whatever must follow one (the rest of its
-- batch) waits in this queue.
-- One job at a time; a job calls done() when it has finished.
local queue, busy = {}, false
local function pump()
	if busy then return end
	local job = table.remove(queue, 1)
	if not job then return end
	busy = true
	job(function()
		busy = false
		pump()
	end)
end
local function enqueue(job)
	queue[#queue + 1] = job
	pump()
end

-- What keeps agent code from running now: a fight (it was refused, and a module
-- stayed old until a reload, 2026-11-18), or a restriction of the game's, which
-- outlasts the fight: values come back secret (five reads failed so out of combat
-- lockdown, 2026-11-22). Chat's restricts only addon messages.
local function held()
	if InCombatLockdown() then return "the player is in a fight" end
	local active, types = C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive, Enum.AddOnRestrictionType
	if active and types then
		for name, value in pairs(types) do
			if name ~= "Chat" and active(value) then return "the game's " .. name .. " restriction is on" end
		end
	end
end
local function whenFree(fn, until_)
	WC.AfterCombat(fn, until_ or held)
end

-- a chunk from an agent: run in its conversation, never while held (one sent then
-- waits)
-- A `lua` step (`reads`) is held only by a fight: under a game restriction alone it runs
-- at once, in its pcall, a secret value failing it as a caught error the agent reads,
-- never Blizzard's error window (2026-12-04, the player's yes). Modules still wait.
local function runMeasured(label, code, reads)
	local slot = WC.Link.Current()
	local function blocked()
		if reads then return InCombatLockdown() and "the player is in a fight" or nil end
		return held()
	end
	enqueue(function(done)
		local function go()
			if blocked() then return whenFree(go, blocked) end
			WC.Link.As(slot, runCode, label, code)
			done()
		end
		go()
	end)
	local why = blocked()
	if why then
		tellRead(code, "WAITING: " .. why .. "; this runs when it ends (read again then)")
		return "waits, " .. why
	end
	return "runs now"
end

function handlers.lua(inbox)
	return runMeasured("code", inbox.code or "", true)
end

function handlers.module(inbox)
	local name = tostring(inbox.name or "")
	if not name:match("^[%w_]+$") then
		return "refused: a module name is letters, digits and underscores"
	end
	if inbox.remove then
		remember("claude", ("module %s removed; what it already did stays until /reload"):format(name))
		return "removed " .. name
	end
	return runMeasured("module " .. name, inbox.code or "")
end

-- at PLAYER_LOGIN: every module, in name order so the order is stable. Agent code
-- never runs in a fight, so a login already locked runs them when it ends.
local function loadModules()
	if InCombatLockdown() then return WC.AfterCombat(loadModules) end
	local all = effectiveModules()
	local names = {}
	for name in pairs(all) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, name in ipairs(names) do
		runCode("module " .. name, all[name].code)
	end
	WC.StartSecureModules()
end

WC.Sandbox = WC.Sandbox or {}
WC.Sandbox.loadModules = loadModules
WC.Sandbox.results = results
WC.Sandbox.Busy = function() return busy or #queue > 0 end
WC.Sandbox.Queue = enqueue
WC.Sandbox.Record = record

for kind, fn in pairs(handlers) do WC.Link.Handle(kind, fn) end
