-- One-time setup (2026-11-26): the three Hinterlands gear chains (Hexx's neck,
-- Torntusk's legs, Rin'ji's cap) as one routed plan, built at the first load
-- with the errands' `needs` and object places, then routed. Remove once built.
local M = WC.Module('HinterChains', { combat = 'wait' })
local PLAN = 'Hinterlands gear'

local function build()
	local E = WC.Errands
	local out = {}
	for _, e in ipairs(E.List()) do
		if e.plan == 'Hinterlands neck' or e.plan == 'Hinterlands legs' then E.Remove(e.id) end
	end
	-- where the Shackle Key comes from: its first drop or object, else Elder Torntusk's spot
	local keyPlace = { npc = 14757 }
	local src = WC.Use('itemSource')
	for _, s in ipairs(src and src.sources and src.sources(19064) or {}) do
		if s.npc then keyPlace = { npc = s.npc } break end
		if s.object then keyPlace = { object = s.object } break end
	end
	local ids = {}
	local function add(key, text, place, quest, state, needs)
		local id, why = E.Add{ plan = PLAN, text = text, place = place,
			done = { quest = { id = quest, state = state } }, needs = needs and ids[needs] }
		out[#out + 1] = ('%s: %s'):format(text, tostring(id or why))
		ids[key] = id
	end
	add('a', 'Take Hexx\'s wanted poster', { object = 179913 }, 7861, 'accepted')
	add('b', 'Kill Vile Priestess Hexx and 20 Aman\'zasi Guards', { npc = 7995 }, 7861, 'complete', 'a')
	add('c', 'Turn in Hexx: Woven Ivy Necklace', { npc = 14736 }, 7861, 'turnedin', 'b')
	add('d', 'Accept Kidnapped Elder Torntusk!', { npc = 14736 }, 7845, 'accepted')
	add('e', 'Find Elder Torntusk', { npc = 14757 }, 7845, 'turnedin', 'd')
	add('f', 'Accept Recover the Key!', { npc = 14757 }, 7846, 'accepted', 'e')
	add('g', 'Get the Shackle Key', keyPlace, 7846, 'complete', 'f')
	add('h', 'Turn in Recover the Key!', { npc = 14757 }, 7846, 'turnedin', 'g')
	add('i', 'Accept Return to Primal Torntusk', { npc = 14757 }, 7847, 'accepted', 'h')
	add('j', 'Turn in to Primal Torntusk: Forest Troll Leggings', { npc = 14736 }, 7847, 'turnedin', 'i')
	add('k', 'Accept Rin\'ji is Trapped!', { npc = 7780 }, 2742, 'accepted')
	add('l', 'Escort Rin\'ji, turn in at his secret', { object = 142127 }, 2742, 'turnedin', 'k')
	add('m', 'Take Rin\'ji\'s Secret', { object = 142127 }, 2782, 'accepted', 'l')
	add('n', 'Bring Rin\'ji\'s Secret to Oran Snakewrithe', { npc = 7825 }, 2782, 'turnedin', 'm')
	add('o', 'Accept Oran\'s Gratitude', { npc = 7825 }, 8273, 'accepted', 'n')
	add('p', 'Turn in Oran\'s Gratitude: Undercity Reservist\'s Cap', { npc = 7825 }, 8273, 'turnedin', 'o')
	local ok, why = E.Route(PLAN)
	out[#out + 1] = 'route: ' .. tostring(ok or why)
	return out
end

function M:Enable()
	local db = WowCompanionAgentDB
	if db.hinterChains or not (WC.Errands and WC.Errands.Get) then return end
	db.hinterChains = time()
	local ok, out = pcall(build)
	local lines = ok and out or { 'build failed: ' .. tostring(out) }
	C_Timer.After(40, function()
		lines[#lines + 1] = WC.Errands.RouteText(PLAN)
		WowCompanion_Strip.Send('WCREQ hinterbuilt\n' .. table.concat(lines, '\n'), 30)
	end)
end
