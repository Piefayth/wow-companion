-- What the wheels' files share: a notice, waiting for a fight's end, the
-- controller's glyphs, the controller's focus left and given back, and the
-- key the player bound to an action, read from the pad.
local _, SW = ...

-- A line in the middle of the screen that fades: chat is Blizzard's frame.
local notice
function SW.Say(text)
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

local afterCombat = {}
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function()
	local queued = afterCombat
	afterCombat = {}
	for _, fn in ipairs(queued) do fn() end
end)
function SW.AfterCombat(fn)
	if InCombatLockdown() then afterCombat[#afterCombat + 1] = fn else fn() end
end

-- a pad button's picture for the controller in use, else its name
function SW.Glyph(key)
	local ok, atlas = pcall(InputIconTextureSetUtility.GetNormalActiveInputIconButtonTexture, key)
	if ok and type(atlas) == "string" and C_Texture.GetAtlasInfo(atlas) then
		return CreateAtlasMarkup(atlas, 22, 22)
	end
	return GetBindingText(key)
end

-- The controller's focus leaves the game window it is on, which stays open and
-- out of the focus cycle, so the bars work; ReturnFocus(frame) puts it back.
-- FrameHidden and FrameShown are the manager calls Blizzard wraps for insecure
-- callers, refused in a fight. Returns the window left, or nil.
local function manager() return GamepadMode and GamepadMode.FrameControlsManager end
function SW.LeaveFocus()
	local m = manager()
	local frame = m and m.isUIFocused and m.focusedFrame
	if not frame or InCombatLockdown() then return end
	if pcall(m.FrameHidden, m, frame) then return frame end -- rules: ok wrapped for addons, out of combat
end
function SW.ReturnFocus(frame)
	local m = manager()
	if not (m and frame and frame:IsShown()) or InCombatLockdown() then return end
	pcall(m.FrameShown, m, frame, false, true) -- rules: ok wrapped for addons, out of combat
end

-- The binding's buttons are read from the pad's state: a game window the
-- controller's cursor is in takes the binding. A modifier in a binding is the
-- button the game's setting makes it.
local EMULATED = { SHIFT = "GamePadEmulateShift", CTRL = "GamePadEmulateCtrl", ALT = "GamePadEmulateAlt" }
function SW.BoundDown(action)
	local key = GetBindingKey(action)
	if not key then return false end
	local ok, state = pcall(C_GamePad.GetDeviceMappedState)
	if not ok or type(state) ~= "table" or type(state.buttons) ~= "table" then return false end
	local down = {}
	for index, isDown in pairs(state.buttons) do
		-- a Lua array from 1; ButtonIndexToBinding counts from 0
		local name = isDown and C_GamePad.ButtonIndexToBinding(index - 1)
		if name then down[name] = true end
	end
	for part in key:gmatch("[^-]+") do
		if not down[EMULATED[part] and GetCVar(EMULATED[part]) or part] then return false end
	end
	return true
end
