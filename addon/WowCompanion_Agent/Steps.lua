-- WowCompanion_Agent: the steps an answer carries (a batch of them, a macro,
-- a bar slot) and what each did, in its conversation.
-- What this needs from Agent.lua comes through WC.Companion; what it
-- offers, the other files reach through their message kinds.

local remember = WC.Companion.remember
local handlers = {}

function handlers.macro(inbox)
	if InCombatLockdown() then
		return "refused: in combat"
	end
	if not inbox.name then
		return "refused: no macro name"
	end
	local index = GetMacroIndexByName(inbox.name)
	if index and index > 0 then
		EditMacro(index, inbox.name, inbox.icon, inbox.body) -- rules: ok known (code review 1.8): measured, then the rule or this line changes, stage 2
		return ("edited macro %s at %d"):format(inbox.name, index)
	end
	index = CreateMacro(inbox.name, inbox.icon or "INV_MISC_QUESTIONMARK", inbox.body, false)
	-- not placed on a bar: that is a `bar` step's
	return index and ("created macro %s at %d"):format(inbox.name, index) or "CreateMacro failed"
end

-- What a step did: a failure or a refusal ("in combat", "no macro named") is
-- a problem (WC.Problem: chat and Settings' Status), seen rather than
-- silently dropped; what a macro or bar step did is a note in its conversation.
-- Chat, lua and press show themselves. A macro or bar step's outcome, a refusal
-- too, goes to the record the agent reads (WC.Sandbox.Record), as a lua or module
-- step's does.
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

-- Several steps from one answer, in order, each reported. One failing does not
-- stop the rest, but the bar steps land together or not at all: a rearrangement
-- half placed leaves what it moved on no bar, so when a slot holds other than its
-- first step says, none of the answer's bar steps is placed and one refusal names
-- every such slot. Agent code runs one chunk at a time (Sandbox.lua), so the steps
-- after it wait for it, in the same conversation.
function handlers.batch(inbox)
	local slot = WC.Link.Current()
	local steps = inbox.steps or {}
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
			if not (stale and steps[at].kind == "bar") then report(steps[at], WC.Link.Run(steps[at])) end
		end
	end
	from(1)
end

-- Put a spell, macro or item on a bar slot, or empty one.
--
-- Cleared by measurement, not assumed: PlaceAction and PutActionInSlot into the
-- slots the gamepad UI draws (189, 202) newly tainted 0 of ~265,000 variables and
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

-- a follow-up step (an answer's andThen) ran
WC.Module("Steps"):On("LINK_STEP", function(step, ok, outcome) report(step, ok, outcome) end)
for kind, fn in pairs(handlers) do WC.Link.Handle(kind, fn) end
