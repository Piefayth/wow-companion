-- The addon's log (SimpleControllerGroupDB.log), and the probes the design asks for
-- (player/research/group-frames-design-2026-12-04.md 1.5): whether each value a cell shows
-- is secret, in and out of a fight, logged once per part and state; anything of Blizzard's
-- that turns tainted. Reads only.
local _, G = ...

function G.Log(s)
	local db = SimpleControllerGroupDB
	if not db then return end
	db.log = db.log or {}
	local list = db.log
	list[#list + 1] = date('%m-%d %H:%M:%S ') .. (InCombatLockdown() and '[fight] ' or '') .. s
	while #list > 400 do table.remove(list, 1) end
end

function G.Secret(v) return issecretvalue and issecretvalue(v) or false end

local seen = {}
-- one line per part, fight or not, secret or not
function G.Probe(part, v)
	local key = part .. (InCombatLockdown() and 'F' or 'P') .. (G.Secret(v) and 'S' or 'p')
	if seen[key] then return end
	seen[key] = true
	G.Log(('probe %s: %s%s'):format(part, G.Secret(v) and 'secret' or 'plain',
		(IsActiveBattlefieldArena() or C_PvP and C_PvP.IsBattleground and C_PvP.IsBattleground()) and ' (match)' or ''))
end

-- Blizzard's gamepad footers (BuffFrame, the raid manager) turning ours was the sign of the
-- BuffFrame errors of 12-04: logged the first time each happens.
local footers = { 'BuffFrame', 'CompactRaidFrameManager' }
local tainted = {}
function G.WatchTaint()
	C_Timer.NewTicker(2, function()
		for _, n in ipairs(footers) do
			local f = _G[n] and _G[n].footer
			if f and not tainted[n] then
				local ok, who = issecurevariable(f, 'bindings')
				if not ok then tainted[n] = true G.Log('TAINT ' .. n .. '.footer.bindings by ' .. tostring(who)) end
			end
		end
	end)
end
