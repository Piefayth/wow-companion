-- WowCompanion_Agent: the Companion window in a fight.
-- A secure button inside a frame makes that frame protected, and a protected
-- frame cannot be shown or hidden by an addon mid-fight. So the window's secure
-- buttons (the pages' Post and Buy) are stowed in a hidden holder as combat
-- begins (PLAYER_REGEN_DISABLED runs just before the lockdown, the last moment
-- protected frames can move), which leaves the window an ordinary frame: a tap
-- opens and closes it all fight long (out of the controller's focus, and stowed
-- when closed, until the fight ends: WC.ShowPanel, WC.HidePanel). They go back
-- when the fight ends.
local extraStowed = {}
local stash = CreateFrame("Frame", "WowCompanionStash", UIParent)
stash:Hide()
local combatNote
local function noteCombat(inCombat)
	local frame = WC.Companion.built()
	if not frame then return end
	if not combatNote then
		combatNote = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		combatNote:SetPoint("BOTTOM", frame, "BOTTOM", 0, 14)
		combatNote:SetText("In combat: reading only. Buttons come back when the fight ends.")
	end
	combatNote:SetShown(inCombat and true or false)
end
local stowWatch = CreateFrame("Frame")
stowWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
stowWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
stowWatch:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		local frame = WC.Companion.built()
		local function walk(f)
			for _, child in ipairs({ f:GetChildren() }) do
				if child:IsProtected() then
					local points = {}
					for i = 1, child:GetNumPoints() do points[i] = { child:GetPoint(i) } end
					local parent = child:GetParent()
					local ok = pcall(function()
						child:ClearAllPoints()
						child:SetParent(stash)
						child:SetPoint("CENTER")
					end)
					if ok then extraStowed[child] = { parent = parent, points = points } end
				else
					walk(child)
				end
			end
		end
		if frame then pcall(walk, frame) end
		noteCombat(true)
		return
	end
	for child, was in pairs(extraStowed) do
		pcall(function()
			child:SetParent(was.parent)
			child:ClearAllPoints()
			for _, pt in ipairs(was.points) do child:SetPoint(unpack(pt)) end
		end)
	end
	wipe(extraStowed)
	noteCombat(false)
end)
