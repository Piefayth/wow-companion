-- One-time setup (2026-11-26): routes the Hinterlands gear plan (built here
-- before) once the errands take Polestar's era-frame spawns. Remove once routed.
local M = WC.Module('HinterChains', { combat = 'wait' })
local PLAN = 'Hinterlands gear'

function M:Enable()
	local db = WowCompanionAgentDB
	if db.hinterRouted3 or not (WC.Errands and WC.Use('nav') and WC.Use('nav').live) then return end
	db.hinterRouted3 = time()
	C_Timer.After(5, function()
		local ok, why = WC.Errands.Route(PLAN)
		C_Timer.After(100, function()
			WowCompanion_Strip.Send('WCREQ hinterroute4\nroute: ' .. tostring(ok or why) .. '\n' .. WC.Errands.RouteText(PLAN), 30)
		end)
	end)
end
