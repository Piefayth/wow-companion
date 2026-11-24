-- What the bars and the extra buttons share: the settings, the after-combat queue,
-- a notice, the eight keys of a gamepad bar, and the press look.
local _, CB = ...

-- Each bar's buttons in Blizzard's order: d-pad left, up, right, down; square,
-- triangle, circle, cross.
CB.KEYS = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" }
CB.PRESS_DROP = 2 -- Blizzard's PUSHED_BUTTON_ANCHOR_OFFSET; its addon may load after this one
CB.HOLD_TIME = 86400
CB.PROMPT_Y = -35 -- where Blizzard's XML puts each bar's trigger prompt

function CB.KeysText(keys, sep)
	local names = {}
	for i, key in ipairs(keys) do names[i] = GetBindingText(key) end
	return table.concat(names, sep or " + ")
end

-- Whether a source's eight slots hold nothing.
function CB.IsEmpty(source)
	for slot = source.first, source.first + 7 do
		if HasAction(slot) then return false end
	end
	return true
end

-- Blizzard's controller interface is on: everything here is built on its bars.
function CB.ControllerMode()
	return C_InputInterfaceStyle.GetCurrentStyle() == Enum.InputDeviceInterfaceType.Gamepad
end

-- Whether Blizzard's prompts have a picture for a key: the standard controller
-- buttons do; a paddle or a keyboard key does not, and a prompt given one fails.
function CB.HasPicture(key)
	local ok, textures = pcall(InputIconTextureSetUtility.GetActiveInputIconButtonTextures, key)
	return ok and textures ~= nil
end

-- A row by what the player holds: a chord's buttons, or the extra buttons.
function CB.RowName(row)
	return row.keys and CB.KeysText(row.keys) or "Extra buttons"
end

local afterCombat = {}
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_LOGIN")
local atLogin = {}
events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		SimpleControllerBarsDB = SimpleControllerBarsDB or {}
		-- where each row keeps its spells, laid out once per load (CB.Layout)
		CB.placed, CB.paged = CB.Layout(SimpleControllerBarsDB, CB.IsEmpty)
		for _, fn in ipairs(atLogin) do fn() end
		return
	end
	local queued = afterCombat
	afterCombat = {}
	for _, fn in ipairs(queued) do fn() end
end)

function CB.AtLogin(fn) atLogin[#atLogin + 1] = fn end

-- What our editor (Editor.lua) edits: each chord's and the extras' rows, added at login.
CB.editable = {}

-- Two slots' spells swapped (either may be empty).
function CB.Exchange(a, b)
	ClearCursor()
	if HasAction(a) then
		PickupAction(a)
		PlaceAction(b)
		if GetCursorInfo() then PlaceAction(a) end
	elseif HasAction(b) then
		PickupAction(b)
		PlaceAction(a)
	end
	ClearCursor()
end

function CB.AfterCombat(fn)
	if InCombatLockdown() then afterCombat[#afterCombat + 1] = fn else fn() end
end

-- A line in the middle of the screen that fades: chat is Blizzard's frame.
local notice
function CB.Say(text)
	if not notice then
		notice = CreateFrame("Frame", nil, UIParent)
		notice:SetSize(800, 40)
		notice:SetPoint("TOP", 0, -180)
		notice:SetFrameStrata("DIALOG")
		notice.text = notice:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
		notice.text:SetAllPoints()
		local fade = notice:CreateAnimationGroup()
		local out = fade:CreateAnimation("Alpha")
		out:SetFromAlpha(1)
		out:SetToAlpha(0)
		out:SetStartDelay(4)
		out:SetDuration(1)
		fade:SetScript("OnFinished", function() notice:Hide() end)
		notice.fade = fade
	end
	notice.text:SetText(text)
	notice:Show()
	notice.fade:Stop()
	notice.fade:Play()
end

-- A press looks like Blizzard's: the button drops by PRESS_DROP under its pushed
-- art, done from secure code so it works in a fight. A watch holds `center` (a
-- protected point on the bar) and `button<i>`/`cover<i>` for each button.
CB.PRESS = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if cover:IsShown() then return end
	cover:Show()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y - %d)
]]):format(CB.PRESS_DROP)

CB.RELEASE = ([[
	local i = ...
	local button, cover = self:GetFrameRef("button" .. i), self:GetFrameRef("cover" .. i)
	if not cover:IsShown() then return end
	cover:Hide()
	local point, _, relativePoint, x, y = button:GetPoint(1)
	button:ClearAllPoints()
	button:SetPoint(point, self:GetFrameRef("center"), relativePoint, x, y + %d)
]]):format(CB.PRESS_DROP)

-- Blizzard's pushed art over a button, shown by the secure press.
function CB.Cover(shown)
	local cover = CreateFrame("Frame", nil, shown, "SecureHandlerBaseTemplate")
	cover:SetFrameLevel(shown:GetFrameLevel() + 5)
	cover:SetAllPoints()
	local art = cover:CreateTexture(nil, "OVERLAY")
	art:SetAllPoints()
	art:SetAtlas(shown.PushedTexture:GetAtlas())
	cover:Hide()
	return cover
end

-- A watch for the press look on `bar`. Secure code may anchor only to an explicitly
-- protected frame, and the bar is protected only through its buttons: `center`
-- marks the bar's centre.
function CB.Watch(name, parent, bar)
	local watch = CreateFrame("Frame", name, parent, "SecureHandlerBaseTemplate")
	watch:SetSize(1, 1)
	watch:SetPoint("CENTER")
	local center = CreateFrame("Frame", nil, bar, "SecureHandlerBaseTemplate")
	center:SetSize(1, 1)
	center:SetPoint("CENTER")
	watch:SetFrameRef("center", center)
	watch:SetAttribute("cb-press", CB.PRESS)
	watch:SetAttribute("cb-release", CB.RELEASE)
	return watch, center
end

-- A frame of ours visible exactly while one of Blizzard's is: our bars and labels
-- live in it, never inside Blizzard's frames. It is never shown or hidden for them,
-- only made transparent: a frame shown or hidden in the middle of Blizzard's own work
-- runs our buttons' show and hide there (its action button template's, reading values
-- our code wrote), and Blizzard's work then runs tainted. Measured twice: our bars
-- inside the bind screen, then a mirror that showed and hid this box from Blizzard's
-- show and hide; both had entering Edit Action Bar refused its focus call (taint.log,
-- 2026-11-23). The alpha is set by a secure snippet on a bare frame inside Blizzard's,
-- as the chords' watchers are: no addon Lua runs there, and it works in a fight.
-- In the editor, one strata up (that of its own dialogs): its frame darkens the screen
-- with a texture of its own and rises to the top of its strata as it opens (toplevel),
-- over any box of ours there; its bars are inside it, so above. Blizzard's templates
-- fix their own strata (its bar's is LOW), so each frame put in such a box is lifted
-- too (CB.InBox).
local mirrors, lifted = {}, {}
function CB.InBox(frame, box)
	if lifted[box] then frame:SetFrameStrata(box:GetFrameStrata()) end
	return frame
end
-- a frame of ours whose template frames take its strata (CB.InBox): our editor's screen
function CB.Lift(box) lifted[box] = true end

-- The controller's focus leaves the game window it is on (the spellbook, its cursor),
-- which stays open, and comes back to it: FrameHidden and FrameShown, the manager
-- calls Blizzard wraps for insecure callers, refused in a fight. Returns the window.
local function manager() return GamepadMode and GamepadMode.FrameControlsManager end
function CB.LeaveFocus()
	local m = manager()
	local frame = m and m.isUIFocused and m.focusedFrame
	if not frame or InCombatLockdown() then return end
	if pcall(m.FrameHidden, m, frame) then return frame end -- rules: ok wrapped for addons, out of combat
end
function CB.ReturnFocus(frame)
	local m = manager()
	if not (m and frame and frame:IsShown()) or InCombatLockdown() then return end
	pcall(m.FrameShown, m, frame, false, true) -- rules: ok wrapped for addons, out of combat
end
function CB.Mirror(blizzard)
	if mirrors[blizzard] then return mirrors[blizzard] end
	local box = CreateFrame("Frame", nil, UIParent, "SecureHandlerBaseTemplate")
	local editor = GamepadActionBarEditFrame
	lifted[box] = editor ~= nil and blizzard == editor.PageUnit
	box:SetFrameStrata(lifted[box] and "DIALOG" or blizzard:GetFrameStrata())
	box:SetFrameLevel(blizzard:GetFrameLevel() + 10)
	box:SetSize(1, 1)
	box:SetPoint("CENTER")
	box:SetAlpha(blizzard:IsVisible() and 1 or 0)
	local proxy = CreateFrame("Frame", nil, blizzard, "SecureHandlerBaseTemplate")
	proxy:SetFrameRef("box", box)
	SecureHandlerWrapScript(proxy, "OnShow", proxy, [[ self:GetFrameRef("box"):SetAlpha(1) ]])
	SecureHandlerWrapScript(proxy, "OnHide", proxy, [[ self:GetFrameRef("box"):SetAlpha(0) ]])
	mirrors[blizzard] = box
	return box
end

-- The buttons to hold, under a bar of ours, in the bar's mirror box.
function CB.Prompt(template, keys, under, box)
	local prompt = CB.InBox(CreateFrame("Frame", nil, box, template), box)
	for i, key in ipairs(keys) do prompt:SetPromptInputIconKey(i, key) end
	prompt:SetUseDropShadow(true)
	prompt:RefreshInputPromptSize()
	prompt:SetPoint("CENTER", under, "CENTER", 0, CB.PROMPT_Y)
	-- drawn over the bar's buttons, never under them
	prompt:SetFrameLevel(under:GetFrameLevel() + 10)
	return prompt
end

-- A row's own offset from where it is put (the Layout page's sliders), per character.
function CB.Offset(row)
	local db = SimpleControllerBarsDB
	return db[row.setting .. "X"] or 0, db[row.setting .. "Y"] or 0
end

-- Whether our button labels show (the Layout settings), and whether each button shows
-- its button's glyph: Blizzard's own "Show Button Prompts" in Edit Mode, read.
function CB.ShowPrompts() return SimpleControllerBarsDB.prompts ~= false end
function CB.ButtonIcons(bar)
	if GamepadMainActionBarFrame and GamepadMainActionBarFrame.showButtonIcons then bar:ShowButtonIcons() else bar:HideButtonIcons() end
end

-- Laying out again after a Layout change: each part adds its own.
local relayouts = {}
function CB.OnRelayout(fn) relayouts[#relayouts + 1] = fn end
function CB.Relayout()
	CB.AfterCombat(function() for _, fn in ipairs(relayouts) do fn() end end)
end

-- Sized and placed against the bottom bar, as Blizzard's own bars are, then moved
-- by the row's own offset.
function CB.Put(bars, bar, x, y, row)
	if row then
		local dx, dy = CB.Offset(row)
		x, y = x + dx, y + dy
	end
	local bottom = bars.bottomBar
	local scale = bottom:GetEffectiveScale()
	bar:SetScale(scale / bar:GetParent():GetEffectiveScale())
	bar:ClearAllPoints()
	bar:SetPoint("CENTER", bottom, "CENTER", x, y)
end
