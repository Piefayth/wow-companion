-- Settings rows for standalone WowCompanionSettings (dictation-only installs
-- and Options > AddOns): each row is one SmartNavigation stop; while the cursor
-- is on it, d-pad left and right change its value. Inside WowCompanionLog,
-- Settings runs on the Companion window's single-owner pad model and container-level
-- MarkIgnored hides these stops from SmartNavigation automatically.
--
--   WC.RowStop(button, step, prompt)  step(-1 | 1) changes the value (nil: a
--                                     row with nothing to step, left and right
--                                     do nothing); prompt is the legend's word
--                                     ("Adjust", "Change"); button.OnRowFocus(),
--                                     when set, runs as the cursor arrives;
--                                     button.OnRowLit(on), when set, as the
--                                     cursor or the mouse comes and goes
--   WC.RowPrompt(window)              the legend's prompt ({ key, words }) while a row in window
--                                     has the cursor, else nil

local K = WC.Kept("Rows") -- kept across this file's second run (Startup.lua's WC.Kept)
K.rows = K.rows or {}
K.keys = K.keys or CreateFrame("Frame", "WCRowKeys", UIParent)

-- Protected override owner for standalone WowCompanionSettings only: a [combat]
-- state driver clears bindings securely even if PLAYER_REGEN_DISABLED arrives locked.
local function ensureOwner()
	if K.owner then return K.owner end
	if InCombatLockdown() then return nil end
	local existing = _G.WCRowKeyOwner
	if existing then
		K.owner = existing
		return existing
	end
	local ok, owner = pcall(CreateFrame, "Frame", "WCRowKeyOwner", UIParent, "SecureHandlerStateTemplate")
	if ok and owner then
		owner:SetAttribute("_onstate-fight", [[
			if newstate == "combat" then self:ClearBindings() end
		]])
		RegisterStateDriver(owner, "fight", "[combat] combat; free")
		K.owner = owner
		return owner
	end
end
WC.AfterCombat(ensureOwner)

local function inCompanion(frame)
	local log = _G.WowCompanionLog
	if not log then return false end
	local p = frame
	while p do
		if p == log then return true end
		p = p.GetParent and p:GetParent() or nil
	end
	return false
end

local function focused()
	if WC.Mouse() then return end
	for _, row in ipairs(K.rows) do
		if row:IsVisible() and row:IsHighlightLocked() and not inCompanion(row) then return row end
	end
end

local function step(dir)
	local row = K.current
	if row and row.rowStep and not WC.InCombat() and not InCombatLockdown() and not WC.Mouse()
		and row:IsVisible() and row:IsHighlightLocked() and not inCompanion(row) then
		row.rowStep(dir)
	end
end
K.less = K.less or _G.WCRowLess or CreateFrame("Button", "WCRowLess", UIParent)
K.less:SetScript("OnClick", function() step(-1) end)
K.more = K.more or _G.WCRowMore or CreateFrame("Button", "WCRowMore", UIParent)
K.more:SetScript("OnClick", function() step(1) end)

local function clearKeys()
	local owner = K.owner
	if owner and not InCombatLockdown() then ClearOverrideBindings(owner) end
end

local function bind(row)
	if row == K.current then return end
	if InCombatLockdown() then return end
	K.current = row
	if row and row.OnRowFocus then row.OnRowFocus() end
	local owner = ensureOwner()
	if not owner then return end
	ClearOverrideBindings(owner)
	if row and not WC.InCombat() and not WC.Mouse() then
		SetOverrideBindingClick(owner, true, "PADDLEFT", "WCRowLess")
		SetOverrideBindingClick(owner, true, "PADDRIGHT", "WCRowMore")
	end
end

-- the cursor's row, else the one the mouse entered: entered, never where the
-- pointer happens to be (hidden on the pad, it rests over some row, which then
-- lit when the cursor left the page)
local function light(row)
	if row == K.lit then return end
	if K.lit and K.lit.OnRowLit then K.lit.OnRowLit(false) end
	K.lit = row
	if row and row.OnRowLit then row.OnRowLit(true) end
end

K.since = K.since or 0
K.keys:SetScript("OnUpdate", function(_, elapsed)
	K.since = K.since + elapsed
	if K.since < 0.05 then return end
	K.since = 0
	local row = focused()
	local hover = WC.Mouse() and K.entered and K.entered:IsVisible() and K.entered or nil
	light(row or hover)
	if not WC.InCombat() and not InCombatLockdown() then bind(row) end
end)

WC.Module("Rows"):On("COMBAT_CHANGED", function(inCombat)
	if inCombat then
		K.current = nil
		clearKeys()
	end
end)

function WC.RowStop(button, rowStep, prompt)
	button.rowStep, button.rowPrompt = rowStep, prompt
	K.rows[#K.rows + 1] = button
	button:HookScript("OnEnter", function(self) K.entered = self end)
	button:HookScript("OnLeave", function(self) if K.entered == self then K.entered = nil end end)
	WC.MarkFocusable(button)
	return button
end

function WC.RowPrompt(window)
	local row = K.current
	if not (row and row.rowStep and window) or WC.Mouse() or inCompanion(row) then return end
	local parent = row:GetParent()
	while parent and parent ~= window do parent = parent:GetParent() end
	if parent then
		return { "DIRPADHORIZONTAL", row.rowPrompt or "Change" }
	end
end
