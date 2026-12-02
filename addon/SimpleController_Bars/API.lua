-- Other addons' presses on these bars (public, SimpleControllerBars). An addon gives a
-- slot on one of these bars a tap and a hold: what its press casts at once (down), and
-- what its release casts, one line after a tap (let go within `time` seconds, 0.25
-- unless given) and another after a hold. Each is a macro text, `true` for what the slot
-- casts on its own (its spell or item, or its macro), or nil for nothing. Applied out of
-- a fight (Blizzard lets no button's texts change in one); read by CB.FireSnippet.
--
--   SimpleControllerBars.SetPresses("MyAddon", {
--     [181] = { tap = true, hold = "/cast [@player] Rejuvenation" },
--   })
--   SimpleControllerBars.SetPresses("MyAddon", nil) -- clears MyAddon's
--   SimpleControllerBars.Slots() -- every slot on these bars, once they are built
local _, CB = ...

local API = { VERSION = 1 }
SimpleControllerBars = API

local owners = {} -- [owner] = { [slot] = press }
local slots = {}

local function check(owner, slot, press)
	assert(type(slot) == "number", owner .. ": a slot is a number")
	for _, key in ipairs({ "down", "tap", "hold" }) do
		local v = press[key]
		assert(v == nil or v == true or type(v) == "string", ("%s: slot %d's %s is a macro text, true or nil"):format(owner, slot, key))
	end
	assert(press.time == nil or (type(press.time) == "number" and press.time > 0), owner .. ": time is seconds")
end

-- owner's presses, replacing all it set before; nil clears them.
function API.SetPresses(owner, presses)
	assert(type(owner) == "string", "SetPresses(owner, presses): owner is your addon's name")
	if presses then
		for slot, press in pairs(presses) do check(owner, slot, press) end
	end
	owners[owner] = presses
	if CB.Resync then CB.Resync() end
end

-- Every slot on these bars, in their order (empty until they are built, at login).
function API.Slots()
	local out = {}
	for i, slot in ipairs(slots) do out[i] = slot end
	return out
end

function CB.SetSlots(list) slots = list end

-- The press set on slot, if any: of the first owner by name, so a clash always resolves
-- the same way.
function CB.PressFor(slot)
	local found, by
	for owner, presses in pairs(owners) do
		if presses[slot] and (not by or owner < by) then found, by = presses[slot], owner end
	end
	return found
end
