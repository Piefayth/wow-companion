-- A wheel's bar slots show what its button uses on a tap now (SW.WheelShown: what it
-- used last, else its default; its icon and its count), on Blizzard's gamepad bars, its editor's, and the
-- suite's own. The macros are never changed for it: a macro changed from addon code has
-- the game refresh every gamepad bar inside the call, as ours, and those bars stayed
-- ours until a reload, refusing to change in the next fight (2026-11-24). Only the
-- button's icon texture and count text are set, which are art, not Lua state
-- (CLAUDE.md), and set again by post-hooks whenever Blizzard sets them (the count
-- otherwise follows the macro's old #showtooltip item), so its border, cooldown and
-- pressed look stay its own.
local events = WCWheel.icons
if not events then
	local _, SW = ...
	events = CreateFrame("Frame")
	WCWheel.icons = events
	events.hooked = {}
	-- Only the original addon load has the wheel's private namespace.
	function events.lookup(slot)
		local key = slot and SW.WheelOn(slot)
		if key then return SW.WheelShown(key) end
	end
end

function events.apply(button)
	if events.applying then return end
	local icon, count = events.lookup(button.slot or button.action)
	if not icon then return end
	events.applying = true
	button.icon:SetTexture(icon)
	button.Count:SetText(count or "")
	events.applying = nil
end

local function refresh(button)
	if not (button.icon and button.Count) then return end
	if not events.hooked[button] then
		events.hooked[button] = true
		local function again() events.apply(button) end
		hooksecurefunc(button.icon, "SetTexture", again)
		hooksecurefunc(button.Count, "SetText", again)
	end
	events.apply(button)
end

function events.refresh()
	for _, frame in ipairs({ GamepadMainActionBarFrame, GamepadActionBarEditFrame }) do
		local unit = frame and frame.PageUnit
		for _, bar in pairs(unit and unit.actionBars or {}) do
			if type(bar) == "table" and type(bar.actionButtons) == "table" then
				for _, button in ipairs(bar.actionButtons) do refresh(button) end
			end
		end
	end
	SimpleController.EachActionButton(refresh)
end

-- The irreversible hooks and pending timer dispatch to the current refresh.
if events:GetScript("OnEvent") then return end
local queued = false
local function refreshSoon()
	if queued then return end
	queued = true
	C_Timer.After(0, function()
		queued = false
		events.refresh()
	end)
end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED",
	"UPDATE_BONUS_ACTIONBAR", "UPDATE_SHAPESHIFT_FORM", "UPDATE_MACROS", "MODIFIER_STATE_CHANGED",
	"BAG_UPDATE_DELAYED" }) do
	events:RegisterEvent(event)
end
events:SetScript("OnEvent", refreshSoon)
-- a tap's use is kept on the ring as attributes (Wheel.lua's LOAD), in fights too
WCWheelRing:HookScript("OnAttributeChanged", function(_, name)
	if name:find("-last-", 1, true) or name:find("-default-", 1, true) then refreshSoon() end
end)
hooksecurefunc(WCWheel, "Rebuild", refreshSoon)
