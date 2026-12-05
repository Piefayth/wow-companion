-- Simple Controller: Bags. Files share nothing local; they talk through the
-- SimpleControllerBags table and the core's SimpleController (Say, AfterCombat).
-- The controller bags, an addon of the suite: it needs the core for its notices and
-- fight waits, and opens Simple Controller: Keyboard for its search when that is
-- loaded. Saved: SimpleControllerBagsDB. Other addons use SimpleControllerBags.Sections
-- (below), .Lock (Lock.lua), .MenuEntry (Menu.lua) and .ConfirmDestroy (Destroy.lua).
--
-- What section each item shows in. On its own, one: Items, then the empty
-- slots. Another addon gives its own sections (WoW Companion's verdicts):
--
--   SimpleControllerBags.Sections{
--       order = { key, ... },              -- display order
--       title = { [key] = "Title" },       -- a key with none shows as itself
--       of = function(bag, slot) return key end,   -- an item's section
--       coin = function(key) return r, g, b end,   -- the junk coin, recoloured (optional)
--   }
--
-- Empty slots are ours (last, under Empty), never asked of `of`.
-- Here too: the cursor's calls SmartNavigation's SecureHelper wraps, held to a fight's end.

SimpleControllerBags = SimpleControllerBags or {}
local B = SimpleControllerBags

B.sections = {
	order = { "items" },
	title = { items = BAGSLOTTEXT or "Items" },
	of = function() return "items" end,
}
function B.Sections(s)
	B.sections = s
	if B.frame and B.frame.ready then B.frame:Layout() end
end

-- the cursor's calls SmartNavigation's SecureHelper wraps: refused to an addon
-- in a fight, so they wait for its end, the latest per frame
local owed = {}
local function later(key, fn)
	if not InCombatLockdown() then owed[key] = nil fn() return end
	local first = owed[key] == nil
	owed[key] = fn
	if first then
		SimpleController.AfterCombat(function()
			local f = owed[key]
			owed[key] = nil
			if f then f() end
		end)
	end
end
-- the cursor skips a frame, or stops on it again
function B.Ignore(frame, ignored)
	later(frame, function()
		if ignored then SmartNavigation_MarkFrameIgnored(frame) -- rules: ok waits out the fight (later)
		else SmartNavigation_ClearIgnoreStatus(frame) end -- rules: ok waits out the fight (later)
	end)
end
function B.Say(text) SimpleController.Say(text, "Bags") end
-- what the developers want to know and the player never needs told: each kind
-- with when it was last seen, in SimpleControllerBagsDB.notes through reloads
function B.Note(text)
	SimpleControllerBagsDB = SimpleControllerBagsDB or {}
	SimpleControllerBagsDB.notes = SimpleControllerBagsDB.notes or {}
	SimpleControllerBagsDB.notes[text] = time()
end
