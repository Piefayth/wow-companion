-- What other addons tell the checklist, behind one small interface of our own: the only file
-- here that names another addon. Today that is our data addon of EG Link's records (S.EGLink,
-- below), and Polestar's walking maps (an optional integration,
-- integrations/Polestar.md: Polestar_NavEngine.Ground and .Reach, from its fixed places:
-- Polestar.Nav.GetTravelData), which say where there is ground to walk. Nothing of Polestar's
-- database. Without Polestar
-- every function answers nothing, and every cell is ground (none called groundless, unreachable,
-- water or of levels). Delete the Polestar parts and the same holds.
--   S.Ground(inst, x, y, reach, ms)  the walking maps' tile holding world point x, y (x north,
--                    y west) of instance map inst: s (C * C bytes: 1 ground, 2 water swum, 0 neither:
--                    walls, the sea the game tires you in; with reach, 3 where no walk from where
--                    players are gets to any of it), x0, y0, cell size, C, spread (C * C bytes: the
--                    yards between the cell's highest and lowest surface counted, floors over one
--                    another), floors ({ [byte] = { z, ... } }: the heights of a cell's surfaces
--                    counted, for cells of more than one; nil while the walking maps give none:
--                    a Polestar before our nav-ground fork's floors gives the spread alone);
--                    false for a tile with nothing; nil when it cannot tell; true while the
--                    read, ms milliseconds a call, is not done (ask again)
--   S.HasGround()    whether S.Ground can answer at all
--   S.Reach(inst, points)  where walks from where players are get to on inst, for S.Ground: the
--                    points ({ x, y } world points the player walked) and the database's fixed
--                    places (flight masters, inns, boat, zeppelin and portal ends); a handle whose
--                    .Step(ms) works that long and says whether it is done (nil: not now); nil
--                    when the walking maps cannot tell
--   S.EGLink()       EG Link's Forever data (Compendium_EGLink, Efficient Games' players' records,
--                    CC BY 4.0): its raw table of one string a record (Claims.lua reads it); nil when
--                    that addon is not loaded. A claim of other players', never a record of ours.
local S = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Sources = S

function S.EGLink()
	local d = CompendiumEGLink
	if type(d) == "table" and type(d.npc) == "table" and type(d.builds) == "table" then return d end
end

local function engine()
	local E = Polestar_NavEngine
	if type(E) == "table" and type(E.Ground) == "function" and type(E.Reach) == "function" then return E end
end
function S.HasGround() return engine() ~= nil end
function S.Ground(inst, x, y, reach, ms)
	local E = engine()
	if not E then return nil end
	local ok, s, x0, y0, cs, cells, spread, floors = pcall(E.Ground, inst, x, y, reach and reach.inner, ms)
	if not ok then return nil end
	return s, x0, y0, cs, cells, spread, type(floors) == "table" and floors or nil
end

-- the database's fixed places on inst: where players arrive (Polestar's travel data)
local function places(inst, out)
	local N = Polestar and Polestar.Nav
	local ok, d = pcall(function() return N.GetTravelData() end)
	if not (ok and type(d) == "table") then return end
	local function add(p)
		if type(p) == "table" and p.c == inst and type(p.wx) == "number" and type(p.wy) == "number" then
			out[#out + 1] = { x = p.wx, y = p.wy, z = type(p.z) == "number" and p.z or nil }
		end
	end
	for _, list in ipairs({ d.taxi, d.inns }) do
		for _, p in ipairs(list or {}) do add(p) end
	end
	for _, list in ipairs({ d.transports, d.portals }) do
		for _, t in ipairs(list or {}) do
			if type(t) == "table" then add(t.a) add(t.b) end
		end
	end
end
function S.Reach(inst, points)
	local E = engine()
	if not E then return nil end
	local seeds = {}
	for _, p in ipairs(points) do seeds[#seeds + 1] = { x = p.x, y = p.y } end
	places(inst, seeds)
	local ok, R = pcall(E.Reach, inst, seeds)
	if not (ok and R) then return nil end
	local failed
	return { Step = function(ms)
		if failed then return nil end
		local fine, done = pcall(R.Step, ms)
		if not fine then
			failed = true
			geterrorhandler()(done)
			return nil
		end
		return done
	end, inner = R }
end
