-- The Companion window's pad, held only while the window has the controller's
-- focus and out of combat. L1 and R1 change tab, as Blizzard's tabbed windows do;
-- a page may set page.pad for the rest (the Chat tab's is here):
--   pad.step(dir)                  d-pad left and right
--   pad.scroll(pixels)             d-pad up and down, held
--   pad.square(), pad.squareLabel()
--   pad.first()                    the button the cursor goes to as the page comes up
-- L1 and R1 also pick a conversation with the talk button, so a tab changes on
-- their release, and only when no other button (minus too) was down in the hold.

local SCROLL_SPEED, SCROLL_TAP = 700, 24 -- pixels a second held, and at the press
local keys = CreateFrame("Frame")
local held, spoiled, bound, scrolling
local DIM = 0.35 -- a key's glyph while the window does not have the pad
local glyphs = {}

local function window() return WC.Companion.window() end

local chat = { pad = {
	step = function(dir)
		local list, view = WC.Conversations.list, WowCompanion_ViewSlot()
		for i, slot in ipairs(list) do
			if slot == view then return WowCompanion_SetConversation(list[(i - 1 + dir) % #list + 1]) end
		end
	end,
	scroll = function(pixels)
		local s = window().messages.scroll
		s:SetVerticalScroll(math.max(0, math.min(s:GetVerticalScrollRange(), s:GetVerticalScroll() + pixels)))
	end,
} }

local function page(w)
	local tab = w.currentTab or 1
	if tab == 1 then return chat end
	return w.pages and w.pages[tab]
end

-- any button but `key`; a stick's directions are movement, not presses
local function othersDown(key)
	local modifiers, bases = WC.Pad.State()
	if not modifiers then return false end
	for _, name in ipairs(modifiers) do
		if name ~= key and not name:find("^PAD[LR]STICK%u") then return true end
	end
	return next(bases) ~= nil
end

local function aim(w)
	local p = page(w)
	WC.AimCursor(w, p and p.pad and p.pad.first and p.pad.first() or w.Tabs[w.currentTab])
	WC.FocusArt.Sync()
end
function WC.Window.AimPage()
	local w = window()
	if w and WC.IsFocused(w) then aim(w) end
end

local function shoulder(name, key, dir)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		if down then
			held, spoiled = key, othersDown(key)
		elseif held == key then
			local tap = not spoiled and not othersDown(key)
			held = nil
			local w = window()
			if tap and w and WC.IsFocused(w) then
				w.SelectTab(w.currentTab + dir)
				aim(w)
			end
		end
	end)
end
shoulder("WCWindowTabPrev", "PADLSHOULDER", -1)
shoulder("WCWindowTabNext", "PADRSHOULDER", 1)

local function currentPad()
	local w = window()
	return w and page(w) and page(w).pad
end

local function pagePress(name, fn)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown")
	b:SetScript("OnClick", function()
		local pad = currentPad()
		if pad then fn(pad) end
	end)
end
pagePress("WCWindowViewPrev", function(pad) if pad.step then pad.step(-1) end end)
pagePress("WCWindowViewNext", function(pad) if pad.step then pad.step(1) end end)
pagePress("WCWindowSquare", function(pad) if pad.square then pad.square() end end)

local function scrollKey(name, dir)
	local b = CreateFrame("Button", name, UIParent)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetScript("OnClick", function(_, _, down)
		scrolling = down and dir or nil
		local pad = currentPad()
		if down and pad and pad.scroll then pad.scroll(dir * SCROLL_TAP) end
	end)
end
scrollKey("WCWindowScrollUp", -1)
scrollKey("WCWindowScrollDown", 1)

-- A key's glyph on the thing it changes (L1 and R1 on the end tabs, the d-pad on
-- a row of views): lit while the window holds the keys
function WC.Window.KeyGlyph(parent, key)
	local g = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	g:SetText(WowCompanion_Glyph(key))
	g:SetAlpha(bound and 1 or DIM)
	glyphs[#glyphs + 1] = g
	return g
end

-- The d-pad is all the page's: the cursor cannot move, so it is not drawn
-- (FocusArt.lua)
function WC.Window.PointerIdle()
	return bound and bound:find("s") and bound:find("v") and true or false
end

-- want: nil, or which of the page's keys to hold ("s" step, "v" scroll, "q" square)
local function bind(want)
	if want == bound then return end
	bound = want
	held, scrolling = nil, nil
	for _, g in ipairs(glyphs) do g:SetAlpha(want and 1 or DIM) end
	ClearOverrideBindings(keys)
	WC.FocusArt.Sync()
	if not want then return end
	-- L1 is the game's emulated Ctrl, so its press may arrive under either name
	SetOverrideBindingClick(keys, true, "PADLSHOULDER", "WCWindowTabPrev")
	SetOverrideBindingClick(keys, true, "CTRL-PADLSHOULDER", "WCWindowTabPrev")
	SetOverrideBindingClick(keys, true, "PADRSHOULDER", "WCWindowTabNext")
	if want:find("s") then
		SetOverrideBindingClick(keys, true, "PADDLEFT", "WCWindowViewPrev")
		SetOverrideBindingClick(keys, true, "PADDRIGHT", "WCWindowViewNext")
	end
	if want:find("v") then
		SetOverrideBindingClick(keys, true, "PADDUP", "WCWindowScrollUp")
		SetOverrideBindingClick(keys, true, "PADDDOWN", "WCWindowScrollDown")
	end
	if want:find("q") then SetOverrideBindingClick(keys, true, "PAD3", "WCWindowSquare") end
end

keys:SetScript("OnUpdate", function(_, dt)
	if held and othersDown(held) then spoiled = true end
	if InCombatLockdown() then return end
	local w = window()
	if not (w and WC.IsFocused(w)) or (WC.ConvMenu and WC.ConvMenu.Open()) then return bind(nil) end
	local p = page(w)
	local pad = p and p.pad
	bind("t" .. (pad and pad.step and "s" or "") .. (pad and pad.scroll and "v" or "") .. (pad and pad.square and "q" or ""))
	if scrolling and pad and pad.scroll then pad.scroll(scrolling * SCROLL_SPEED * dt) end
end)
-- the bindings go before the lockdown takes them out of reach
keys:RegisterEvent("PLAYER_REGEN_DISABLED")
keys:SetScript("OnEvent", function() bind(nil) end)

-- the legend's words for what these keys do on the page in view
function WC.Window.KeyPrompts(w, glyph)
	local out = {}
	local pad = page(w) and page(w).pad
	if pad and pad.scroll then out[#out + 1] = glyph("PADDUP") .. glyph("PADDDOWN") .. " Scroll" end
	local label = pad and pad.squareLabel and pad.squareLabel()
	if label then out[#out + 1] = glyph("PAD3") .. " " .. label end
	return out
end
