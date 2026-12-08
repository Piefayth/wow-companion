-- Our window standing in for a Blizzard window that must stay shown while its place is open: the
-- auction house (AuctionHouse.lua) and the mailbox (Mailbox.lua). Their window closing closes the
-- place (its OnHide calls the game's close) and the game answers only while the place is open, so
-- theirs opens as it always does and stays shown for the visit, unseen, and ours stands in (the
-- bags' "kept" case, Simple Controller: Bags' Open.lua). Each step measured live at the auction
-- house on 2026-12-05, the player's hands on the pad (player/research/auction-replacement-plan-
-- 2026-12-05.md, section 7):
--   - ours shown a frame after theirs takes the controller's focus and keeps it;
--   - theirs unseen by an alpha animation of ours aimed at it (their alpha is no Lua state of
--     theirs), made unseen before it is ever shown (at our load, or as their load-on-demand addon
--     loads) and again as each visit ends, so it never draws a frame before ours stands in; seen
--     whenever ours does not stand in (a fight, the place not open to us);
--   - theirs out of the controller's cycle by the manager's own wrapped FrameHidden
--     (WC.OutOfCycle), asked at every opening: their show puts it back;
--   - ours where theirs is, by two attributes of our own panel: beside their frame the panel
--     manager lays ours in the next slot, past their width, and when ours does not fit there it
--     closes theirs, and so the place. An xoffset of minus their width and the manager's spacing
--     puts ours on their corner; a width of 1 always fits.
-- Ours is at least their size there (the window's AtLeast) and on their corner, so it lies over
-- their whole rectangle and takes every click a mouse would give their unseen frame. Nothing is
-- written into their frames.
-- Closing ours closes the place by the game's own call; Blizzard's handler then hides its frame.
-- The place closing closes ours when the place opened it. In a fight nothing of ours is asked:
-- Blizzard's window shows, and ours stands in when the fight ends if the place is still open.
-- With the agents off there is no Companion window: none of this runs.
--
-- WC.StandIn{ frame = fn() -> their frame, open = fn() -> whether the place is open (the game's
--   word), close = fn() (the game's own close), show = fn() (our tab shown at its home) } -> s
--   s.Opened() at the place's opening; s.Closed() at its closing; s.Standing() whether ours stands in
if not (WC.Companion and WC.Companion.window and WC.Companion.ShowTab) then return end

-- The controller's pointer is unseen from the opening until ours has stood in (the player, 2026-12-06:
-- "a flash of our custom controller cursor" on the first opening: the pointer drawn on theirs the frame
-- before ours took the focus): an animation of ours holding SmartNavigation.Pointer at alpha 0 (Simple
-- Controller's editor does the same) from the opening's event to the end of the next frame's stand-in,
-- stopped there on every way out, giving its alpha back: by then the manager has put the focus where it
-- will be (FrameShown focuses synchronously). Out of a fight only; with the mouse there is no pointer.
local hold
local function pointerSeen() if hold then hold:Stop() end end
local function pointerUnseen()
	local p = SmartNavigation and SmartNavigation.Pointer
	if not p or InCombatLockdown() or WC.Mouse() then return end
	if not hold then
		-- a shown frame of ours owns it (a hidden one's animations never play)
		hold = CreateFrame("Frame"):CreateAnimationGroup()
		hold:SetLooping("REPEAT")
		local a = hold:CreateAnimation("Alpha")
		a:SetTarget(p)
		a:SetFromAlpha(0)
		a:SetToAlpha(0)
		a:SetDuration(1)
	end
	hold:Play()
end

function WC.StandIn(def)
	local standing = false -- ours stands in for theirs now
	local opened = false   -- the place opened our window (so the place closing closes it)
	local hooked = false
	local asked = false    -- the place was asked to close (ours closed) and has not answered yet
	local s = {}

	-- their frame seen or unseen: two animations of ours aimed at it, each holding its alpha from its
	-- first frame (from and to the same: a fade from 1 drew theirs once), ending on it
	local fade
	local function seen(on)
		if not def.frame() then return end
		if not fade then
			fade = {}
			for key, to in pairs({ unseen = 0, seen = 1 }) do
				local group = CreateFrame("Frame"):CreateAnimationGroup()
				local a = group:CreateAnimation("Alpha")
				a:SetFromAlpha(to)
				a:SetToAlpha(to)
				a:SetDuration(0.01)
				a:SetTarget(def.frame())
				group:SetToFinalAlpha(true)
				fade[key] = group
			end
		end
		fade[on and "unseen" or "seen"]:Stop()
		fade[on and "seen" or "unseen"]:Play()
	end

	-- our panel beside theirs: on their corner and always fitting; nil, as it stands alone
	local function place(theirs)
		local w = WC.Companion.window()
		if theirs then
			local width = theirs:GetWidth() * theirs:GetScale()
			SetUIPanelAttribute(w, "xoffset", -(width + (GetUIPanelLayoutAttribute("PANEl_SPACING_X") or 0)))
			SetUIPanelAttribute(w, "width", 1)
			w.AtLeast(width, theirs:GetHeight() * theirs:GetScale())
		else
			SetUIPanelAttribute(w, "xoffset", nil)
			SetUIPanelAttribute(w, "width", nil)
			w.AtLeast()
		end
	end

	local function standIn()
		local theirs = def.frame()
		if standing or not (theirs and theirs:IsShown() and def.open()) then return end
		local w = WC.Companion.window()
		if not hooked then
			hooked = true
			-- ours closing closes the place: the game's own call, and Blizzard hides its frame itself
			w:HookScript("OnHide", function()
				if not standing or asked then return end
				asked = true
				def.close()
			end)
		end
		opened = not WC.PanelShown(w)
		place(theirs)
		def.show()
		-- open already: laid again, beside theirs
		if not opened then w:Hide() end
		WC.ShowPanel(w)
		standing = true
		seen(false)
		WC.OutOfCycle(theirs)
	end

	local function prime() if def.frame() and not standing then seen(false) end end

	-- combat while standing in: drop stand-in and reveal Blizzard's frame so closing ours
	-- in a fight never closes their place, then resume standing in once combat ends
	local combat = CreateFrame("Frame")
	combat:RegisterEvent("PLAYER_REGEN_DISABLED")
	combat:SetScript("OnEvent", function()
		pointerSeen()
		if not standing then return end
		local wasOpened = opened
		standing, asked = false, false
		seen(true)
		WC.AfterCombat(function()
			local theirs = def.frame()
			if theirs and theirs:IsShown() and def.open() then
				local ok, err = pcall(standIn)
				if standing and wasOpened then opened = true end
				if theirs:IsShown() and not standing then seen(true) end
				if not ok then geterrorhandler()(err) end
			else
				place(nil)
				prime()
			end
		end)
	end)

	-- Theirs is unseen before it is ever shown, so it never draws a frame before ours stands in (on the
	-- first opening after a reload it did: the player, 2026-12-06, "I thought we found a trick before").
	-- The bags' trick (Simple Controller: Bags' Open.lua): the animation is a frame of ours, so it plays
	-- while theirs is hidden and leaves its alpha at 0; it is played as their frame exists (at load, or as
	-- their load-on-demand addon loads) and again as ours gives way at each closing.
	if def.frame() then
		prime()
	else
		local loads = CreateFrame("Frame")
		loads:RegisterEvent("ADDON_LOADED")
		loads:SetScript("OnEvent", function()
			if not def.frame() then return end
			loads:UnregisterEvent("ADDON_LOADED")
			-- out of a fight (their load can come with an opening in one, where theirs must show)
			WC.AfterCombat(prime)
		end)
	end
	function s.Opened()
		-- in a fight theirs shows, seen at once (Blizzard's window then: the player's choice)
		if InCombatLockdown() then seen(true) end
		if not standing then pointerUnseen() end
		-- a frame on: Blizzard has shown and focused theirs by then, whichever heard the event first
		C_Timer.After(0, function()
			local theirs = def.frame()
			if not (theirs and theirs:IsShown()) then return pointerSeen() end
			-- a fight begun since: theirs seen, and the pointer
			if InCombatLockdown() then
				seen(true)
				pointerSeen()
			end
			WC.AfterCombat(function()
				local ok, err = pcall(standIn)
				pointerSeen()
				-- ours did not stand in (the place not open to us, or an error): theirs seen, never an
				-- unseen window holding the place open; the error still said
				if theirs:IsShown() and not standing then seen(true) end
				if not ok then geterrorhandler()(err) end
			end)
		end)
	end
	function s.Closed()
		local was, byPlace = standing, opened
		standing, opened, asked = false, false, false
		if not was then return WC.AfterCombat(prime) end
		WC.AfterCombat(function()
			place(nil)
			if byPlace then WC.HidePanel(WC.Companion.window()) end
			-- unseen again for the next opening (one seen in a fight left it whole)
			prime()
		end)
	end
	function s.Standing() return standing end
	return s
end
