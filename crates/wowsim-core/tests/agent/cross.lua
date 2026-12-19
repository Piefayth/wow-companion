-- Every state of the panel: the legend's cross is the act cross performs. Cross is pressed as the game
-- presses it (the window's secure cross button, its down and up edges, its macro run on the up edge).
local E = WC.Errands
local K = WC.Kept("Panels/Panel")
local problems = {}
local function bad(fmt, ...) problems[#problems + 1] = fmt:format(...) end
local function crossWords()
	for _, p in ipairs(WC.WindowKeys.KeyPrompts(WINDOW)) do
		if p[1] == "PAD1" then return p[2], p.cant end
	end
end
local function press()
	BUTTON_EVENT(WCWinCross, "LeftButton", true, true)
	BUTTON_EVENT(WCWinCross, "LeftButton", false, true)
end
local function where()
	return ("%s|%s|%s"):format(tostring(WC.Panel.Focused()), tostring(K.nav and K.nav:Depth()), tostring(K.built and K.built.address))
end

-- closed: no cross, and cross does nothing
WC.Panel.Close()
if crossWords() then bad("closed: cross says %s", crossWords()) end
press()
if WC.Panel.IsOpen() then bad("closed: cross opened the panel") end

LIST = {
	{ id = 1, text = "Cancel both Light Feather lots", place = { nearest = "auction" }, added = 0,
		done = { cancelled = { item = 17056, auctions = { 11 }, got = {} } } },
	{ id = 2, text = "Collect the 400 Light Feathers", place = { nearest = "mailbox" }, added = 0,
		done = { have = { item = 17056, count = 400, mail = "auction" } } },
	{ id = 3, text = "Post them", needs = { 1 }, place = { nearest = "auction" }, added = 0,
		done = { posted = { item = 17056, count = 4, each = 196, length = 2 } } },
}
E.List = function() return LIST end
E.Get = function(id) for _, e in ipairs(LIST) do if e.id == id then return e end end end
E.Pressing = function(e) PRESSING = e.id end
WC.Mail.Open = function() return true end
WC.Mail.CanCollect = function() return true end
WC.Mail.House = function() end
WC.Mail.Collect = function(pick)
	assert(WC.Pressing() and pick == WC.Mail.House)
	COLLECTED = COLLECTED + 1
end
PANEL({ title = "Penny tonight", sections = {
	{ kind = "list", label = "Errands", entries = { { to = "errand:1" }, { to = "errand:2" }, { to = "errand:3" },
		{ to = "item:8170", label = "Rugged Leather" }, { label = "Wave", macro = "/run WAVED = (WAVED or 0) + 1" } } } } })

-- open, Chat focused: Cross is FREE on Chat (no Cross-to-enter; L2/R2 focuses Panel)
FOCUS_LOG()
local words = crossWords()
if words ~= nil then bad("at Chat: cross says %s (must be free; L2/R2 focuses panel)", tostring(words)) end
press()
if WC.Panel.Focused() then bad("at Chat: cross moved focus into panel") end
FOCUS_PANEL()
if not WC.Panel.Focused() or K.nav:Depth() ~= 1 then bad("focusing panel did %s", where()) end

local function on(i)
	K.chosen = WC.Style.Ident(K.built.items, i)
	FOCUS_PANEL()
	return K.built.items[i]
end
-- a self-executing errand whose verb cannot act here (a cancel away from the house):
-- cross shows its greyed reason and does not navigate into an inner page
local it = on(1)
local w, cant = crossWords()
if not (w == "Not here" and cant) then bad("a greyed verb: cross says %s (cant %s)", tostring(w), tostring(cant)) end
press()
if K.nav:Depth() ~= 1 then bad("a greyed verb: cross navigated to %s", where()) end
local before = where()

-- a thing whose verb acts (a collect at the open mailbox): cross says its verb and presses it, its errand named
it = on(2)
w = crossWords()
if w ~= "Collect auction mail" then bad("a verb: cross says %s", tostring(w)) end
COLLECTED, PRESSING = 0, nil
press()
if COLLECTED ~= 1 or where() ~= before then bad("a verb: cross did %s, collected %s, pressing %s", where(), tostring(COLLECTED), tostring(PRESSING)) end

-- a waiting errand (after another errand): self-executing row has no nav dest and stays put
it = on(3)
w = crossWords()
if w ~= nil then bad("a waiting errand: cross says %s", tostring(w)) end
press()
if K.nav:Depth() ~= 1 then bad("a waiting errand: cross navigated to %s", where()) end

-- a door: cross says where it goes and goes there
it = on(4)
w = crossWords()
if w ~= it.name then bad("a door: cross says %s, the door is %s", tostring(w), tostring(it.name)) end
press()
if not (K.nav:Depth() == 2 and K.built.address == "item:8170") then bad("a door: cross did %s", where()) end
select(2, WC.Panel.Page()).circle()

-- a command: cross says it and runs its macro
it = on(5)
w = crossWords()
if w ~= "Wave" then bad("a command: cross says %s", tostring(w)) end
WAVED = 0
press()
if WAVED ~= 1 then bad("a command: cross ran its macro %s times", tostring(WAVED)) end

-- a secure act (a cancel's press at the house, as Errands.lua's state gives it there): cross says it, and it
-- runs inside the player's press on the up edge
local ran, PRESS
local state = E.State
E.State = function(e)
	if e.id == 1 and PRESS then
		return { need = "Do", words = "4 × 1s 96c", tone = "gold", verb = PRESS.words, press = PRESS, count = "0/1", facts = {} }
	end
	return state(e)
end
PRESS = { words = "Cancel 4 for 12c", secure = true, fn = function() ran = WC.Pressing() end }
on(1)
w = crossWords()
if w ~= "Cancel 4 for 12c" then bad("a secure act: cross says %s", tostring(w)) end
press()
if ran ~= true then bad("a secure act: ran %s, not inside the player's press", tostring(ran)) end
-- Errands are self-executing with a single interaction mode (never tap-to-navigate + hold):
-- a hold action executes directly on the errand row itself (no inner execution page), and a tap does nothing.
PRESS = { words = "Cancel 4 for 12c", secure = true, hold = WC.HOLD, fn = function() ran = "held" end }
local actIt = on(1)
if actIt.dest then bad("self-executing errand row must not have dest navigation") end
if crossWords() ~= "Cancel 4 for 12c" then bad("hold errand row did not expose its verb directly: %s", tostring(crossWords())) end
ran = nil
press()
if ran or K.nav:Depth() ~= 1 then bad("a hold: a tap acted or navigated (%s, %s)", tostring(ran), where()) end
BUTTON_EVENT(WCWinCross, "LeftButton", true, true)
NOW = NOW + 1
BUTTON_EVENT(WCWinCross, "LeftButton", false, true)
if ran ~= "held" then bad("a hold: held past its time, nothing ran") end

-- with the mouse, a thing's secure act is its verb at the panel's foot, clicked through its secure surface,
-- run inside the player's press
PRESS = { words = "Cancel 4 for 12c", secure = true, fn = function() ran = WC.Pressing() end }
MOUSE = true
WC.Panel.OnChoose(K.built.items[1])
local found
for _, b in ipairs(K.ui.dockButtons) do
	if b:IsShown() and b.action and b.action.label == "Cancel 4 for 12c" then found = b end
end
if not (found and found.surface) then bad("the mouse: no secure surface over the verb")
else
	ran = nil
	found.surface:Position() -- a frame passes: the surface stands over its verb
	for _, h in ipairs(found.surface.hooks.OnMouseDown or {}) do h(found.surface, "LeftButton") end
	BUTTON_EVENT(found.surface, "LeftButton", false, false)
	if ran ~= true then bad("the mouse: the verb ran %s, not inside the player's press", tostring(ran)) end
	PRESS = { words = "Free act", fn = function() ran = "free" end }
	WC.Panel.OnChoose(K.built.items[1])
	assert(found:IsEnabled() and found:GetText() == "Free act" and not found.surface:IsShown())
	found:Click("LeftButton", false)
	assert(ran == "free", "the reused dock button must run its ordinary action")
end
MOUSE = false

-- the tool pages' terms, on the panel as on them:
-- terms changed between cross's down and up: nothing runs
PRESS = { words = "Cancel 4 for 12c", secure = true, expect = "a", fn = function() ran = "stale" end }
on(1)
ran = nil
BUTTON_EVENT(WCWinCross, "LeftButton", true, true)
PRESS = { words = "Cancel 4 for 13c", secure = true, expect = "b", fn = function() ran = "stale" end }
BUTTON_EVENT(WCWinCross, "LeftButton", false, true)
if ran then bad("terms changed under cross: the press ran") end
-- with the mouse, terms changed between the press and its release: nothing runs
PRESS = { words = "Cancel 4 for 12c", secure = true, expect = "a", fn = function() ran = "stale" end }
MOUSE = true
WC.Panel.OnChoose(K.built.items[1])
found = nil
for _, b in ipairs(K.ui.dockButtons) do
	if b:IsShown() and b.action and b.action.label == "Cancel 4 for 12c" then found = b end
end
if not (found and found.surface) then bad("the mouse: no secure surface over the verb (stale)")
else
	ran = nil
	found.surface:Position()
	for _, h in ipairs(found.surface.hooks.OnMouseDown or {}) do h(found.surface, "LeftButton") end
	PRESS = { words = "Cancel 4 for 13c", secure = true, expect = "b", fn = function() ran = "stale" end }
	BUTTON_EVENT(found.surface, "LeftButton", false, false)
	if ran then bad("the mouse: terms changed under the click, the press ran") end
end
MOUSE = false
-- in a fight: a secure press is refused where it acts; cross arms nothing
PRESS = { words = "Cancel 4 for 12c", secure = true, fn = function() ran = "fight" end }
on(1)
COMBAT, ran = true, nil
if select(2, WC.Panel.Page()).crossDown() ~= nil then bad("a fight: cross armed a secure press") end
select(2, WC.Panel.Page()).crossUp()
if ran then bad("a fight: a secure press ran") end
COMBAT = false
E.State = state
return table.concat(problems, "\n")
