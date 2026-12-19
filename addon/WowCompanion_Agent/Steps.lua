-- Run a reply in order. Each step has its own error boundary.
local function remember(who, text) WC.Send("AGENT_REMEMBER", who, text) end
local handlers = {
	chat = function(step) return WC.Chat.Line(step.text) end,
	lua = function(step) return WC.Sandbox.Lua(step.code) end,
	module = function(step) return WC.Sandbox.Module(step) end,
	reload = function() WC.Link.PromptReload() end,
	issues = function(step)
		WC.Panel.Issues(step.list)
	end,
}

function handlers.macro(inbox)
	if InCombatLockdown() then
		return "refused: in combat"
	end
	local index = GetMacroIndexByName(inbox.name)
	if index and index > 0 then
		return ("refused: macro %q already exists at %d"):format(inbox.name, index)
	end
	index = CreateMacro(inbox.name, "INV_MISC_QUESTIONMARK", inbox.body, false)
	-- not placed on a bar: that is a `bar` step's
	return index and index > 0 and ("created macro %s at %d"):format(inbox.name, index) or "refused: CreateMacro failed"
end

-- Bar and macro outcomes also go into the next character export.
local REPORTED = { bar = "slot", macro = "name" }
local function report(step, ok, outcome)
	if REPORTED[step.kind] then
		WC.Sandbox.Record(("%s %s"):format(step.kind, tostring(step[REPORTED[step.kind]])),
			ok and tostring(outcome) or ("failed: " .. tostring(outcome)))
	end
	if not ok then
		WC.Problem(("%s step failed: %s"):format(tostring(step.kind), tostring(outcome)))
	elseif REPORTED[step.kind] and type(outcome) == "string" then
		if outcome:find("^refused") then
			WC.Problem(("%s step %s"):format(step.kind, outcome))
		else
			remember("game", outcome)
		end
	end
end

-- The answer's bars as it found them: each slot's first bar step names what the slot
-- holds before any step lands. Every slot that differs, said, or nil when none does.
local function staleBars(steps)
	local seen, stale = {}, {}
	for _, step in ipairs(steps) do
		local n = step.kind == "bar" and tonumber(step.slot)
		if n and not seen[n] then
			seen[n] = true
			if step.holds ~= WC.Chords.slotHolds(n) then
				stale[#stale + 1] = ("slot %d holds %s, not %s"):format(n, WC.Chords.slotText(n), tostring(step.holds or "no holds"))
			end
		end
	end
	return #stale > 0 and table.concat(stale, "; ") or nil
end

-- Refuse a stale rearrangement as a whole before placing anything.
WC.Link.Handle("act", function(inbox)
	local steps = inbox.steps
	local slot = WC.Link.Current()
	local stale = staleBars(steps)
	if stale then
		local refused = "refused, none of this answer's bar steps placed: " .. stale
		WC.Sandbox.Record("bar steps", refused)
		WC.Problem("bar steps " .. refused)
	end
	-- queued: this run is the queue's own job, which Busy() counts, so its
	-- first step must not wait on itself (it did, and every step after a
	-- lua step was dropped: the Reload behind one never appeared)
	local function from(first, queued)
		for at = first, #steps do
			if not (queued and at == first) and WC.Sandbox.Busy() then
				WC.Sandbox.Queue(function(done)
					WC.Link.As(slot, from, at, true)
					done()
				end)
				return
			end
			local step = steps[at]
			if not (stale and step.kind == "bar") then report(step, pcall(handlers[step.kind], step)) end
		end
	end
	from(1)
end)

-- Put a spell, macro or item on a bar slot, or empty one.
--
-- Cleared by measurement, not assumed: PlaceAction and PutActionInSlot into the
-- slots the gamepad UI draws (189, 202) newly tainted 0 of about 265,000 variables and
-- raised no blocked-action notice. Configuration, out of combat, like a macro.
--
-- The step names what it believes the slot holds (`holds`: "spell 5179", "macro
-- Forms", "empty", as WC.Chords.slotHolds gives it); a slot holding anything else is
-- left as it is and the refusal says what it holds, so a step written from bars that
-- changed since they were read never lands on the wrong button.
--
-- Whatever the slot held comes back on the cursor and is dropped. It leaves the bar
-- only: spells stay in the spellbook, macros in the macro list. The reply names it.
function handlers.bar(inbox)
	if InCombatLockdown() then
		return "refused: in combat"
	end
	local slot = tonumber(inbox.slot)
	if not slot or slot < 1 or slot > WC.Chords.LAST_ACTION_SLOT or slot ~= math.floor(slot) then
		return "refused: no valid slot"
	end
	local before = WC.Chords.slotText(slot)
	if inbox.holds ~= WC.Chords.slotHolds(slot) then
		return ("refused: slot %d holds %s, not %s"):format(slot, before, tostring(inbox.holds or "no holds"))
	end
	local what, name = inbox.what, inbox.name
	ClearCursor()
	if what == "empty" then
		PickupAction(slot)
		ClearCursor()
		remember("claude", ("slot %d emptied (held %s)"):format(slot, before))
		return ("slot %d emptied, held %s"):format(slot, before)
	elseif what == "spell" then
		C_Spell.PickupSpell(tonumber(name) or name)
	elseif what == "macro" then
		local index = GetMacroIndexByName(name or "")
		if not index or index == 0 then
			return ("refused: no macro named %q"):format(tostring(name))
		end
		PickupMacro(index)
	elseif what == "item" then
		C_Item.PickupItem(tonumber(name) or name)
	else
		return "refused: what must be spell, macro, item or empty"
	end
	-- nothing on the cursor means the name did not resolve: do not place nothing,
	-- which would just empty the slot
	if not GetCursorInfo() then
		return ("refused: could not pick up %s %q"):format(tostring(what), tostring(name))
	end
	PlaceAction(slot)
	ClearCursor()
	local after = WC.Chords.slotText(slot)
	remember("claude", ("slot %d now %s (was %s)"):format(slot, after, before))
	return ("slot %d: %s, was %s"):format(slot, after, before)
end
