-- Dungeon Maps Navigation (DungeonNav) on the controller: its window joins the
-- game's own focus cycle, so the cursor walks its buttons (levels, the dungeon
-- picker and its list, bosses, loot) and cross presses them; circle backs out:
-- the dungeon list, then the window. Nothing of the addon is replaced.
--
-- Its window is made at its first opening, by code we cannot hook, so it is
-- looked for each frame until it exists, and then never again.

-- While the window has the controller's focus, L3 and R3 zoom the map out and
-- in, a step at the press and on while held (its own mouse wheel, on its map's
-- one frame that both drags and wheels).
local ZOOM_HELD = 0.15 -- seconds between steps while held
local K = WC.Kept("Providers/DungeonNav") -- kept across this file's second run (Startup.lua's WC.Kept)
K.keys = K.keys or CreateFrame("Frame")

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

	local function zoom(dir)
		WC.Input()
		map:GetScript("OnMouseWheel")(map, dir)
	end
	local function repeatZoom(dt)
		if InCombatLockdown() or not WC.IsFocused(frame) then return WC.RepeatInput(repeatZoom, false) end
		K.wait = K.wait - dt
		if K.wait <= 0 then
			K.wait = ZOOM_HELD
			zoom(K.zooming)
		end
	end
	local function zoomKey(name, dir)
		local b = CreateFrame("Button", name, UIParent)
		b:RegisterForClicks("AnyDown", "AnyUp")
		b:SetScript("OnClick", function(_, _, down)
			if down then
				K.zooming, K.wait = dir, ZOOM_HELD * 2
				zoom(dir)
			else
				WC.Input()
			end
			WC.RepeatInput(repeatZoom, down)
		end)
	end
	zoomKey("WCDungeonNavZoomOut", -1)
	zoomKey("WCDungeonNavZoomIn", 1)

	local function bind(want)
		if want == K.bound then return end
		K.bound = want
		WC.RepeatInput(repeatZoom, false)
		ClearOverrideBindings(K.keys)
		if not want then return end
		SetOverrideBindingClick(K.keys, true, "PADLSTICK", "WCDungeonNavZoomOut")
		SetOverrideBindingClick(K.keys, true, "PADRSTICK", "WCDungeonNavZoomIn")
	end
	K.keys:SetScript("OnUpdate", function()
		if InCombatLockdown() then return end
		bind(WC.IsFocused(frame))
	end)
	-- the bindings go before the lockdown takes them out of reach
	K.keys:RegisterEvent("PLAYER_REGEN_DISABLED")
	K.keys:SetScript("OnEvent", function() bind(false) end)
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

if not K.look then
	K.look = CreateFrame("Frame")
	K.look:Hide()
end
K.look:RegisterEvent("PLAYER_LOGIN")
K.look:SetScript("OnEvent", function(self) self:SetShown(C_AddOns.IsAddOnLoaded("DungeonNav")) end)
K.look:SetScript("OnUpdate", function(self)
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
