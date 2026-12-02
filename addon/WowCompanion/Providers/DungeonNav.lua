-- Dungeon Maps Navigation (DungeonNav) on the controller: its window joins the
-- game's own focus cycle, so the cursor walks its buttons (levels, the dungeon
-- picker and its list, bosses, loot) and cross presses them; circle backs out:
-- the dungeon list, then the window. Nothing of the addon is replaced.
--
-- Its window is made at its first opening, by code we cannot hook, so it is
-- looked for each frame until it exists, and then never again.

-- While the window has the controller's focus, L3 and R3 zoom the map out and
-- in, a step at the press and on while held (its own mouse wheel, on its map's
-- one frame that both drags and wheels); Square fits the map to the window; and
-- the right stick moves the map while a shoulder is held: L1 pans, R1 turns and
-- tilts the 3D view. Unheld, the sticks walk and look as ever. The view is
-- DungeonNavView, which our copy of DungeonNav adds (player/tools/patch_dungeonnav.py).
local ZOOM_HELD = 0.15 -- seconds between steps while held
local PAN, TURN, TILT = 700, 1.6, 0.9 -- a full push's pixels, radians, tilt, a second
local DEAD = 0.15
local keys = CreateFrame("Frame")
local bound, zooming, wait, holding

local function rightStick()
	local ok, state = pcall(C_GamePad.GetDeviceMappedState, C_GamePad.GetActiveDeviceID())
	local stick = ok and state and state.sticks and state.sticks[2]
	if stick and stick.x and stick.y then return stick.x, stick.y end
	return 0, 0
end

-- the camera stick is the map's while a shoulder is held (Simple Controller
-- Wheels' taking of it, which leaves the walking stick alone)
local function takeCamera(on)
	if SimpleControllerRing then SimpleControllerRing.Take(keys, on) end
end

local function mapOf(frame)
	for _, child in ipairs({ frame:GetChildren() }) do
		if child:GetScript("OnMouseWheel") and child:GetScript("OnMouseDown") then return child end
	end
end

-- its dungeon list: the one other child that wheels (it scrolls) and does not drag
local function listOf(frame, map)
	for _, child in ipairs({ frame:GetChildren() }) do
		if child ~= map and child:GetScript("OnMouseWheel") then return child end
	end
end

local function hook(frame)
	local map = mapOf(frame)
	local list = listOf(frame, map)
	WC.MarkFocusable(frame)
	-- Circle backs out: the dungeon list if it is open, else the window. Its close
	-- button is not frame.CloseButton, which Circle would otherwise press; the
	-- handler SmartNavigation asks first, through a secure call.
	frame.SmartNavigationCloseHandler = function(self)
		if list and list:IsShown() then list:Hide() else self:Hide() end
		return true
	end
	frame:HookScript("OnHide", function(self) WC.FrameHidden(self) end)
	frame:HookScript("OnShow", function(self) WC.ReturnFocus(self) end)
	WC.ReturnFocus(frame)

	local function zoom(dir) map:GetScript("OnMouseWheel")(map, dir) end
	local function zoomKey(name, dir)
		local b = CreateFrame("Button", name, UIParent)
		b:RegisterForClicks("AnyDown", "AnyUp")
		b:SetScript("OnClick", function(_, _, down)
			zooming = down and dir or nil
			wait = ZOOM_HELD * 2
			if down then zoom(dir) end
		end)
	end
	zoomKey("WCDungeonNavZoomOut", -1)
	zoomKey("WCDungeonNavZoomIn", 1)
	local function holdKey(name, what)
		local b = CreateFrame("Button", name, UIParent)
		b:RegisterForClicks("AnyDown", "AnyUp")
		b:SetScript("OnClick", function(_, _, down)
			holding = down and what or nil
			takeCamera(holding ~= nil)
		end)
	end
	holdKey("WCDungeonNavPan", "pan")
	holdKey("WCDungeonNavTurn", "turn")
	local fit = CreateFrame("Button", "WCDungeonNavFit", UIParent)
	fit:RegisterForClicks("AnyDown")
	fit:SetScript("OnClick", function() if DungeonNavView then DungeonNavView.Fit() end end)

	local function bind(want)
		if want == bound then return end
		bound, zooming, holding = want, nil, nil
		takeCamera(false)
		ClearOverrideBindings(keys)
		if not want then return end
		SetOverrideBindingClick(keys, true, "PADLSTICK", "WCDungeonNavZoomOut")
		SetOverrideBindingClick(keys, true, "PADRSTICK", "WCDungeonNavZoomIn")
		SetOverrideBindingClick(keys, true, "PAD3", "WCDungeonNavFit")
		-- L1 is the game's emulated Ctrl, so its press may arrive under either name
		SetOverrideBindingClick(keys, true, "PADLSHOULDER", "WCDungeonNavPan")
		SetOverrideBindingClick(keys, true, "CTRL-PADLSHOULDER", "WCDungeonNavPan")
		SetOverrideBindingClick(keys, true, "PADRSHOULDER", "WCDungeonNavTurn")
		SetOverrideBindingClick(keys, true, "CTRL-PADRSHOULDER", "WCDungeonNavTurn")
	end
	keys:SetScript("OnUpdate", function(_, dt)
		if InCombatLockdown() then return end
		bind(WC.IsFocused(frame))
		if zooming then
			wait = wait - dt
			if wait <= 0 then
				wait = ZOOM_HELD
				zoom(zooming)
			end
		end
		if holding and DungeonNavView then
			local x, y = rightStick()
			if x * x + y * y > DEAD * DEAD then
				if holding == "pan" then
					-- the stick points where to look: the map moves the other way
					DungeonNavView.Pan(-x * PAN * dt, y * PAN * dt)
				else
					DungeonNavView.Turn(x * TURN * dt, -y * TILT * dt)
				end
			end
		end
	end)
	-- the bindings go before the lockdown takes them out of reach
	keys:RegisterEvent("PLAYER_REGEN_DISABLED")
	keys:SetScript("OnEvent", function() bind(false) end)
end

-- its link box (a Wowhead address to copy) is a popup: the cursor goes to it
local function hookUrlBox(box)
	WC.MarkFocusable(box)
	box.SmartNavigationCloseHandler = function(self)
		self:Hide()
		return true
	end
	box:HookScript("OnHide", function(self) WC.FrameHidden(self) end)
	box:HookScript("OnShow", function(self) WC.PopupShown(self) end)
	WC.PopupShown(box)
end

local look = CreateFrame("Frame")
look:Hide()
look:RegisterEvent("PLAYER_LOGIN")
look:SetScript("OnEvent", function(self) self:SetShown(C_AddOns.IsAddOnLoaded("DungeonNav")) end)
look:SetScript("OnUpdate", function(self)
	if not self.frame and DungeonNavFrame then
		self.frame = DungeonNavFrame
		hook(DungeonNavFrame)
	end
	if not self.box and DungeonNavUrlBox then
		self.box = DungeonNavUrlBox
		hookUrlBox(DungeonNavUrlBox)
	end
	if self.frame and self.box then self:Hide() end
end)
