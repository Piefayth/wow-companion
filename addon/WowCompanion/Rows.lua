-- Settings rows the controller reaches the way Blizzard's Settings do: each row
-- is one stop; while the cursor is on it, d-pad left and right change its
-- value (a slider steps, a dropdown cycles its choices); confirm opens a
-- dropdown's menu; up and down move between rows.
--
-- Nothing of ours runs from the navigation. A frame of our own polls which row
-- the cursor is on (its button's highlight is locked while it is the cursor's)
-- and binds left and right with override bindings of its own, set and cleared
-- out of combat only (cleared as a fight starts). The same poll lights the row
-- under the cursor or the mouse, in a fight too. The window's legend shows the
-- row's prompt (WC.RowPrompt).
--
--   WC.RowStop(button, step, prompt)  step(-1 | 1) changes the value (nil: a
--                                     row with nothing to step, left and right
--                                     do nothing); prompt is the legend's word
--                                     ("Adjust", "Change"); button.OnRowFocus(),
--                                     when set, runs as the cursor arrives;
--                                     button.OnRowLit(on), when set, as the
--                                     cursor or the mouse comes and goes
--   WC.RowPrompt(window)              the legend's prompt ({ key, words }) while a row in window
--                                     has the cursor, else nil (the mouse
--                                     clicks the row's own control)

local K = WC.Kept("Rows") -- kept across this file's second run (Startup.lua's WC.Kept)
K.rows = K.rows or {}
-- the row the left and right keys change now, or nil
K.keys = K.keys or CreateFrame("Frame", "WCRowKeys", UIParent)

local function focused()
	if WC.Mouse() then return end
	for _, row in ipairs(K.rows) do
		if row:IsVisible() and row:IsHighlightLocked() then return row end
	end
end

local function step(dir)
	local row = K.current
	if row and row.rowStep and not WC.InCombat() and not InCombatLockdown() and not WC.Mouse() and row:IsVisible() and row:IsHighlightLocked() then row.rowStep(dir) end
end
K.less = K.less or CreateFrame("Button", "WCRowLess", UIParent)
K.less:SetScript("OnClick", function() step(-1) end)
K.more = K.more or CreateFrame("Button", "WCRowMore", UIParent)
K.more:SetScript("OnClick", function() step(1) end)

local function bind(row)
	if row == K.current then return end
	if InCombatLockdown() then return end
	K.current = row
	if row and row.OnRowFocus then row.OnRowFocus() end
	WC.Keys("rows", row and { PADDLEFT = "WCRowLess", PADDRIGHT = "WCRowMore" } or nil)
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
	light(row or WC.Mouse() and K.entered and K.entered:IsVisible() and K.entered or nil)
	if not WC.InCombat() and not InCombatLockdown() then bind(row) end
end)
-- Release at Combat Activating (before lockdown); WCOverrideKeys clears securely on late lockdown too.
WC.Module("Rows"):On("COMBAT_CHANGED", function(inCombat)
	if inCombat then
		K.current = nil
		WC.Keys("rows", nil)
	end
end)

function WC.RowStop(button, step, prompt)
	button.rowStep, button.rowPrompt = step, prompt
	K.rows[#K.rows + 1] = button
	button:HookScript("OnEnter", function(self) K.entered = self end)
	button:HookScript("OnLeave", function(self) if K.entered == self then K.entered = nil end end)
	WC.MarkFocusable(button)
	return button
end

function WC.RowPrompt(window)
	local row = K.current
	if not (row and row.rowStep and window) or WC.Mouse() then return end
	local parent = row:GetParent()
	while parent and parent ~= window do parent = parent:GetParent() end
	if parent then
		return { "DIRPADHORIZONTAL", row.rowPrompt or "Change" }
	end
end
