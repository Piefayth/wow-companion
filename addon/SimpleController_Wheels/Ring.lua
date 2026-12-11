-- The ring: one radial menu for every wheel (Wheel.lua's secure wheels, and WoW
-- Companion's chat wheel, through the global SimpleControllerRing). Our art in Forever's
-- radial style, eight slots or four (top first, clockwise), the right stick aiming, taken
-- while it is up (the camera stays put) and held a moment after it closes if
-- still pushed (so the camera does not swing); the left stick always walks.
-- Adapted from Improved Forever's Ring.lua by markg, MIT licence (see
-- LICENSE-ImprovedForever).
--
-- Only the look and the aim live here; what a slot does is its owner's (Wheel.lua's
-- secure buttons). Nothing here is secure, so it may be built on
-- a secure frame; it is built at load, out of combat.
--
--   local r = SimpleControllerRing.Build(frame, { prompts = { { key, text }, ... } })   frame: the
--                             owner's; prompts are the controller's own glyphs, under the wheel
--   r:Open(note, entries, four, names, title)  note: shown under the wheel while nothing is
--                             aimed at (nil: nothing); names: slots show their labels (true: in
--                             the look SimpleControllerRing.look names; a look's name: in that
--                             one; "placing": every slot's name, in a look that has them), else
--                             icons alone;
--                             title: the wheel's own name, for a look that shows it at rest;
--                             entries: up to SimpleControllerRing.PAGE of { label, icon,
--                             count, spellID, itemID }, or with `four` up to four
--                             (up, right, down, left) on the four-way art; each gets
--                             dx, dy, angle (its segment); count (text) shows on the icon as
--                             on a bar button, and a spell's or item's cooldown
--                             (the global one too) sweeps it while the ring is up
--   r:Aim(entries, sticky)    in the owner's OnUpdate: lights what the right
--                             stick points at, else `sticky`; returns it
--   r:Picked(entries)         the slot the right stick points at (the mouse's
--                             pointer, with the controller off), or nil
--   r:Pages(page, pages)      under the prompts, which page is open and the shoulders
--                             that flip it (nothing for a single page); an owner that
--                             pages opens the ring again with each page's entries
--   SimpleControllerRing.Direction(i, four)  slot i's segment: dx, dy, angle

local _, SW = ...
SimpleControllerRing = SimpleControllerRing or {}
local Ring = SimpleControllerRing
Ring.PAGE = 8
Ring.built = Ring.built or {} -- every ring built, for the cooldown events

local WIDTH, HEIGHT = 540, 541 -- Forever's GamepadRadial, measured by Improved Forever
local SCALE = 0.8 -- the wheel's body; the words under it stay full size
-- a wheel's own `scale` (Wheel.lua) replaces SCALE for it, everything on it growing together
Ring.SCALE, Ring.X, Ring.Y = SCALE, 312, 10
local UNDER_GAP = 10
-- Where the wheel's painted edge ends below its centre; the art has clear margin.
local EDGE = 221
local ICON_SIZE = 45 -- Blizzard's segment icon size
local PICK_SQ = 0.25
local RELEASE_SQ, RELEASE_MAX = 0.04, 0.5

-- Slot i sits in direction i, from the top, clockwise: eight on the cardinals and
-- diagonals, or four on the cardinals (a four-way wheel); a ring of three uses three.
function Ring.Direction(index, four)
	local angle = math.pi / 2 - (index - 1) * math.pi / (four and 2 or 4)
	return math.cos(angle), math.sin(angle), angle
end

-- Our art (tools/make_ring_art.py): one piece per wheel, at rest and lit, the top
-- one, turned into place for each direction.
local ART = "Interface\\AddOns\\SimpleController_Wheels\\Art\\"
local ART_SIZE, REACH, LABEL = 460, 147, 36
local NAMED_IN = 20
local HUB_SIZE = 128 -- Art\Hub.tga spans this much of the wheel (tools/make_ring_art.py, hub)
local GREYED = 0.3 -- a direction with nothing to choose

-- How a wheel with names shows them: R:Open's `names` picks one (true: Ring.look).
--   slice   where a slot's name sits: "blizzard" (Blizzard's radial's own anchors, the icon
--           drawn in towards the hub), "stack" (the icon and its name one group centred in
--           the slice: the name above the icon in the upper slices, under it in the rest),
--           nil (no names in the slices: the icons alone, at their usual reach)
--   font, tall, upper, rest, lit   a name's font, the height of its two lines, capitals,
--           its colour at rest and aimed at
--   only    only the slot aimed at shows its name
--   icon    the icons' size (else ICON_SIZE)
--   hub     a plate closes the hub and the name aimed at is written on it, large (the
--           wheel's own name at rest)
--   under   the name aimed at, under the wheel: "line" (below the prompts, as it was),
--           "first" (large, straight under the wheel, the prompts below it), nil (not there:
--           the line under the prompts shows only a note)
-- The colours are the Companion window's bronze (SimpleController_Keyboard/Style.lua).
local BRONZE, HEAD, WARM, FADED = { 0.78, 0.66, 0.45 }, { 0.93, 0.85, 0.68 }, { 1, 0.96, 0.86 }, { 0.59, 0.50, 0.36 }
local PLAIN = {} -- a wheel without names
Ring.LOOKS = {
	blizzard = { slice = "blizzard", font = "GameFontNormal", tall = 40, rest = { 1, 0.82, 0 }, lit = { 1, 1, 1 }, under = "line" },
	crown = { slice = "stack", font = "GameFontNormal", tall = 30, rest = BRONZE, lit = WARM },
	engraved = { slice = "stack", font = "GameFontNormalSmall", tall = 26, upper = true, rest = BRONZE, lit = WARM },
	hub = { icon = 52, hub = true },
	hubcap = { slice = "stack", font = "GameFontNormalSmall", tall = 26, upper = true, rest = FADED, lit = WARM, hub = true },
	lit = { slice = "stack", font = "GameFontNormal", tall = 30, rest = BRONZE, lit = WARM, only = true },
	under = { icon = 52, under = "first" },
}
Ring.look = "blizzard"
local function art(four, state)
	return ART .. (four and "Ring4-" or "Ring8-") .. state .. ".tga"
end

local function atlas(texture, name, fallback)
	if C_Texture.GetAtlasInfo(name) then
		texture:SetAtlas(name)
	elseif fallback then
		texture:SetColorTexture(unpack(fallback))
	end
end

local function rightStick()
	local ok, state = pcall(C_GamePad.GetDeviceMappedState, C_GamePad.GetActiveDeviceID())
	local stick = ok and state and state.sticks and state.sticks[2]
	if stick and stick.x and stick.y then return stick.x, stick.y end
end

-- Taking the camera stick and not the walking one. A frame that takes stick
-- events takes both sticks whatever its handler returns, and walking stopped
-- while a wheel was up (measured 2026-11-14). ConsolePort's way (Controller/
-- Radial.lua, Sebastian Lindfors, Artistic License 2.0): each frame the game
-- delivers the raw sticks (Left, Right) and then the twins it acts on
-- (Movement, Camera), in that order. A watcher that passes everything on sees
-- the raw ones; when the right stick is pushed it shows a blocker that takes
-- events, as soon as Movement has gone by, so the blocker eats only Camera,
-- and the frame's end hides it again. Show and Hide of these plain frames are
-- allowed in a fight; their propagation is set once, at load.
Ring.takers = Ring.takers or {}
local takers = Ring.takers
local blocker = Ring.blocker or CreateFrame("Frame")
blocker:SetFrameStrata("TOOLTIP")
local watcher = Ring.watcher or CreateFrame("Frame")
watcher:SetFrameStrata("BACKGROUND")
if blocker.EnableGamePadStick then
	blocker:SetPropagateKeyboardInput(false)
	blocker:EnableGamePadStick(true)
	blocker:SetScript("OnGamePadStick", function() end)
	watcher:SetPropagateKeyboardInput(true)
	watcher:EnableGamePadStick(true)
end
if not Ring.blocker then blocker:Hide() watcher:Hide() end
Ring.blocker, Ring.watcher = blocker, watcher
local leftSeen, armed = false, false
watcher:SetScript("OnGamePadStick", function(_, stick, x, y)
	if stick == "Left" then
		leftSeen = true
	elseif stick == "Right" then
		if (x ~= 0 or y ~= 0) and not blocker:IsShown() then
			-- the left stick's twin is still to come this frame: wait for it
			if leftSeen then armed = true else blocker:Show() end
		end
	elseif stick == "Movement" and armed then
		armed = false
		blocker:Show()
	end
end)
watcher:SetScript("OnUpdate", function()
	leftSeen, armed = false, false
	blocker:Hide()
end)
function Ring.Take(r, on)
	takers[r] = on or nil
	local any = next(takers) ~= nil
	watcher:SetShown(any)
	if not any then blocker:Hide() end
end

local R = Ring.methods or {}
Ring.methods = R
R.__index = R

function Ring.Build(frame, opts)
	opts = opts or {}
	local r = setmetatable({ frame = frame, slots = {} }, R)
	Ring.built[#Ring.built + 1] = r
	-- a child, so it ticks only while the ring is on screen
	local since = 0
	CreateFrame("Frame", nil, frame):SetScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since >= 0.1 then
			since = 0
			r:States()
		end
	end)
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetScale(SCALE)
	frame:SetPoint("CENTER", UIParent, "CENTER", Ring.X / SCALE, Ring.Y / SCALE) -- where the native radial sits
	frame:SetFrameStrata("DIALOG")

	-- While the ring is up, and a moment after it closes if the right stick is
	-- still pushed (so the camera does not swing round), the camera stick is
	-- taken and the walking stick is not (Take, below).
	local after = CreateFrame("Frame", nil, UIParent)
	after:Hide()
	after:SetScript("OnUpdate", function(self, elapsed)
		self.held = (self.held or 0) + elapsed
		local x, y = rightStick()
		if self.held >= RELEASE_MAX or not x or x * x + y * y <= RELEASE_SQ then
			self:Hide()
			Ring.Take(r, false)
		end
	end)
	frame:HookScript("OnShow", function()
		after:Hide()
		Ring.Take(r, true)
	end)
	frame:HookScript("OnHide", function()
		local x, y = rightStick()
		if x and x * x + y * y > RELEASE_SQ then
			after.held = 0
			after:Show()
		else
			Ring.Take(r, false)
		end
	end)

	-- a piece per direction, and the lit one over the picked
	r.pieces = {}
	for index = 1, Ring.PAGE do
		local piece = frame:CreateTexture(nil, "OVERLAY", nil, -3)
		piece:SetPoint("CENTER")
		piece:SetSize(ART_SIZE, ART_SIZE)
		r.pieces[index] = piece
	end
	r.litPiece = frame:CreateTexture(nil, "OVERLAY", nil, -2)
	r.litPiece:SetPoint("CENTER")
	r.litPiece:SetSize(ART_SIZE, ART_SIZE)
	r.litPiece:Hide()
	-- the hub's plate and the name on it (a look with `hub`)
	r.hub = frame:CreateTexture(nil, "OVERLAY", nil, -3)
	r.hub:SetTexture(ART .. "Hub.tga")
	r.hub:SetPoint("CENTER")
	r.hub:SetSize(HUB_SIZE, HUB_SIZE)
	r.hub:Hide()
	r.hubText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	r.hubText:SetPoint("CENTER")
	r.hubText:SetSize(92, 58) -- inside the plate's rim
	r.hubText:SetWordWrap(true)
	r.hubText:SetMaxLines(3)
	r.hubText:SetJustifyH("CENTER")
	r.hubText:SetJustifyV("MIDDLE")
	r.hubText:Hide()
	local under = CreateFrame("Frame", nil, frame)
	under:SetScale(1 / SCALE)
	under:SetSize(1, 1)
	r.under = under
	r.prompts = under:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	r.prompts:SetPoint("TOP")
	-- the page sits with the prompts, above what is aimed at (R:Pages)
	r.pageText = under:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	r.pageText:SetPoint("TOP", r.prompts, "BOTTOM", 0, -6)
	r.selected = under:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	r.selected:SetPoint("TOP", r.prompts, "BOTTOM", 0, -6)
	-- the name aimed at, large and first under the wheel (a look with under = "first")
	r.big = under:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	r.big:SetPoint("TOP")
	r.big:SetHeight(24)
	r.big:Hide()
	r.promptDefs = opts.prompts or {}

	for index = 1, Ring.PAGE do
		local slot = {}
		slot.icon = frame:CreateTexture(nil, "OVERLAY")
		slot.icon:SetSize(ICON_SIZE, ICON_SIZE)
		-- round: Blizzard's portrait circle mask, clamped to black outside so
		-- nothing past the circle shows (Blizzard_ArtifactPowerButton.xml)
		local mask = frame:CreateMaskTexture()
		mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetPoint("TOPLEFT", slot.icon, "TOPLEFT", 3, -3)
		mask:SetPoint("BOTTOMRIGHT", slot.icon, "BOTTOMRIGHT", -3, 3)
		slot.icon:AddMaskTexture(mask)
		-- the gamepad bar's own round frame over the icon, its size
		slot.border = frame:CreateTexture(nil, "OVERLAY", nil, 2)
		atlas(slot.border, "gamepad-actionbar-circleslot-border-normal")
		slot.border:SetAllPoints(slot.icon)
		slot.shadow = frame:CreateTexture(nil, "OVERLAY", nil, -1)
		atlas(slot.shadow, "gamepad-actionbar-circleslot-dropshadow")
		slot.shadow:SetPoint("TOPLEFT", slot.icon, "TOPLEFT", -4, 4)
		slot.shadow:SetPoint("BOTTOMRIGHT", slot.icon, "BOTTOMRIGHT", 4, -4)
		-- the bar button's own count: its font, bottom right of the icon
		-- the bar's own round cooldown swipe (Blizzard's gamepad bar and forms
		-- wheel), inside the round border
		slot.cooldown = CreateFrame("Cooldown", nil, frame, "CooldownFrameTemplate")
		slot.cooldown:SetAllPoints(mask)
		slot.cooldown:SetSwipeTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
		slot.cooldown:SetSwipeColor(0, 0, 0)
		slot.cooldown:SetDrawEdge(false)
		slot.count = frame:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		slot.count:SetDrawLayer("OVERLAY", 3) -- over the round border
		slot.count:SetJustifyH("RIGHT")
		slot.count:SetPoint("BOTTOMRIGHT", slot.icon, "BOTTOMRIGHT", 2, -2)
		slot.label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal") -- Blizzard's radial's font
		slot.label:SetSize(80, 40)
		slot.label:SetWordWrap(true)
		-- two lines at most, ending in "..." past that, inside its triangle
		slot.label:SetMaxLines(2)
		slot.label:SetJustifyH("CENTER")
		slot.label:SetJustifyV("MIDDLE")
		r.slots[index] = slot
	end
	return r
end

-- Read at each opening: the glyphs follow the controller in use.
local function promptText(defs)
	local parts = {}
	for i, def in ipairs(defs) do parts[i] = SW.Glyph(def[1]) .. " " .. def[2] end
	return table.concat(parts, "     ")
end

-- A slot's icon and name where the look puts them (frame units from the wheel's centre).
local function place(frame, slot, entry, look, four)
	local dx, dy = entry.dx, entry.dy
	local size = look.icon or ICON_SIZE
	slot.icon:SetSize(size, size)
	slot.icon:ClearAllPoints()
	slot.label:ClearAllPoints()
	if look.slice == "stack" then
		-- the slice is deep at the top and bottom, tall at the sides: the pair is stacked
		-- in each, the name on the icon's outer side (under it at the sides), so no name
		-- runs along a side slice into the rim or its icon
		local x, y, width
		if math.abs(dx) < 0.1 then
			x, y, width = 0, dy * (four and 120 or 124), four and 150 or 104
		elseif math.abs(dy) < 0.1 then
			x, y, width = dx * (four and 147 or 150), 12, four and 112 or 86
		else
			x, y, width = dx > 0 and 110 or -110, dy > 0 and 98 or -98, 84
		end
		slot.icon:SetPoint("CENTER", frame, "CENTER", x, y)
		slot.label:SetSize(width, look.tall)
		if dy > 0.1 then
			slot.label:SetJustifyV("BOTTOM")
			slot.label:SetPoint("BOTTOM", slot.icon, "TOP", 0, 4)
		else
			slot.label:SetJustifyV("TOP")
			slot.label:SetPoint("TOP", slot.icon, "BOTTOM", 0, -4)
		end
	elseif look.slice == "blizzard" then
		-- Blizzard's radial's layout (GamepadRadial.lua GetIconOffset and textAnchorData):
		-- the icon drawn 20 in towards the centre, its name 60 out beyond it along its
		-- direction (30 across, 45 up on a diagonal)
		local function out(d, other)
			if d > 0.1 then return math.abs(other) > 0.1 and 1 or 2 end
			if d < -0.1 then return math.abs(other) > 0.1 and -1 or -2 end
			return 0
		end
		local reach = REACH - NAMED_IN
		local lx, ly = out(dx, dy) * 30, out(dy, dx)
		ly = (math.abs(ly) == 1 and 45 or 30) * ly
		slot.icon:SetPoint("CENTER", frame, "CENTER", dx * reach, dy * reach)
		slot.label:SetSize(80, look.tall)
		slot.label:SetJustifyV("MIDDLE")
		slot.label:SetPoint("CENTER", slot.icon, "CENTER", lx, ly)
	else
		slot.icon:SetPoint("CENTER", frame, "CENTER", dx * REACH, dy * REACH)
		slot.label:SetPoint("CENTER", slot.icon, "CENTER", 0, dy > 0.1 and LABEL or -LABEL)
	end
	if look.slice then
		slot.label:SetFontObject(_G[look.font])
		local label = entry.label or ""
		-- capitals, but never through an escape (|T...|t, |c...|r)
		slot.label:SetText(look.upper and not label:find("|", 1, true) and label:upper() or label)
	end
end

-- The words under the wheel: the prompts, the page, then a line (the name aimed at in
-- Blizzard's look, else a note); a look with the name large puts that first.
function R:Under()
	local first = self.look ~= nil and self.look.under == "first"
	self.big:SetShown(first)
	self.prompts:ClearAllPoints()
	if first then self.prompts:SetPoint("TOP", self.big, "BOTTOM", 0, -6) else self.prompts:SetPoint("TOP") end
	self.selected:SetPoint("TOP", self.paged and self.pageText or self.prompts, "BOTTOM", 0, -6)
end

-- entries get their segment; the slots are laid out and the words under the art set
function R:Open(note, entries, four, names, title)
	self.note = note
	self.four = four
	self.title = title
	local look = PLAIN
	if names == "placing" then
		-- a wheel being filled shows every name: the chosen look when it names every slot
		look = Ring.LOOKS[Ring.look]
		if not (look and look.slice) or look.only then look = Ring.LOOKS.crown end
	elseif names then
		look = Ring.LOOKS[names] or Ring.LOOKS[Ring.look] or Ring.LOOKS.blizzard
	end
	self.look = look
	self:Under()
	self.hub:SetShown(look.hub == true)
	self.hubText:SetShown(look.hub == true)
	-- the controller's glyphs; with the keyboard and mouse the pointer aims, unprompted
	self.prompts:SetText(InputUtil.IsGamepadUIEnabled() and promptText(self.promptDefs) or "")
	self.under:ClearAllPoints()
	-- an anchor's offset is in the anchored frame's own scale, and `under` is 1 / SCALE
	self.under:SetPoint("TOP", self.frame, "CENTER", 0, -(EDGE + UNDER_GAP) * SCALE)
	-- each direction's piece, greyed where there is nothing to choose
	local count = four and 4 or Ring.PAGE
	for index, piece in ipairs(self.pieces) do
		piece:SetShown(index <= count)
		if index <= count then
			local _, _, angle = Ring.Direction(index, four)
			piece:SetTexture(art(four, "Rest"))
			piece:SetRotation(angle - math.pi / 2) -- the art's piece is the top one
			local entry = entries[index]
			piece:SetAlpha((entry and not entry.empty) and 1 or GREYED)
		end
	end
	self.litPiece:SetTexture(art(four, "Lit"))
	for index, slot in ipairs(self.slots) do
		local entry = entries[index]
		if entry then
			entry.dx, entry.dy, entry.angle = Ring.Direction(index, four)
			place(self.frame, slot, entry, look, four)
			slot.count:SetText(entry.count or "")
		end
		for _, part in ipairs({ slot.icon, slot.shadow, slot.border, slot.count }) do part:SetShown(entry ~= nil and not entry.empty) end
		-- a look that names only the slot aimed at shows it in Light
		slot.label:SetShown(look.slice ~= nil and not look.only and entry ~= nil and not entry.empty)
		slot.cooldown:Clear()
	end
	self.entries = entries
	self:Icons()
	self:Cooldowns()
	self:States()
	self.lit = false
	self:Light(nil, entries)
end

function R:Pages(page, pages)
	self.pageText:SetShown(pages > 1)
	self.paged = pages > 1
	self:Under()
	self.pageText:SetText(("%s  Page %d of %d  %s"):format(SW.Glyph("PADLSHOULDER"), page, pages, SW.Glyph("PADRSHOULDER")))
end

function R:Icons()
	for index, slot in ipairs(self.slots) do
		local entry = self.entries and self.entries[index]
		if entry then slot.icon:SetTexture(entry.icon or 134400) end
	end
end

-- Each slot's cooldown as its bar button would show it. In a fight a spell's
-- cooldown times are secret, which our code may not compare or pass to
-- SetCooldown (measured 2026-11-14); the game's duration object carries them
-- unread into the swipe, which clears itself when there is none. Item
-- cooldowns are not secret.
local function Apply(slot, entry)
	if entry.spellID then
		slot.cooldown:SetCooldownFromDurationObject(C_Spell.GetSpellCooldownDuration(entry.spellID, false), true)
	else
		local start, duration, enabled = C_Item.GetItemCooldown(entry.itemID)
		if enabled and duration and duration > 0 then slot.cooldown:SetCooldown(start, duration) else slot.cooldown:Clear() end
	end
end
function R:Cooldowns()
	for index, slot in ipairs(self.slots) do
		local entry = self.entries and self.entries[index]
		if entry and (entry.spellID or entry.itemID) then
			local ok, err = pcall(Apply, slot, entry)
			if not ok and not Ring.cooldownRefused then
				Ring.cooldownRefused = tostring(err)
				SW.Say("Wheel: the game kept a cooldown from the wheel (" .. Ring.cooldownRefused .. ")")
			end
		end
	end
end
Ring.cooldownEvents = Ring.cooldownEvents or CreateFrame("Frame")
local cooldownEvents = Ring.cooldownEvents
cooldownEvents:RegisterEvent("SPELL_UPDATE_COOLDOWN")
cooldownEvents:RegisterEvent("BAG_UPDATE_COOLDOWN")
cooldownEvents:SetScript("OnEvent", function()
	for _, r in ipairs(Ring.built) do
		if r.frame:IsVisible() then r:Cooldowns() end
	end
end)

-- What a slot stands for now: out of range, usable, short of mana. A macro counts
-- as the spell or item its conditionals pick.
local function State(entry)
	local macro = entry.attr == "macro" and entry.value
	local spell = entry.spellID or (entry.show and SecureCmdOptionParse(entry.show)) or (macro and GetMacroSpell(macro))
	if spell and spell ~= "" then
		local far = C_Spell.IsSpellInRange(spell) == false
		return far, C_Spell.IsSpellUsable(spell)
	end
	local item = entry.itemID or (macro and GetMacroItem(macro))
	if not item then return false, true, false end
	-- an item's range is refused to an addon in a fight (blocked, which pcall does
	-- not stop: "Interface action failed"), so a fight shows none
	if InCombatLockdown() or not UnitExists("target") then return false, C_Item.IsUsableItem(item) end
	local ok, inRange = pcall(C_Item.IsItemInRange, item, "target")
	return ok and inRange == false, C_Item.IsUsableItem(item)
end
-- Blizzard's icon colours, range first (CooldownViewer.lua, RefreshIconColor)
function R:States()
	for index, slot in ipairs(self.slots) do
		local entry = self.entries and self.entries[index]
		if entry and not entry.empty then
			local ok, far, usable, noMana = pcall(State, entry)
			if not ok then
				if not Ring.stateRefused then
					Ring.stateRefused = tostring(far)
					SW.Say("Wheel: the game kept a button's state from the wheel (" .. Ring.stateRefused .. ")")
				end
				slot.icon:SetVertexColor(1, 1, 1)
			elseif far then slot.icon:SetVertexColor(0.64, 0.15, 0.15)
			elseif usable then slot.icon:SetVertexColor(1, 1, 1)
			elseif noMana then slot.icon:SetVertexColor(0.5, 0.5, 1)
			else slot.icon:SetVertexColor(0.4, 0.4, 0.4) end
		end
	end
end

function R:Light(pick, entries)
	self.lit = pick
	local entry = pick and entries[pick]
	self.litPiece:SetShown(entry ~= nil)
	if entry then self.litPiece:SetRotation(entry.angle - math.pi / 2) end -- the art's lit piece is the top one
	local look = self.look or PLAIN
	-- the name aimed at (a gap has none)
	local name = entry and not entry.empty and entry.label ~= "" and entry.label or nil
	if look.hub then
		self.hubText:SetFontObject(name and GameFontNormalLarge or GameFontNormalMed3)
		self.hubText:SetTextColor(unpack(name and HEAD or BRONZE))
		self.hubText:SetText(name or self.title or "")
	end
	if look.under == "first" then
		self.big:SetTextColor(unpack(name and HEAD or BRONZE))
		self.big:SetText(name or self.title or "")
	end
	self.selected:SetText(look.under == "line" and name or self.note or "")
	for index, slot in ipairs(self.slots) do
		if look.slice then
			slot.label:SetTextColor(unpack(index == pick and look.lit or look.rest))
			if look.only then slot.label:SetShown(index == pick and name ~= nil) end
		end
		-- the picked one wears the bar's "selected" frame, as a focused button does
		atlas(slot.border, index == pick and "gamepad-actionbar-circleslot-border-selected"
			or "gamepad-actionbar-circleslot-border-normal")
	end
end

-- With the keyboard and mouse (WoW's Enable Controller off) the pointer aims: its
-- place from the wheel's centre, a slot's reach out being the stick pushed full
function R:Pointer()
	local cx, cy = self.frame:GetCenter()
	if not cx then return nil end
	local x, y = GetCursorPosition()
	local scale = self.frame:GetEffectiveScale()
	return (x / scale - cx) / REACH, (y / scale - cy) / REACH
end

function R:Picked(entries)
	local x, y
	if InputUtil.IsGamepadUIEnabled() then x, y = rightStick() else x, y = self:Pointer() end
	if not x or x * x + y * y < PICK_SQ then return nil end
	local best, bestDot
	for index, entry in ipairs(entries) do
		if entry.dx then
			local dot = x * entry.dx + y * entry.dy
			if not bestDot or dot > bestDot then best, bestDot = index, dot end
		end
	end
	return best
end

function R:Aim(entries, sticky)
	local pick = self:Picked(entries) or sticky
	if pick ~= self.lit then self:Light(pick, entries) end
	return pick
end
