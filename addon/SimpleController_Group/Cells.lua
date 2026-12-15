-- Every frame the group frames use, made once at login out of a fight, never after:
-- two holders whose visibility is a state driver (party, raid), 45 secure unit buttons on
-- fixed tokens with RegisterUnitWatch, and each cell's parts. Nothing moves or is decided
-- by our code in a fight.
local _, G = ...

local built, auraErr, party, raid = false, false, nil, nil
local cells, byUnit = {}, {}

function G.Built() return built end
function G.Cells() return cells end
function G.CellsByUnit(unit) return byUnit[unit] end
function G.Holders() return party, raid end

local BACKDROP = { bgFile = 'Interface/Tooltips/UI-Tooltip-Background',
	edgeFile = 'Interface/Tooltips/UI-Tooltip-Border', edgeSize = 12,
	insets = { left = 3, right = 3, top = 3, bottom = 3 } }
-- the suite's bar fill (tools/art/make_bar_art.py's Silk, its own copy in the core's Art): the fill
-- alone, a cell's border being its frame
local BAR = 'Interface/AddOns/SimpleController/Art/Bar-Fill-Silk-2'
local POWER_H = 4

local function bar(parent, tex, r, g, b, a)
	local s = CreateFrame('StatusBar', nil, parent)
	s:SetStatusBarTexture(tex or BAR)
	if r then s:SetStatusBarColor(r, g, b, a) end
	s:SetMinMaxValues(0, 1)
	s:SetValue(0)
	return s
end

local function cell(holder, unit, name, w, h)
	local c = CreateFrame('Button', name, holder, 'SecureUnitButtonTemplate, BackdropTemplate')
	c:SetSize(w, h)
	c:SetBackdrop(BACKDROP)
	c:SetBackdropColor(0.05, 0.07, 0.12, 0.9)
	c:SetBackdropBorderColor(0.72, 0.62, 0.45)
	c:RegisterForClicks('AnyUp')
	c:SetAttribute('unit', unit)
	c:SetAttribute('*type1', 'target')
	c:SetAttribute('*type2', 'togglemenu')
	c:SetAttribute('toggleForVehicle', true)
	c.unit = unit

	c.power = bar(c)
	c.power:SetPoint('BOTTOMLEFT', 4, 4)
	c.power:SetPoint('BOTTOMRIGHT', -4, 4)
	c.power:SetHeight(POWER_H)
	c.health = bar(c, nil, 0.2, 0.75, 0.3)
	c.health:SetPoint('TOPLEFT', 4, -4)
	c.health:SetPoint('BOTTOMRIGHT', -4, 4 + POWER_H + 1)
	c.health:SetClipsChildren(true)
	-- heal prediction and absorbs ride on the health fill, as wide as the health bar and on
	-- its scale, so a secret amount needs no arithmetic (the layout does it); overflow clips
	local fillW = w - 8
	local function after(anchor, r, g, b, a, tex)
		local s = bar(c.health, tex, r, g, b, a)
		s:SetPoint('TOPLEFT', anchor, 'TOPRIGHT')
		s:SetPoint('BOTTOMLEFT', anchor, 'BOTTOMRIGHT')
		s:SetWidth(fillW)
		return s
	end
	c.heal = after(c.health:GetStatusBarTexture(), 0, 0.83, 0.37, 0.6)
	c.absorb = after(c.heal:GetStatusBarTexture(), 1, 1, 1, 0.55, 'Interface/RaidFrame/Shield-Fill')
	c.healAbsorb = bar(c.health, nil, 0.6, 0.1, 0.1, 0.7)
	c.healAbsorb:SetPoint('TOPRIGHT', c.health:GetStatusBarTexture(), 'TOPRIGHT')
	c.healAbsorb:SetPoint('BOTTOMRIGHT', c.health:GetStatusBarTexture(), 'BOTTOMRIGHT')
	c.healAbsorb:SetWidth(fillW)
	c.healAbsorb:SetReverseFill(true)

	local over = CreateFrame('Frame', nil, c)
	over:SetAllPoints(c.health)
	over:SetFrameLevel(c.health:GetFrameLevel() + 5)
	c.over = over
	c.aggro = c:CreateTexture(nil, 'BORDER')
	c.aggro:SetPoint('TOPLEFT', 1, -1)
	c.aggro:SetPoint('BOTTOMRIGHT', -1, 1)
	c.aggro:Hide()
	c.name = over:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
	c.name:SetPoint('LEFT', 5, 0)
	c.name:SetPoint('RIGHT', -5, 0)
	c.name:SetJustifyH('LEFT')
	c.name:SetWordWrap(false)
	c.status = over:CreateFontString(nil, 'OVERLAY', 'GameFontDisableSmall')
	c.status:SetPoint('RIGHT', -4, 0)
	c.mark = over:CreateTexture(nil, 'OVERLAY')
	c.mark:SetPoint('TOPLEFT', -3, 3)
	c.mark:SetPoint('BOTTOMRIGHT', 3, -3)
	c.mark:SetColorTexture(1, 0.85, 0.4, 0.18)
	c.mark:SetAlpha(0)
	c.role = over:CreateTexture(nil, 'OVERLAY')
	c.role:SetSize(12, 12)
	c.role:SetPoint('TOPLEFT', 1, -1)
	c.role:Hide()
	c.marker = over:CreateTexture(nil, 'OVERLAY')
	c.marker:SetSize(14, 14)
	c.marker:SetPoint('TOP', 0, 2)
	c.marker:SetTexture('Interface/TargetingFrame/UI-RaidTargetingIcons')
	c.marker:Hide()
	c.ready = over:CreateTexture(nil, 'OVERLAY')
	c.ready:SetSize(18, 18)
	c.ready:SetPoint('CENTER')
	c.ready:Hide()
	c.center = over:CreateTexture(nil, 'OVERLAY')
	c.center:SetSize(22, 22)
	c.center:SetPoint('CENTER')
	c.center:Hide()
	-- the single private aura: the game draws it in this anchor itself
	c.private = CreateFrame('Frame', nil, over)
	c.private:SetSize(14, 14)
	c.private:SetPoint('BOTTOM', 0, 1)

	RegisterUnitWatch(c)
	cells[#cells + 1] = c
	byUnit[unit] = byUnit[unit] or {}
	table.insert(byUnit[unit], c)
	return c
end

function G.Build(L)
	if built then return end
	built = true
	party = CreateFrame('Frame', 'SimpleControllerGroupParty', UIParent, 'SecureHandlerStateTemplate')
	party:SetSize(G.PartySize(L))
	party:SetPoint(L.anchor, UIParent, L.anchor, L.x, L.y)
	raid = CreateFrame('Frame', 'SimpleControllerGroupRaid', UIParent, 'SecureHandlerStateTemplate')
	raid:SetSize(G.RaidSize(L))
	raid:SetPoint(L.anchor, UIParent, L.anchor, L.x, L.y)
	party:Hide()
	raid:Hide()
	for i, unit in ipairs(G.PARTY) do
		local c = cell(party, unit, 'SimpleControllerGroupParty' .. i, L.w, L.h)
		c:SetPoint('TOPLEFT', party, 'TOPLEFT', G.PartyAt(L, i))
	end
	for i, unit in ipairs(G.RaidUnits()) do
		local c = cell(raid, unit, 'SimpleControllerGroupRaid' .. i, L.raidW, L.h)
		c:SetPoint('TOPLEFT', raid, 'TOPLEFT', G.RaidAt(L, i))
	end
	for _, c in ipairs(cells) do
		-- an aura failure must never cost the frames themselves
		local ok, err = pcall(G.BuildAuras, c)
		if not ok and not auraErr then auraErr = true G.Log('ERR auras: ' .. tostring(err)) end
		if C_UnitAuras.AddPrivateAuraAnchor then
			c.anchorID = C_UnitAuras.AddPrivateAuraAnchor({
				unitToken = c.unit, auraIndex = 1, parent = c.private,
				showCooldownFrame = true, showCooldownEdge = false, showCountdownNumbers = false,
				showDispelIcon = false, isContainer = false,
				iconInfo = { iconAnchor = { point = 'CENTER', relativeTo = c.private, relativePoint = 'CENTER',
					offsetX = 0, offsetY = 0 }, iconWidth = 12, iconHeight = 12, borderScale = 0.6 },
			})
		end
	end
	G.Log(('built %d cells'):format(#cells))
end
