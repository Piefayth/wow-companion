-- Simple Controller: Group. Pure layout: where each cell stands, from the settings.
-- Nothing here touches a frame.
local _, G = ...

G.DEFAULTS = {
	enabled = true,
	layout = { anchor = 'TOPLEFT', x = 20, y = -220, w = 150, h = 38, gap = 4, raidW = 100, perRow = 5 },
}

-- the fixed unit tokens, in cell order
G.PARTY = { 'player', 'party1', 'party2', 'party3', 'party4' }
local RAID = {}
for i = 1, 40 do RAID[i] = 'raid' .. i end
function G.RaidUnits() return RAID end

-- top-left offset of party cell i (a column)
function G.PartyAt(L, i)
	return 0, -(i - 1) * (L.h + L.gap)
end

-- top-left offset of raid cell i: rows of perRow (a group of five to a row, eight rows
-- down), in raid index order
function G.RaidAt(L, i)
	local row, col = math.floor((i - 1) / L.perRow), (i - 1) % L.perRow
	return col * (L.raidW + L.gap), -row * (L.h + L.gap)
end

function G.PartySize(L) return L.w, (L.h + L.gap) * 5 - L.gap end
function G.RaidSize(L)
	local rows = math.ceil(40 / L.perRow)
	return (L.raidW + L.gap) * L.perRow - L.gap, (L.h + L.gap) * rows - L.gap
end
