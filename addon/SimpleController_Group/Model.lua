-- Simple Controller: Group. Pure layout: where each cell stands, from the settings.
-- Nothing here touches a frame.
local _, G = ...

G.DEFAULTS = {
	enabled = true,
	layout = { anchor = 'TOPLEFT', x = 20, y = -220, w = 150, h = 38, gap = 4, raidW = 100, perColumn = 5 },
}

-- the fixed unit tokens, in cell order
G.PARTY = { 'player', 'party1', 'party2', 'party3', 'party4' }
G.RAID = {}
for i = 1, 40 do G.RAID[i] = 'raid' .. i end

-- top-left offset of party cell i (a column)
function G.PartyAt(L, i)
	return 0, -(i - 1) * (L.h + L.gap)
end

-- top-left offset of raid cell i: columns of perColumn, in raid index order
function G.RaidAt(L, i)
	local col, row = math.floor((i - 1) / L.perColumn), (i - 1) % L.perColumn
	return col * (L.raidW + L.gap), -row * (L.h + L.gap)
end

function G.PartySize(L) return L.w, (L.h + L.gap) * 5 - L.gap end
function G.RaidSize(L)
	local cols = math.ceil(40 / L.perColumn)
	return (L.raidW + L.gap) * cols - L.gap, (L.h + L.gap) * L.perColumn - L.gap
end
