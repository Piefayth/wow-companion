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
down.buttonState = "PUSHED"
down.scripts.OnUpdate(down, 0.3)
local early = scroll:GetVerticalScroll()
down.scripts.OnUpdate(down, 0.2)
local repeated = scroll:GetVerticalScroll()
down.buttonState, down.over = "NORMAL", true
down.scripts.OnMouseUp(down, "LeftButton")
down.scripts.OnClick(down)
out.held = ("%s %s %s"):format(tostring(early == one), tostring(repeated > one), tostring(scroll:GetVerticalScroll() == repeated))
scroll:SetVerticalScroll(scroll.range)
out.bottom = ("%d %s"):format(scroll:GetVerticalScroll(), tostring(greyed(down)))
-- a hold let go off the arrow leaves no swallowed click behind
scroll:SetVerticalScroll(0)
down.scripts.OnMouseDown(down, "LeftButton")
down.buttonState = "PUSHED"
down.scripts.OnUpdate(down, 0.5)
down.buttonState, down.over = "NORMAL", false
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
local function tick() TICK(.1, true) end
local function press(k) _G[keys[k]]:GetScript("OnClick")() end
tick(); assert(keys.PADDLEFT and keys.PADDRIGHT and not keys.PAD3 and not keys.PAD4)
local ran = false
WC.Background(function() ran = true return true end)
press("PADDRIGHT"); assert(changes == 1)
tick(); assert(not ran, "background work ran on the bound Right press")
tick(); assert(ran, "queued work did not resume after Right")
press("PADDLEFT"); assert(changes == 0)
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
