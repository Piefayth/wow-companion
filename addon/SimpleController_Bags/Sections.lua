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

local sections = {
	order = { "items" },
	title = { items = BAGSLOTTEXT or "Items" },
	of = function() return "items" end,
}
local onLayout
function B.CurrentSections() return sections end
function B.OnLayout(fn) onLayout = fn end
function B.Sections(s)
	sections = s
	if onLayout then onLayout() end
end

-- the cursor's calls SmartNavigation's SecureHelper wraps: refused to an addon
function B.Say(text) SimpleController.Say(text, "Bags") end
