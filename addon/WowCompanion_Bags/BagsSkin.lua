-- The bags (2026-11-14): Blizzard's bag frame is the one window, in a fight
-- and out; ours is only what it looks like. The game's own focus cycle focuses
-- their frame (natively, in combat too), the cursor walks their real item
-- buttons and bag icons (GamepadBagBar: where their cursor starts, what the
-- shoulders jump between, what collapses a bag), and each of those is laid on
-- our cell for it (their other stops: below). Their frame is kept at alpha 0
-- (an animation of ours), so their buttons are pressed where ours are drawn,
-- and SmartNavigation, their tooltips and their menus all place themselves by
-- where the button is. Ours opens and closes with theirs.
--
-- Their buttons are pooled and dealt out afresh on every open, and laid out by
-- UpdateItemLayout, which every caller follows with UpdateContainerFrameAnchors:
-- a post-hook on that lays them on ours at once. Their buttons are not
-- protected, so this works in a fight too, the first open after a reload
-- included (2026-11-27; anchoring proxies to them, the way before, was wrapped
-- by SecureHelper and could not be done in one). When ours has no place for a
-- shown stop, their own layout is put back, as recorded the moment it ran.
--
-- Run by Bags.lua once our window is built (WC.BagsSkin).

local function start()
local blizz = ContainerFrameCombinedBags
local f = WCBags
if not (blizz and f) then return end

local fader = CreateFrame("Frame")
local function alphaGroup(to)
	local g = fader:CreateAnimationGroup()
	local a = g:CreateAnimation("Alpha")
	a:SetFromAlpha(1 - to)
	a:SetToAlpha(to)
	a:SetDuration(0.01)
	a:SetTarget(blizz)
	g:SetToFinalAlpha(true)
	return g
end
local hide, show = alphaGroup(0), alphaGroup(1)

-- Every stop the cursor can land on in their frame (Blizzard's own test,
-- SmartNavigation_CanFocusFrame and not ignored) is laid on something of ours,
-- or skipped: nothing of theirs is reachable unseen. What is there varies (the
-- locked backpack slots and their add-slots button only on an account without
-- an authenticator, the keyring with its setting, currency buttons when
-- watched), so the stops are walked every time.
local placed = {} -- their stop -> our frame it is laid on now
local theirs = {} -- their stop -> its points as their layout left them
local skipped = {} -- their stops the cursor skips: ours has its own way
local function skip(b, why)
	if skipped[b] then return end
	skipped[b] = why
	WC.MarkIgnored(b)
end
-- their add-slots button, drawn in the cell our layout keeps for it (f.addCell)
local addSlots = CreateFrame("Frame", nil, f)
addSlots:Hide()
local addIcon = addSlots:CreateTexture(nil, "OVERLAY")
addIcon:SetAtlas("Bags-icon-AddAuthenticator")
addIcon:SetSize(28, 28)
addIcon:SetPoint("CENTER")
local pooled = {}
local function eachStop(fn)
	wipe(pooled)
	if blizz.itemButtonPool then
		for b in blizz.itemButtonPool:EnumerateActive() do pooled[b] = true fn(b, true) end
	end
	local function walk(frame)
		for _, c in ipairs({ frame:GetChildren() }) do
			if not pooled[c] and not skipped[c] and not SmartNavigation_IsFrameIgnored(c) then
				if SmartNavigation_CanFocusFrame(c) then fn(c, false) end
				walk(c)
			end
		end
	end
	walk(blizz)
end
-- a bag icon their bags lay out (GamepadBagBar:GetBagButton over the bags shown)
local function shownBag(b)
	if not (GamepadBagBar and b:GetParent() == GamepadBagBar) then return false end
	for bag = STARTING_BAG_INDEX, ENDING_BAG_INDEX do
		if GamepadBagBar:GetBagButton(bag) == b then return true end
	end
	return false
end
-- where ours draws their stop b, or nil and why it has none
local function cellFor(b, item)
	if item then return f:SlotFor(b:GetBagID(), b:GetID()) end
	if b:GetParent() == GamepadBagBar then
		if shownBag(b) then return f:BagIconFor(b) end
		-- the keyring's icon, while the keyring is not shown (GetBagButton
		-- leaves it out): not in their layout either
		return nil, "a bag icon theirs does not lay out"
	end
	if b == blizz.AddSlotsButton then return f.addCell and f.addCell:IsShown() and f.addCell end
	if b == blizz.CloseButton then return nil, "close (circle closes)" end
	if b == blizz.PortraitButton then return nil, "bag settings (our triangle menu has sort)" end
	WC.Say(("bags: skipped a control of Blizzard's ours has no place for (%s)"):format(b:GetDebugName()))
	return nil, "unknown"
end
-- a collapsed bag's buttons are dealt but left out of their layout
-- (UpdateItemLayout), as ours leaves them out
local function collapsed(b, item)
	local icon = item and GamepadBagBar and GamepadBagBar:GetBagButton(b:GetBagID())
	return icon and icon.isCollapsed == true
end
-- their layout as it stands (a stop still on ours is not theirs)
local function record()
	eachStop(function(b)
		local _, rel = b:GetPoint(1)
		if rel == nil or rel ~= placed[b] then
			placed[b] = nil
			theirs[b] = rel and { b:GetPoint(1) } or nil
		end
	end)
end
local function layTheirs()
	for b in pairs(placed) do
		local pt = theirs[b]
		b:ClearAllPoints()
		if pt then b:SetPoint(unpack(pt)) end
	end
	wipe(placed)
end
-- every shown stop on its place in ours, and ours shown over theirs; when one
-- has no place, theirs shown as they are; returns why
local function lay()
	local cells, why = {}, nil
	eachStop(function(b, item)
		if not b:IsShown() or skipped[b] or collapsed(b, item) then return end
		local ours, skipWhy = cellFor(b, item)
		if ours then cells[b] = ours
		elseif skipWhy then skip(b, skipWhy)
		else why = why or ("%s has no place in ours"):format(b:GetDebugName()) end
	end)
	if why then layTheirs() else
		for b, ours in pairs(cells) do
			if select(2, b:GetPoint(1)) ~= ours or b:GetNumPoints() ~= 2 then
				b:ClearAllPoints()
				b:SetAllPoints(ours)
				placed[b] = ours
			end
		end
	end
	local a = blizz.AddSlotsButton
	addSlots:SetShown(a and placed[a] and true or false)
	if a and placed[a] then addSlots:SetAllPoints(placed[a]) end
	if not blizz:IsShown() then return end
	if why then
		show:Play()
		if f:IsShown() then f:Hide() end
	else
		hide:Play()
		if not f:IsShown() then f:Show() end
	end
	return why
end

local told -- the last why said, once per open
local function opened()
	if not blizz:IsShown() then return end
	local why = lay()
	-- Blizzard's grid navigation (SmartNavPanelInfoAdded) moves the way the cells
	-- look only when every short row is above every full one
	WC.MoveByDirection(blizz)
	if why and told ~= why then told = why WC.Say("bags: shown as Blizzard's, since " .. why) end
end
local function closed()
	if blizz:IsShown() then return end
	told = nil
	if f:IsShown() then f:Hide() end
end
-- their layout just ran (UpdateItemLayout, then this, in every caller): ours
-- takes the stops back before anything reads where they are
hooksecurefunc("UpdateContainerFrameAnchors", function()
	if not blizz:IsShown() then return end
	record()
	lay()
end)
EventRegistry:RegisterCallback("ContainerFrame.OpenBag", function() C_Timer.After(0, opened) end, "WCBagsSkin")
EventRegistry:RegisterCallback("ContainerFrame.CloseBag", function() C_Timer.After(0, closed) end, "WCBagsSkin")
-- the controller's focus marks Blizzard gives a window (the glow while it has
-- the focus, the trigger and focus-button hints at its foot while it is one
-- step away; FrameControlsManager:RefreshJumpHints) land on their frame, so
-- ours carries the same, from Blizzard's own templates, shown as theirs are
local marks = {}
do
	local glow = CreateFrame("Frame", nil, f, "FrameGlowTemplate")
	glow.layoutType = "Dialog" -- our rim is the dialog border: Blizzard's glow for it
	glow:OnLoad() -- again, under that layout
	glow:SetFrameLevel(f:GetFrameLevel() + 50) -- over the slots, as Blizzard lays it (505)
	marks.FrameGlow = glow
	for key, template in pairs({ LeftJumpHint = "FrameLeftJumpHintTemplate",
		RightJumpHint = "FrameRightJumpHintTemplate", FocusJumpHint = "FrameFocusJumpHintTemplate" }) do
		marks[key] = CreateFrame("Frame", nil, f, template)
	end
	for _, m in pairs(marks) do m:Hide() end
	-- and our highlight sits on the cell their cursor is on, so the two
	-- cannot part (read each frame: it lands on a bag icon as the bags open,
	-- which no event reports)
	local mirror, cur = CreateFrame("Frame", nil, f), nil
	mirror:SetScript("OnHide", function() cur = nil end)
	mirror:SetScript("OnUpdate", function()
		local b = SmartNavigation and SmartNavigation.currentButton
		if b ~= cur then
			cur = b
			local p = b and placed[b]
			if p and b.GetBagID and b:GetParent() ~= GamepadBagBar then f:Mark(p, b:GetBagID(), b:GetID())
			else f:Mark(p) end
		end
		for key, m in pairs(marks) do
			local theirs = blizz[key]
			local on = theirs and theirs:IsShown() or false
			if m:IsShown() ~= on then m:SetShown(on) end
		end
	end)
end
-- a bag collapsed or opened on their bag icon (Gamepad_ToggleCollapseBag)
-- deals their buttons out again: ours follows
hooksecurefunc("ContainerFrame_GenerateFrame", function(frame)
	if frame == blizz then C_Timer.After(0, function() if blizz:IsShown() then f:Layout() end end) end
end)
-- our layout changed (a sort, a section moving): their stops follow
hooksecurefunc(f, "Layout", function() if blizz:IsShown() then lay() end end)
-- their stops that ours skips (close, settings) exist from the start: left
-- out of the cursor's reach now, since that waits out a fight
local function icons()
	if InCombatLockdown() or not (InputUtil and InputUtil.IsGamepadUIEnabled()) then return end
	lay()
	return true
end
if not (IsLoggedIn() and icons()) then
	local early = CreateFrame("Frame")
	early:RegisterEvent("PLAYER_ENTERING_WORLD")
	early:RegisterEvent("PLAYER_REGEN_ENABLED")
	early:SetScript("OnEvent", function(self) if icons() then self:UnregisterAllEvents() end end)
end
hide:Play()
end
WC.BagsSkin = start
