-- Forever Dungeon Routes on the controller: its window, menu list and dialogs
-- join the game's own focus cycle, so the cursor walks their buttons and cross
-- presses them. They are never UI panels, so the
-- window keeps the place and size the addon saved. Only post-hooks: nothing of
-- the addon is replaced.

local wired = {}

-- the cursor may stop here, and the manager hears however it closes
local function wire(frame)
	if wired[frame] then return end
	wired[frame] = true
	WC.MarkFocusable(frame)
	frame:HookScript("OnHide", function(self) WC.FrameHidden(self) end)
end

local function popup(frame)
	if not (frame and frame:IsShown()) then return end
	wire(frame)
	WC.PopupShown(frame)
end

-- a menu's rows are reused, so the cursor is put on the first live one
local function aimMenu()
	local list = _G.ForeverDungeonRoutesMenu
	if not (list and list:IsShown()) then return end
	popup(list)
	for _, row in ipairs(list.rows) do
		if row:IsShown() and row:IsEnabled() then return WC.AimCursor(list, row) end
	end
end

-- While the window itself has the controller's focus: square shows the stop
-- under the cursor on the map, L3 and R3 zoom out and in, a step at the press
-- and on while held.
local ZOOM_STEP, ZOOM_HELD = 1.25, 2 -- a press's factor, and a held second's
local keys = CreateFrame("Frame")
local bound, zooming, stop

local function zoom(DR, factor)
	local view = DR.MapView
	view:ZoomAt(view.frame:GetWidth() / 2, view.frame:GetHeight() / 2, factor)
end

local function bindKeys(DR)
	local jump = CreateFrame("Button", "WCDungeonRoutesJump", UIParent)
	jump:RegisterForClicks("AnyDown")
	jump:SetScript("OnClick", function()
		if stop then DR.Window:FocusStop(stop) end
	end)
	local function zoomKey(name, dir)
		local b = CreateFrame("Button", name, UIParent)
		b:RegisterForClicks("AnyDown", "AnyUp")
		b:SetScript("OnClick", function(_, _, down)
			zooming = down and dir or nil
			if down then zoom(DR, ZOOM_STEP ^ dir) end
		end)
	end
	zoomKey("WCDungeonRoutesZoomOut", -1)
	zoomKey("WCDungeonRoutesZoomIn", 1)

	local function hovered(index) stop = index end
	DR:On("HIGHLIGHT_STOP", hovered)
	DR:On("STOP_HOVER", hovered)

	local function bind(want)
		if want == bound then return end
		bound, zooming = want, nil
		ClearOverrideBindings(keys)
		if not want then return end
		SetOverrideBindingClick(keys, true, "PAD3", "WCDungeonRoutesJump")
		SetOverrideBindingClick(keys, true, "PADLSTICK", "WCDungeonRoutesZoomOut")
		SetOverrideBindingClick(keys, true, "PADRSTICK", "WCDungeonRoutesZoomIn")
	end
	keys:SetScript("OnUpdate", function(_, dt)
		if InCombatLockdown() then return end
		local frame = DR.Window:GetFrame()
		bind(frame and WC.IsFocused(frame) or false)
		if zooming then zoom(DR, ZOOM_HELD ^ (zooming * dt)) end
	end)
	-- the bindings go before the lockdown takes them out of reach
	keys:RegisterEvent("PLAYER_REGEN_DISABLED")
	keys:SetScript("OnEvent", function() bind(false) end)
end

local function hook(DR)
	bindKeys(DR)
	hooksecurefunc(DR.Window, "Open", function(window)
		local frame = window:GetFrame()
		wire(frame)
		WC.MarkIgnored(frame.Grip) -- it only drags
		WC.ShowPanel(frame) -- leaves the focus cycle as a fight begins
		WC.ReturnFocus(frame)
	end)
	hooksecurefunc(DR.Menu, "Open", aimMenu)
	hooksecurefunc(DR.Menu, "Pick", aimMenu)
	for _, ask in ipairs({ "AskLine", "ShowText", "AskText", "Confirm" }) do
		hooksecurefunc(DR.Dialog, ask, function() popup(_G.ForeverDungeonRoutesDialog) end)
	end
end

if ForeverDungeonRoutes then
	hook(ForeverDungeonRoutes)
else
	local wait = CreateFrame("Frame")
	wait:RegisterEvent("ADDON_LOADED")
	wait:SetScript("OnEvent", function(self, _, name)
		if name ~= "ForeverDungeonRoutes" then return end
		self:UnregisterAllEvents()
		hook(ForeverDungeonRoutes)
	end)
end
