"""Doors and commands with the mouse, on every tool page (python -I tools/guard.py tools/test_mouse_buttons.py; needs lupa).

A door (a place to go into) and a command (an act of the page: Scan, Take all, Post, Buy, Send) are
buttons, not things to select (the player, 2026-12-09: "the homepage of the counter has the list items
follow the 'entries are selectable' rule for mouse which doesn't make sense for those ... use the focus
highlight for hover on that page and show preview on hover because those things are buttons not
'objects'"). With the mouse, on every place of the Counter (at the house and at a mailbox), the
mailbox's places and Errands, each door and command painted is walked:
  - the pointer on it lights it with the lamp (the controller's focus highlight), never the faint hover
    light, and the pane shows it (its own panel: tool.hovered); the selection is untouched;
  - the pointer off it, it is unlit and the pane is the selection's again;
  - one click goes in (a door: its place, walked in turn, then left) or acts (a command: its press
    runs, through the secure surface over it where its press is protected), and it is never selected
    or left lit;
and a thing, clicked, is selected and stays lit with the pointer gone. Each walk must have met a door
or a command (one that met none would prove nothing), except Errands, whose rows are all things.
The Compendium's virtual rows (BookList.lua) use the same input rules: a door under the pointer takes the lamp and the
preview, leaves both as the pointer goes, is never selected (a right click neither), and one click
goes in.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim import compendium as sim_compendium  # noqa: E402
from wowsim import market as sim_market  # noqa: E402

WALK = r"""
local function fire(b, ev, ...)
	if b.scripts[ev] then b.scripts[ev](b, ...) end
	for _, h in ipairs(b.hooks and b.hooks[ev] or {}) do h(b, ...) end
end
-- MOUSE_WALK(tool, where, misses, settle) -> how many doors and commands it walked
function MOUSE_WALK(tool, where, misses, settle)
	WC.Mouse = function() return true end
	for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(true) end
	local acted
	-- every press's fn heard as it runs, whatever runs it (the row's click, the surface's macro)
	local heard = setmetatable({}, { __mode = "k" })
	local function hear(list)
		for _, it in ipairs(list or {}) do
			local p = it.action
			if p and p.fn and not heard[p] then
				local fn = p.fn
				p.fn = function(...) acted = true return fn(...) end
				heard[p] = true
			end
		end
	end
	local real = tool.Draw
	function tool:Draw(...)
		real(self, ...)
		hear(self.items)
		hear(self.fields)
	end
	local function draw()
		if settle then settle() end
		tool:Draw()
	end
	local function bad(here, why) misses[#misses + 1] = here .. ": " .. why end
	-- the frame the pointer is on for a row: the secure surface over it, where its press is protected
	local function target(row) return row.surface and row.surface:IsVisible() and row.surface or row end
	local function point(row, on)
		local b = target(row)
		HOVER = on and b or nil
		fire(b, on and "OnEnter" or "OnLeave")
		draw()
	end
	-- a left click as the game makes it: the press, then the release (a secure surface's macro run
	-- where it is the page's own, else said: the press's macro set is its act)
	local function click(row)
		local b = target(row)
		HOVER = b
		fire(b, "OnMouseDown", "LeftButton")
		if b == row then return fire(b, "OnClick", "LeftButton") end
		fire(b, "PreClick", "LeftButton", false)
		local text = b:GetAttribute("macrotext1")
		local own = text and text:match("^/run (WCTool%a+%b())$")
		if own then assert(loadstring(own))() elseif text and text ~= "" then acted = true end
		fire(b, "PostClick", "LeftButton", false)
	end
	local count, seen = 0, {}
	local function rows(list, form, here)
		local keys = {}
		for _, row in pairs(list.painted) do keys[#keys + 1] = row.entry.key end
		table.sort(keys)
		local thing
		for _, key in ipairs(keys) do
			draw()
			local row = list:RowOf(key)
			local it = row and row.entry
			local at = here .. " > " .. tostring(it and (it.name ~= "" and it.name or it.key))
			if it and it.kind == "thing" then thing = thing or key end
			if it and (it.kind == "door" or it.kind == "command") and WC.Row.IsStop(it) then
				count = count + 1
				local chosen, top = tool.chosen, tool:Top()
				if row.chosen then bad(at, "lit with the pointer away") end
				if chosen == key then bad(at, "selected") end
				point(row, true)
				row = list:RowOf(key)
				if not (row and row.chosen) then bad(at, "the pointer on it does not light it") end
				if row and row.hoverLight and row.hoverLight:IsShown() then bad(at, "the pointer on it takes the faint light") end
				if not form and tool.hovered ~= key then bad(at, "the pane is not its own under the pointer") end
				if tool.chosen ~= chosen then bad(at, "the pointer on it changed the selection") end
				point(row, false)
				row = list:RowOf(key)
				if row and row.chosen then bad(at, "still lit with the pointer gone") end
				if tool.hovered ~= nil then bad(at, "the pane still its own with the pointer gone") end
				acted = nil
				if row then click(row) end
				draw()
				if tool:Top() ~= top then
					if it.kind ~= "door" then bad(at, "a command went into a place") end
					local place = tool:Top()
					if not seen[place.id or place] then
						seen[place.id or place] = true
						rows(tool.list, false, at)
					end
					tool:Pop()
					draw()
				elseif it.kind == "door" then
					bad(at, "one click did not go in")
				elseif not acted then
					bad(at, "one click did not act")
				end
				HOVER = nil
				if tool:Top() == top then
					local after = list:RowOf(key)
					if tool.chosen == key then bad(at, "selected by its click") end
					if after and after.entry.key == key and after.chosen then bad(at, "left lit after its click") end
				end
			end
		end
		-- a thing, clicked, is selected and stays lit with the pointer gone
		if thing and not form then
			local row = list:RowOf(thing)
			click(row)
			draw()
			point(row, false)
			row = list:RowOf(thing)
			if tool.chosen ~= thing or not (row and row.chosen) then bad(here .. " > " .. thing, "a thing clicked is not selected and lit") end
			-- its form's commands (Sell's Post, a bid's Bid) are buttons too
			if tool.hasForm and tool:Top() and tool.formList then rows(tool.formList, true, here .. " > " .. thing) end
		end
	end
	draw()
	seen[tool:Top().id or tool:Top()] = true
	rows(tool.list, false, where)
	return count
end
"""

COUNTER = r"""
OPEN, MAILOPEN = "Horde", true
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
LOOK = { id = 4234, commodity = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 } }
BIDS_READ = { at = NOW - 120, rows = { { auctionID = 503, id = 2318, bid = 90, minBid = 95, mine = false } } }
OPEN_BIDS = { { auction = 503, id = 2318, total = 90, at = NOW - 300, house = "Horde" } }
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local n = MOUSE_WALK(WC.AuctionBuying.Tool(), "Counter", MISSES, function() if LOOK_ANSWER then LOOK_ANSWER() end end)
return table.concat(MISSES, "\n"), n
"""

MAIL = r"""
MAILOPEN, GOLD = true, 100000
WC.Mail.draft.to = "Bank Alt"
local tool = WC.ToolPage(PAGE, WC.MailPlaces.inbox, "Counter", { "INPUT_MODE", "MAIL_TAKE", "MAIL_SEND" }, {})
WC.AuctionBuying.Tool = function() return tool end
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local n = MOUSE_WALK(tool, "Inbox", MISSES, RUN_TIMERS)
tool:Push(WC.MailPlaces.send)
n = n + MOUSE_WALK(tool, "Send", MISSES, RUN_TIMERS)
return table.concat(MISSES, "\n"), n
"""

ERRANDS = r"""
TAB(PAGE)
TOOL.page.scroll:SetHeight(600)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local n = MOUSE_WALK(TOOL, "Errands", MISSES)
return table.concat(MISSES, "\n"), n
"""

COMPENDIUM = r"""
local C, p = HarvestChecklist, BOOKPAGE
local u, nav, rows = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav, WowCompanionCompendium.BookList
MOUSE = true
-- Home: its doors (Nearby, To do, Zones), its need tiles and its search field
p:Show(); WowCompanionCompendium.BookMode(#WowCompanionCompendium.BookModes)
local function frames(n)
	for _ = 1, n do
		TICK(0.6)
	end
end
local function fire(b, ev, ...) local f = b:GetScript(ev) if f then f(b, ...) end end
MenuUtil = { CreateContextMenu = function(_, build)
	build(nil, { CreateButton = function() end, CreateRadio = function() end, CreateTitle = function() end })
end }
frames(100)
local misses, doors = {}, 0
local keys = {}
for stop, b in pairs(rows.painted()) do
	if b.entry and WC.Row.PointerLit(b.entry) then keys[#keys + 1] = stop end
end
table.sort(keys)
for _, stop in ipairs(keys) do
	local b = rows.painted()[stop]
	local it = b.entry
	local here = "Compendium > " .. tostring(it.name or it.key)
	doors = doors + 1
	local sel = rows.selected()
	if b.isLit then misses[#misses + 1] = here .. ": lit with the pointer away" end
	fire(b, "OnEnter")
	if not b.isLit then misses[#misses + 1] = here .. ": the pointer on it does not light it" end
	if WowCompanionCompendium.BookList.shownStop() ~= stop then misses[#misses + 1] = here .. ": the preview is not its own under the pointer" end
	if rows.selected() ~= sel then misses[#misses + 1] = here .. ": the pointer on it changed the selection" end
	fire(b, "OnLeave")
	if b.isLit then misses[#misses + 1] = here .. ": still lit with the pointer gone" end
	if WowCompanionCompendium.BookList.shownStop() ~= rows.selected() then misses[#misses + 1] = here .. ": the preview still its own with the pointer gone" end
	fire(b, "OnMouseDown", "RightButton"); fire(b, "OnClick", "RightButton")
	if rows.selected() == stop then misses[#misses + 1] = here .. ": a right click selected it" end
end
-- one click on a door goes in
for stop, b in pairs(rows.painted()) do
	local it = b.entry
	if it and WC.Row.PointerLit(it) and it.dest and it.dest.place.kind ~= "link" then
		local depth = nav:Depth()
		fire(b, "OnEnter"); fire(b, "OnClick", "LeftButton"); frames(2)
		if nav:Depth() ~= depth + 1 then misses[#misses + 1] = "Compendium > " .. tostring(it.name) .. ": one click did not go in" end
		u.pop(); frames(2)
		break
	end
end
return table.concat(misses, "\n"), doors
"""


def main():
    walks = (("Counter", sim_market.load_counter, COUNTER, True),
             ("the mailbox", sim_market.load_mail, MAIL, True),
             ("Errands", sim_market.load_errands_route, ERRANDS, False),
             ("the Compendium", lambda: sim_compendium.setup(17, plant=True)[0], COMPENDIUM, True))
    misses = []
    for name, load, walk, buttons in walks:
        lua = load()
        lua.execute(WALK)
        got, n = lua.execute(walk)
        misses += [line for line in str(got or "").splitlines() if line]
        if buttons and not n:
            misses.append("%s: no door or command walked" % name)
    if misses:
        print("FAIL doors and commands with the mouse:\n  " + "\n  ".join(misses))
        return 1
    print("mouse buttons: every door and command on the Counter, the mailbox and the Compendium lights under the "
          "pointer with its pane, goes in or acts on one click and is never selected; a thing clicked stays lit")
    return 0


if __name__ == "__main__":
    sys.exit(main())
