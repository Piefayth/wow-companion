"""Cross as the player presses it, through the window's real bindings (WindowKeys.lua): the walk the
tool pages' tests share (tools/test_window_cross.py).

WindowKeys routes cross to what the page in view says (pad.crossButton, else its cross),
and the window's legend says what cross does (pad.prompts). The walk goes down every stop of a
place with the d-pad, one row of each kind (its kind, its press's shape, whether it is a door) at
a time, lets WindowKeys bind, presses the button cross is bound to as the game would (a secure
button's PreClick, its macro on the edge it acts on, PostClick; a held press held its time), and
holds: a row whose press is protected (secure, a macro, a hold) binds cross to its own secure
button, and whatever the legend promises for cross, cross does: the row's press runs (its fn, or
its macro is the one set), or its door goes in. A door or a form it opens is walked too, then left
by circle. A walk on a page whose focus a stand-in fakes proves nothing: the page sits in the
window's well, the window has the controller's focus (luagame.focus_lua). Every list drawn on the
way holds each row its own identity and one row lit (luagame.rows).
"""
import os

import luagame

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
KEYS = os.path.join(ROOT, "addon", "WowCompanion_Window", "WindowKeys.lua")
TAP = os.path.join(ROOT, "addon", "WowCompanion", "Tap.lua")

# the window's keys (WindowKeys.lua) on the stand-in: its bindings a table, its page the one given
STANDIN = r"""
WC.Window = WC.Window or {}
WC.Perf = WC.Perf or { Wrap = function(_, fn) return fn end }
WC.FocusArt = WC.FocusArt or { Sync = function() end }
WC.Pad = WC.Pad or { State = function() return nil, {} end }
WC.AimCursor = WC.AimCursor or function() end
WC.WindowStore = WC.WindowStore or {
	Built = function() return WINDOW end,
	Window = function() return WINDOW end,
	Panel = function() return nil end,
	PanelProvider = function() return nil end,
}
WC.Drawer = WC.Drawer or { Open = function() return false end, Close = function() end, CancelHold = function() end }
WC.Companion = WC.Companion or {}
WC.Companion.built = function() return WINDOW end
BOUND = {}
ClearOverrideBindings = function() BOUND = {} end
SetOverrideBindingClick = function(_, _, key, button) BOUND[key] = button end
GetBindingAction = function(key) return BOUND[key] and ("CLICK " .. BOUND[key] .. ":LeftButton") or "" end
SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or function() end
SecureHandlerWrapScript = SecureHandlerWrapScript or function() end
"""

WALK = r"""
-- Direction repeats have no frame callback while idle.
local KEYS = assert(WC.Kept("Window/Keys").keys)
function CROSS_TICK()
	if KEYS.scripts.OnUpdate then KEYS.scripts.OnUpdate(KEYS, 0.016) end
	WC.Motion.Step(.016)
end
local tick = CROSS_TICK
-- a script of a button's run as the game runs it, its hooks after (stand-ins that keep them apart)
function CROSS_SCRIPT(b, name, ...)
	if b.scripts[name] then b.scripts[name](b, ...) end
	for _, h in ipairs(b.hooks and b.hooks[name] or {}) do h(b, ...) end
end
local script = CROSS_SCRIPT

WALKED = {} -- every row the walk stood on: where, its shape, why it cannot act now
-- CROSS_WALK(tool, page, name, misses, settle): every place behind the tool's top, walked; misses, a
-- list of what went wrong, each with where; settle(), the world answering what the page asked of it
-- (the house's reads) before each stop is pressed
function CROSS_WALK(tool, page, name, misses, settle)
	local acted
	-- every press's fn heard as it runs, whatever runs it (a key's Lua, the secure button's macro
	-- through the gate, a hold's release), then run
	local heard = setmetatable({}, { __mode = "k" })
	local function hear(list)
		for _, it in ipairs(list or {}) do
			local p = it.action
			if p and p.fn and not heard[p] then
				local fn = p.fn
				p.fn = function(...)
					acted = "fn"
					return fn(...)
				end
				heard[p] = true
			end
		end
	end
	local draw = tool.Draw
	local said = {}
	function tool:Draw(...)
		draw(self, ...)
		hear(self.items)
		hear(self.fields)
		-- every list drawn: its rows each their own identity, one of them lit (luagame.rows)
		local where = name .. " > " .. tostring(self:Top().title)
		for _, bad in ipairs({ ROWS_LIST(self.list, where) or false, self.hasForm and ROWS_LIST(self.formList, where .. "'s form") or false }) do
			if bad and not said[bad] then
				said[bad] = true
				misses[#misses + 1] = bad
			end
		end
	end
	local seen = {}
	local function shape(it)
		local p = WC.Row.Action(it)
		local how = not p and "none" or p.hold and "hold" or p.secure and "secure" or p.macro and "macro" or p.fn and "fn" or "words"
		-- each door its own: what is behind it is walked
		return table.concat({ tostring(it.kind), how, it.dest and tostring(it.dest.place.id or it.dest.place.title) or "", tool.formFocus and "field" or "" }, "/")
	end
	local function promised()
		for _, p in ipairs(page.pad.prompts()) do
			if p[1] == "PAD1" and not p.dim then return p[2] end
		end
	end
	-- the button cross is bound to, pressed as the game presses it: the macro it runs is heard
	local function cross(press)
		local b = assert(_G[BOUND.PAD1], "cross bound to nothing")
		if b:GetAttribute("type") ~= "macro" then return b.scripts.OnClick(b, "LeftButton", true) end
		local function edge(down)
			script(b, "PreClick", "LeftButton", down)
			local text = b:GetAttribute("macrotext")
			local onDown = b:GetAttribute("useOnKeyDown") ~= false
			if text and text ~= "" and down == onDown then
				local own = text:match("^/run (WCWinPress%(%))$")
				if own then assert(loadstring(own))()
				else acted = acted or (press and text == press.macro and "macro") or ("a macro not its press's: " .. text) end
			end
			script(b, "PostClick", "LeftButton", down)
		end
		edge(true)
		-- a hold held its time: the game's clock past it as the key comes up
		local clock = GetTime
		if press and press.hold then
			local let = clock() + press.hold + 0.1
			GetTime = function() return let end
		end
		edge(false)
		GetTime = clock
	end
	local walk
	-- the stops of what the d-pad walks now (the place's rows, or a form's fields), top to bottom
	local function stops(where, depth)
		local done, last, same = {}, nil, 0
		for _ = 1, 400 do
			if settle then
				settle()
				tool:Draw()
			end
			tick()
			local it = tool:InputRow()
			if not it then break end
			-- the list's end: down no longer moves (a row of slots takes down to walk its own first)
			same = it.ident == last and same + 1 or 0
			if same > 16 then break end
			last = it.ident
			local sig = shape(it)
			if not done[sig] then
				done[sig] = true
				local here = where .. " > " .. tostring(it.name or it.key) .. " [" .. sig .. "]"
				WALKED[#WALKED + 1] = here .. (WC.Row.Cant(it) and (" cant " .. tostring(WC.Row.Cant(it))) or "")
				local press = WC.Row.Action(it)
				local want = "WCWinCross"
				if BOUND.PAD1 ~= want then
					misses[#misses + 1] = here .. ": cross bound to " .. tostring(BOUND.PAD1) .. ", wanted " .. want
				end
				local says = promised()
				if says and BOUND.PAD1 then
					acted = nil
					local top, form, deep = tool:Top(), tool.formFocus, tool.nav:Depth()
					-- out by circle to where this row stands: its place, in its form or not
					local function back()
						for _ = 1, 10 do
							if tool.nav:Depth() <= deep and not tool.formFocus == not form and not tool.editing then break end
							page.pad.circle()
							tool:Draw()
						end
					end
					cross(press)
					tool:Draw()
					if tool:Top() ~= top then
						if not seen[tool:Top().id or tool:Top().title] and depth < 4 then walk(here, depth + 1) end
						back()
					elseif tool.formFocus and not form then
						stops(here, depth + 1)
						back()
					elseif tool.editing then
						back()
					elseif type(acted) == "string" and acted:find("^a macro") then
						misses[#misses + 1] = here .. ": " .. acted
					elseif not acted then
						misses[#misses + 1] = here .. ": the legend says cross is " .. tostring(says) .. ", and cross did nothing"
					end
					-- back on this row (a press may have moved the cursor) to walk on from it
					if tool:Top() == top and not tool.formFocus == not form then
						if form then tool.formChosen = it.ident else tool.chosen = it.ident end
						tool:Draw()
					end
				end
			end
			page.pad.move(0, 1)
		end
	end
	function walk(where, depth)
		seen[tool:Top().id or tool:Top().title] = true
		tool:Draw()
		stops(where .. " > " .. tostring(tool:Top().title), depth)
	end
	walk(name, 1)
	tool.Draw = draw
end
"""


def load(lua):
    """WindowKeys and the walk into a tool page's test (the window, WINDOW, showing PAGE)."""
    lua.execute(STANDIN)
    lua.execute(open(TAP, encoding="utf-8").read())
    luagame.rows(lua)
    lua.execute(open(KEYS, encoding="utf-8").read())
    lua.execute(WALK)
