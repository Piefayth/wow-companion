-- Auras on a cell: the game's own aura containers (CustomAuraContainerTemplate, the
-- AuraContainer intrinsic, whose Lua runs in Blizzard's secure environment). We pass filters
-- and a function that builds each icon; the game reads the auras, secret ones too, and our
-- code never sees one. Made here, in the addon's own file at login: made from a module's
-- tainted code the container ran Blizzard's buff frame tainted (12-04, measured by Dev).
-- Debuffs bottom left, my own buffs bottom right, what I can dispel top right, and the cell's
-- edge tinted by the dispel type.
local _, G = ...

local AURA, DISPEL = 12, 10
-- the sort enum lives with the container (Blizzard_AuraContainerShared.lua:40; oUF reads it)
local SORT = AuraContainerSortMethod or { Default = 0, UnitFrameDebuff = 2, Expiration = 4 }

local function icon(size, border)
	local STYLE = Enum.CustomAuraButtonDispelTypeTextureStyle
	if not STYLE then border = false end
	return function(f)
		f:SetSize(size, size)
		local t = f:CreateTexture(nil, 'ARTWORK')
		t:SetAllPoints()
		t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		f:SetIcon(t)
		local cd = CreateFrame('Cooldown', nil, f, 'CooldownFrameTemplate')
		cd:SetAllPoints()
		cd:SetReverse(true)
		cd:SetHideCountdownNumbers(true)
		cd:SetDrawEdge(false)
		f:SetDurationCooldown(cd)
		local n = f:CreateFontString(nil, 'OVERLAY', 'NumberFontNormalSmall')
		n:SetPoint('BOTTOMRIGHT', 2, -1)
		f:SetApplicationCount(n)
		if border then
			local e = f:CreateTexture(nil, 'OVERLAY')
			e:SetPoint('TOPLEFT', -1, 1)
			e:SetPoint('BOTTOMRIGHT', 1, -1)
			f:AddDispelTypeTexture(e, { style = STYLE.Border })
		end
	end
end

local function container(c, point, h, v)
	local D = AnchorUtil.FlowDirection
	local a = CreateFrame('AuraContainer', nil, c.over, 'CustomAuraContainerTemplate')
	a:SetPoint(point, c.health, point, h == D.Right and 1 or -1, v == D.Up and 1 or -1)
	a:SetSize(1, 1)
	a:SetUnit(c.unit)
	a:SetFlowLayoutAnchorPoint(point)
	a:SetFlowLayoutGrowthDirection(h, v)
	c.auras[#c.auras + 1] = a
	return a
end

function G.BuildAuras(c)
	c.auras = {}
	if not (AnchorUtil and AnchorUtil.FlowDirection) then
		G.Log('ERR no AnchorUtil.FlowDirection: no auras')
		return
	end
	local D = AnchorUtil.FlowDirection
	local deb = container(c, 'BOTTOMLEFT', D.Right, D.Up)
	deb:AddAuraGroup('debuffs', 'HARMFUL|RAID', { maxFrameCount = 3,
		sortMethod = SORT.UnitFrameDebuff,
		initializeFrame = icon(AURA, true), layout = { elementSpacing = 1 } })
	local buf = container(c, 'BOTTOMRIGHT', D.Left, D.Up)
	buf:AddAuraGroup('mine', 'HELPFUL|PLAYER', { maxFrameCount = 3,
		sortMethod = SORT.Expiration,
		initializeFrame = icon(AURA, false), layout = { elementSpacing = 1 } })
	local dis = container(c, 'TOPRIGHT', D.Left, D.Down)
	dis:AddAuraGroup('dispels', 'HARMFUL|RAID_PLAYER_DISPELLABLE', { maxFrameCount = 3,
		initializeFrame = icon(DISPEL, true), layout = { elementSpacing = 1 } })
	-- The whole-cell dispel tint: its own container at the cell's top left holding one button,
	-- sized to the cell inside initializeFrame (the game's own hook for building a button; moving
	-- a slot frame from outside threw 'forbidden object', Auras.lua:82, 12-04 21:38). The game
	-- tints our highlight by the dispel type (PreserveAsset).
	local STYLE = Enum.CustomAuraButtonDispelTypeTextureStyle
	if STYLE then
		local w, h = c.health:GetWidth(), c.health:GetHeight()
		local edge = container(c, 'TOPLEFT', D.Right, D.Down)
		edge:ClearAllPoints()
		edge:SetPoint('TOPLEFT', c.health, 'TOPLEFT')
		edge:AddAuraGroup('edge', 'HARMFUL|RAID_PLAYER_DISPELLABLE', { maxFrameCount = 1,
			initializeFrame = function(f)
				f:SetSize(w, h)
				local e = f:CreateTexture(nil, 'OVERLAY')
				e:SetAllPoints()
				e:SetTexture('Interface/RaidFrame/Raid-FrameHighlights')
				e:SetTexCoord(0.00781250, 0.55468750, 0.00781250, 0.27343750)
				e:SetBlendMode('ADD')
				f:AddDispelTypeTexture(e, { style = STYLE.PreserveAsset })
			end })
	end
end

-- A roster shuffle can replace the member without changing the token. SetUnit
-- rebuilds only on a token change. Only the vehicle switch waits for combat to end.
function G.RefreshAuras(c)
	local fighting = InCombatLockdown()
	for _, a in ipairs(c.auras) do
		if fighting or a:GetUnit() == c.shown then
			a:UpdateAllAuras()
		else
			a:SetUnit(c.shown)
		end
	end
end
