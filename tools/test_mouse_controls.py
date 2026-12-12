"""The window's controls with the keyboard and mouse, as Blizzard's work (python -I tools/guard.py tools/test_mouse_controls.py;
needs lupa).

Loads the real Style.lua, ScrollBar.lua and SettingsPage.lua (Core), Status.lua and
CompanionSettings.lua (Link) on a stand-in of the game's frames (luagame.strict: a method no frame
has reads nil), and holds:
  - the scroll bar: an arrow at its end is greyed; an arrow held repeats, its release adding no step
    of its own; the thumb dragged follows the pointer; a click on the groove moves a view toward it;
  - a settings slider: its track pressed or dragged sets the value under the pointer, at its steps;
  - the minimap button and the addon drawer's entry are the Companion button's tap (WC.Tap.Fire: the
    Companion window, or the settings window with the agents off), and the button takes the left
    button's release alone;
  - a mouse button set as the talk button is named as Key Bindings names it (BUTTON6, never Button6);
  - Talk feedback offers rumble only with a controller to rumble.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")

GAME = r"""
local Region = {}
local function region(parent, kind)
	return setmetatable({ parent = parent, kind = kind, w = 200, h = 300, text = "", shown = true, scripts = {}, hooks = {},
		points = {}, attrs = {}, enabled = true, state = "NORMAL", level = 1 }, Region)
end
local methods = {
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end,
	GetFrameLevel = function(s) return s.level end, SetFrameLevel = function(s, l) s.level = l end,
	GetEffectiveScale = function() return 1 end,
	GetVerticalScroll = function(s) return s.vs or 0 end,
	SetVerticalScroll = function(s, v)
		s.vs = v
		for _, h in ipairs(s.hooks.OnVerticalScroll or {}) do h(s, v) end
	end,
	GetVerticalScrollRange = function(s) return s.range or 0 end,
	GetStringHeight = function() return 12 end, GetStringWidth = function(s) return #(s.text or "") * 6 end,
	GetText = function(s) return s.text end, SetText = function(s, t) s.text = t end,
	GetTop = function(s) return s.top or 300 end, GetLeft = function(s) return s.left or 0 end,
	SetPoint = function(s, ...) s.points[#s.points + 1] = { ... } end, ClearAllPoints = function(s) s.points = {} end,
	Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
	SetShown = function(s, on) s.shown = on and true or false end, IsShown = function(s) return s.shown end,
	IsVisible = function(s) return s.shown end,
	GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
	CreateTexture = function(s) return region(s, "Texture") end, CreateFontString = function(s) return region(s, "FontString") end,
	SetScript = function(s, k, f) s.scripts[k] = f end, GetScript = function(s, k) return s.scripts[k] end,
	HookScript = function(s, k, f) s.hooks[k] = s.hooks[k] or {} table.insert(s.hooks[k], f) end,
	SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
	SetEnabled = function(s, on) s.enabled = on and true or false end, IsEnabled = function(s) return s.enabled end,
	Enable = function(s) s.enabled = true end, Disable = function(s) s.enabled = false end,
	GetButtonState = function(s) return s.state end,
	SetNormalTexture = function(s, t) s.normal = t end,
	IsMouseOver = function(s) return s.over end,
	RegisterForClicks = function(s, ...) s.clicks = { ... } end,
	EnableMouse = function(s, on) s.mouse = on end,
}
Region.__index = function(s, k)
	if methods[k] then return methods[k] end
	if type(k) == "string" and (Widget(k) or (rawget(s, "template") and Known(k))) then return function() end end
end
FRAMES = {}
function CreateFrame(kind, name, parent, template)
	local f = region(parent, kind)
	f.template = template
	if name then _G[name] = f end
	-- Blizzard's slider with steppers keeps the value (SettingsPage's slider sets it)
	if template == "MinimalSliderWithSteppersTemplate" then
		function f:Init(v, lo, hi, steps) self.value, self.lo, self.hi, self.steps = v, lo, hi, steps end
		function f:SetValue(v) self.value = v SLID = v end
		function f:RegisterCallback() end
	end
	FRAMES[#FRAMES + 1] = f
	return f
end
function CreateFont(name) local f = region() _G[name] = f return f end
for _, font in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
	"GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2" }) do
	_G[font] = region()
end
UIParent = region()
Minimap = region()
GameTooltip = region()
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = 1 } }
CURSOR = { 0, 0 }
GetCursorPosition = function() return CURSOR[1], CURSOR[2] end
MOUSEDOWN = false
IsMouseButtonDown = function() return MOUSEDOWN end
InCombatLockdown = function() return false end
GetTime = function() return CLOCK or 0 end
C_Timer = { After = function() end }
hooksecurefunc = function() end
geterrorhandler = function() return function(e) error(e, 0) end end
CreateColor = function() return {} end
GetBindingAction = function() return "" end
RegisterStateDriver = function() end
ClearOverrideBindings = function() end
SetOverrideBindingClick = function() end
BUS = {}
TAPS = 0
WC = { 
	Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {} table.insert(BUS[ev], fn) end } end,
	Send = function() end, HasAtlas = function() return true end, Mouse = function() return true end,
	InCombat = function() return InCombatLockdown() end,
	Keys = function(_, map)
		if InCombatLockdown() then return end
		ClearOverrideBindings()
		for k, v in pairs(map or {}) do SetOverrideBindingClick(nil, true, k, v) end
	end,
	MarkFocusable = function() end, MarkIgnored = function(f) f.ignored = true end, RereadCursor = function() end,
	Safely = function(_, fn, ...) return fn(...) end, AfterCombat = function(f) f() end,
	Tap = { Fire = function() TAPS = TAPS + 1 end },
	ChatLink = function() return false end, SetCursorAnchor = function() end,
	Perf = { Wrap = function(_, fn) return fn end },
}
"""

CHECK = r"""
local out = {}
-- the scroll bar over a scroll of three views' range
local well, scroll = CreateFrame("Frame"), CreateFrame("ScrollFrame")
scroll.h, scroll.range = 100, 300
local column, up, down = WC.ScrollBar.Build(well, scroll, 0, 1)
column.h = 300
column.scripts.OnShow(column)
-- greyed by its art alone (enabling a button under the controller's cursor runs Blizzard's footer as ours)
local function greyed(b) return tostring(b.normal):find("Disabled") ~= nil and b:IsEnabled() end
out.ends = ("%s %s"):format(tostring(greyed(up)), tostring(greyed(down)))
down.scripts.OnClick(down)
local one = scroll:GetVerticalScroll()
out.clicked = ("%d %s"):format(one, tostring(greyed(up)))
-- held: the first step at the press's release, the repeats while it stays pushed
down.scripts.OnMouseDown(down, "LeftButton")
down.state = "PUSHED"
down.scripts.OnUpdate(down, 0.3)
local early = scroll:GetVerticalScroll()
down.scripts.OnUpdate(down, 0.2)
local repeated = scroll:GetVerticalScroll()
down.state, down.over = "NORMAL", true
down.scripts.OnMouseUp(down, "LeftButton")
down.scripts.OnClick(down)
out.held = ("%s %s %s"):format(tostring(early == one), tostring(repeated > one), tostring(scroll:GetVerticalScroll() == repeated))
scroll:SetVerticalScroll(scroll.range)
out.bottom = ("%d %s"):format(scroll:GetVerticalScroll(), tostring(greyed(down)))
-- a hold let go off the arrow leaves no swallowed click behind
scroll:SetVerticalScroll(0)
down.scripts.OnMouseDown(down, "LeftButton")
down.state = "PUSHED"
down.scripts.OnUpdate(down, 0.5)
down.state, down.over = "NORMAL", false
down.scripts.OnMouseUp(down, "LeftButton")
local was = scroll:GetVerticalScroll()
down.scripts.OnClick(down)
out.off_arrow = scroll:GetVerticalScroll() > was
-- the thumb dragged up 50 of the groove's travel: the scroll back by that share of the range
local thumb
for _, f in ipairs(FRAMES) do if f.parent == column and f.scripts.OnMouseDown and f.kind == "Frame" and f.h > 0 and f ~= up and f ~= down then
	if f.level == 8 then thumb = f end
end end
scroll:SetVerticalScroll(150)
CURSOR = { 0, 200 }
MOUSEDOWN = true
thumb.scripts.OnMouseDown(thumb, "LeftButton")
CURSOR = { 0, 250 }
thumb.scripts.OnUpdate(thumb)
MOUSEDOWN = false
thumb.scripts.OnUpdate(thumb)
local travel = column.h - 2 * 20.4 - thumb.h
out.dragged = math.floor(scroll:GetVerticalScroll() + 0.5) == math.floor(150 - 50 * 300 / travel + 0.5)
out.drag_let_go = thumb.scripts.OnUpdate == nil
-- a click on the groove under the thumb: a view down; over it: a view up
local track
for _, f in ipairs(FRAMES) do if f.parent == column and f.level == 6 and f.scripts.OnMouseDown then track = f end end
scroll:SetVerticalScroll(100)
thumb.top = 200
CURSOR = { 0, 100 }
track.scripts.OnMouseDown(track, "LeftButton")
local below = scroll:GetVerticalScroll()
CURSOR = { 0, 280 }
track.scripts.OnMouseDown(track, "LeftButton")
out.groove = ("%d %d"):format(below, scroll:GetVerticalScroll())
out.ignored = tostring(thumb.ignored) .. " " .. tostring(track.ignored)

-- a settings slider, 0 to 100 in 10 steps: its track pressed at the pointer
local value = 40
WC.SettingsPage.Add({ kind = "slider", section = "Test", order = 1, label = "Slide", text = "",
	min = 0, max = 100, steps = 10, get = function() return value end, set = function(v) value = v end })
WC.SettingsPage.ShowIn(CreateFrame("Frame"))
local face
for _, f in ipairs(FRAMES) do if f.mouse and f.scripts.OnMouseDown and f.ignored and f.h == 32 then face = f end end
out.slider_face = face ~= nil
if face then
	face.left = 0
	-- the track read where it stood at the press: moved under the pointer (a rescale) it reads the same
	local was_ = face.scripts.OnMouseDown
	face.scripts.OnMouseDown = function(self, b)
		was_(self, b)
		self.left = 500
	end
	-- the thumb's travel: INSET 24 and half the thumb (18) in from the face's left, CONTROL_W wide
	local room = face.w - 2 * 24 - 36
	CURSOR = { 24 + 18 + room * 0.71, 0 }
	MOUSEDOWN = true
	face.scripts.OnMouseDown(face, "LeftButton")
	local first = SLID
	CURSOR = { 24 + 18 + room * 0.2, 0 }
	face.scripts.OnUpdate(face)
	local dragged = SLID
	MOUSEDOWN = false
	face.scripts.OnUpdate(face)
	out.slider = ("%s %s %s"):format(tostring(first), tostring(dragged), tostring(face.scripts.OnUpdate == nil))
end
-- A setting's own control and the bound pad step share its value. A retained
-- highlight cannot keep that binding after switching input, leaving the row or entering combat.
local setting
for _, f in ipairs(FRAMES) do if f.rowStep then setting = f break end end
assert(setting)
local keys, changes, mouse, fight, locked = {}, 0, false, false, true
local wasMouse, wasCombat, wasInCombat = WC.Mouse, InCombatLockdown, WC.InCombat
WC.Mouse = function() return mouse end
InCombatLockdown = function() return fight end
WC.InCombat = function() return fight end
setting.IsVisible = function() return true end
setting.IsHighlightLocked = function() return locked end
setting.rowStep = function(dir) changes = changes + dir end
SetOverrideBindingClick = function(_, _, k, name) keys[k] = name end
ClearOverrideBindings = function() keys = {} end
local function tick() WCRowKeys:GetScript("OnUpdate")(WCRowKeys, .1) end
local function press(k) _G[keys[k]]:GetScript("OnClick")() end
tick(); assert(keys.PADDLEFT and keys.PADDRIGHT and not keys.PAD3 and not keys.PAD4)
press("PADDRIGHT"); press("PADDLEFT"); assert(changes == 0)
press("PADDRIGHT"); mouse = true; press("PADDRIGHT"); assert(changes == 1)
tick(); assert(not next(keys))
mouse = false; tick(); locked = false; press("PADDRIGHT"); assert(changes == 1)
locked = true; fight = true; press("PADDRIGHT"); assert(changes == 1)
fight = false
for _, fn in ipairs(BUS.COMBAT_CHANGED or {}) do fn(true) end
assert(not next(keys))
WC.Mouse, InCombatLockdown, WC.InCombat = wasMouse, wasCombat, wasInCombat
return out
"""

LINK_CHECK = r"""
local out = {}
-- Blizzard's AddOns entry opens the settings window, and a second press leaves it open
OPENED = 0
WC.ShowPanel = function() OPENED = OPENED + 1 end
WC.PanelShown = function() return OPENED > 0 end
WC.HidePanel = function() OPENED = -1 end
WC.Style.NoPortrait = function() end
WC.Style.Stone = function() end
WC.SettingsPage.Toggle(true)
WC.SettingsPage.Toggle(true)
out.addons_entry = OPENED
-- the minimap button and the drawer's entry
local button = _G.WowCompanionMinimapButton
button.scripts.OnClick(button, "LeftButton")
WowCompanion_OnCompartmentClick()
out.taps = TAPS
out.clicks = table.concat(button.clicks or {}, ",")
-- Talk feedback's choices, with a controller and without
local feedback
for _, r in ipairs(ROWS) do if r.label == "Talk feedback" then feedback = r end end
PAD = nil
out.no_pad = table.concat(feedback.options(), ",")
PAD = {}
out.pad = table.concat(feedback.options(), ",")
-- the talk button set to a mouse's sixth button: named as Key Bindings names it
local talk
for _, r in ipairs(ROWS) do if r.label == "Talk button" then talk = r end end
talk.onClick()
local firstStart = COMMANDS[#COMMANDS]
talk.onClick()
talk.onClick()
assert(firstStart ~= COMMANDS[#COMMANDS], "restarting the same row must give the capture a new identity")
for _, fn in ipairs(BUS.COMPANION_STATUS or {}) do fn({ binding = "5.2", settings = {} }) end
local capture = _G.WCBindCapture
capture.scripts.OnMouseDown(capture, "Button6")
out.bound = COMMANDS[#COMMANDS]
talk.onClick()
for _, fn in ipairs(BUS.COMPANION_STATUS or {}) do fn({ binding = "5.3", settings = {} }) end
capture.scripts.OnMouseDown(capture, "MiddleButton")
out.middle = COMMANDS[#COMMANDS]
-- a command the companion never reads (it is not running; the strip gives it up): the row says so,
-- never "Applying..." or "Waiting..." for ever (2026-12-09)
feedback.set("rumble")
local applying = feedback.text()
if DONES[#DONES] then DONES[#DONES](false) end
out.unread_value = applying:find("Applying", 1, true) and feedback.text() or ("never applying: " .. applying)
local l1
for _, r in ipairs(ROWS) do if type(r.label) == "function" and r.label() == "Two conversation" then l1 = r end end
l1.onClick()
local waiting = l1.button()
if DONES[#DONES] then DONES[#DONES](false) end
out.unread_bind = waiting .. " then " .. l1.button() .. ": " .. l1.text()
local config = {}
WC.Link.Settings = function() return config end
local count = 0
for _, row in ipairs(ROWS) do
	if row.section == "Live addon edits" then
		count = count + 1
		local slot = WC.Conversations.list[count]
		local key = "dev_load_" .. WC.Conversations.Wire(slot)
		config[key] = "off"
		assert(row.key == key and row.label() == WC.Conversations.Label(slot))
		assert(row.get() == "off" and table.concat(row.options(), ",") == "off,on")
		row.set("on")
		assert(COMMANDS[#COMMANDS] == "set " .. key .. " on")
		config[key] = "on"
		for _, fn in ipairs(BUS.COMPANION_STATUS) do fn({ settings = config }) end
		assert(row.get() == "on" and not row.text():find("Applying"))
	end
end
assert(count == #WC.Conversations.list)
return out
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    luagame.gate(lua)
    for name in ("Style.lua", "ScrollBar.lua", "Rows.lua", "SettingsPage.lua"):
        lua.execute(open(os.path.join(CORE, name), encoding="utf-8").read())
    o = lua.execute(CHECK)
    # Run the updated Pins files in a session which has already displayed the style picker.
    lua.execute("""
        WC.Saved = function() end
        WCPins = { RouteStyle = function() end, RouteDot = function() end, ROUTE_STYLES = {}, ROUTE_DOTS = {} }
        local function oldButton() LEGACY_READS = LEGACY_READS + 1 return "Pick" end
        LEGACY_READS = 0
        for _, name in ipairs({ "Route style", "Route dot size" }) do
            WC.SettingsPage.Add({ kind = "button", section = "Map", label = name, button = oldButton })
        end
        WC.SettingsPage.Add({ kind = "button", section = "Map", label = "Other", button = "Keep" })
        WC.SettingsPage.ShowIn(UIParent)
        assert(LEGACY_READS > 0)
        OLD_COUNT = WC.SettingsPage.Count()
    """)
    for name in ("Pins.lua", "Route.lua"):
        lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Pins", name), encoding="utf-8").read())
    lua.execute("""
        assert(WC.SettingsPage.Count() == OLD_COUNT - 2 + 1, "retired route rows survived dev-load")
        assert(not (WCPins.RouteStyle or WCPins.RouteDot or WCPins.ROUTE_STYLES or WCPins.ROUTE_DOTS))
        local before = LEGACY_READS
        WC.SettingsPage.Refresh()
        assert(LEGACY_READS == before, "refresh called a retired row")
    """)
    # Link's: the settings page's rows recorded, the companion's link and the pad stood in for
    lua.execute("ROWS = {} WC.SettingsPage.Add = function(r) ROWS[#ROWS + 1] = r end "
                "COMMANDS, DONES = {}, {} WowCompanion_Strip = { Command = function(c, done) COMMANDS[#COMMANDS + 1] = c DONES[#DONES + 1] = done or false end } "
                "WowCompanionLinkDB = {loads = 5} "
                "WC.Link = { Settings = function() return {} end, Binding = function(n) return n end, Mic = function() return true end, "
                "TalkKey = function() end, Heartbeat = function() end } "
                "WC.Pad = { State = function() return PAD end, Chord = function() return {} end }")
    for name in ("Conversations.lua", "Status.lua", "CompanionSettings.lua"):
        source = open(os.path.join(LINK, name), encoding="utf-8").read()
        if name == "Status.lua":
            source += """
local send, transitions = WC.Send, 0
WC.Send = function(event, heard)
    assert(event == "COMPANION_HEARD" and (WC.Link.Unheard() == nil) == heard)
    transitions = transitions + 1
end
show(true) show(true) show(false) show(true) show(false)
assert(transitions == 4)
WC.Send = send
"""
        lua.execute(source)
    k = lua.execute(LINK_CHECK)
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s: %r, wanted %r" % (name, got, expect))

    want("at the top, the up arrow's art greyed (still enabled) and the down one not", o["ends"], "true false")
    want("a click on the down arrow moves a view, the up arrow lit", o["clicked"], "75 false")
    want("a hold let go off its arrow: the next click steps", o["off_arrow"], True)
    want("an arrow held repeats after its wait, its release no step of its own", o["held"], "true true true")
    want("at the bottom the down arrow greyed", o["bottom"], "300 true")
    want("the thumb dragged follows the pointer", o["dragged"], True)
    want("the thumb let go stops following", o["drag_let_go"], True)
    want("a click on the groove moves a view toward it", o["groove"], "175 100")
    want("the thumb and the groove are no stops for the controller's cursor", o["ignored"], "true true")
    want("a settings slider's track takes the mouse", o["slider_face"], True)
    want("a slider's track pressed, then dragged, sets the value under the pointer at its steps, let go stops", o["slider"], "70 20 true")
    want("the minimap button and the drawer's entry are the Companion button's tap", k["taps"], 2)
    want("the minimap button takes the left button's release alone", k["clicks"], "LeftButtonUp")
    want("the AddOns entry opens the settings window and never closes it", k["addons_entry"], 1)
    want("with no controller, Talk feedback is beeps alone", k["no_pad"], "beep")
    want("with a controller, rumble is offered", k["pad"], "rumble,beep,both")
    want("a mouse's sixth button is named as Key Bindings names it", k["bound"], "bind talk 5.2 BUTTON6")
    want("the middle button is BUTTON3", k["middle"], "bind talk 5.3 BUTTON3")
    want("a setting the companion never read says so", k["unread_value"], "The companion did not read it.")
    want("a button set the companion never read says so", k["unread_bind"], "Waiting... then Not set: The companion did not read it.")
    for p in problems:
        print("FAIL " + p)
    if problems:
        return 1
    print("mouse controls: the scroll bar's arrows, thumb and groove, a slider's track, the minimap button, mouse button names, rumble only with a controller")
    return 0


if __name__ == "__main__":
    sys.exit(main())
