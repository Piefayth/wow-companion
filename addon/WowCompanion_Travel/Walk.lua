-- Our walking maps' reader (WowCompanion_Walk<instance map>, load on demand, built by tools/nav/ from the
-- game client's own terrain, buildings and models and written by tools/nav/pack.py, which says the bytes).
-- Each map is one addon, WowCompanion_Walk<inst> (its components' reach, the drops between them, which part
-- holds each tile), and its tiles a few more, WowCompanion_Walk<inst>_<part>, about 2 MB each: a map's addon
-- is loaded when the map is first asked about and a part when a tile in it is, one load a call (the caller
-- asks again) and never in a fight. The Compendium reads them through these (Harvest_Checklist's Sources.lua).
--   T.Maps                 { [inst] = { reach, drops, parts, tiles } }: what the maps' addons fill
--   T.Game                 the game as the reader asks it: AddOnExists(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not), Fight();
--                          tools/test_walkmaps.py stands in for it
--   T.HasWalkMaps(inst)    whether the walking maps of inst are installed
--   T.WalkMaps(inst)       the map's table, its map-wide part unpacked (fixed: a byte a component, 2 walked
--                          to from a fixed place, 1 by a drop only, 0 not; dropBytes, dropCount; partOf: a
--                          byte a tile); true while it is being loaded (ask again: a load or an unpack a
--                          call); nil where none is installed or it would not load
--   T.WalkTile(d, inst, key)  tile key's (ty * 64 + tx) string: false where the map holds nothing, true while
--                          its part is loaded (ask again), nil when its part would not load
--   T.UnpackTile(src)      { b (its bytes), n (surfaces), comps (the map's component of each local index) }
--   T.U32(s, o, count, k)  the uint32 at index k (1-based) of a list of count laid as four byte planes from o
local T = WC.Travel
local byte = string.byte

T.Maps = {}
T.Game = {
	AddOnExists = function(name)
		local got, _, _, _, reason = C_AddOns.GetAddOnInfo(name)
		return got ~= nil and reason ~= "MISSING"
	end,
	LoadAddOn = function(name) return (C_AddOns.LoadAddOn(name)) == true end,
	Inflate = function(s)
		local ok, b = pcall(C_EncodingUtil.DecodeBase64, s)
		if not ok or not b then return nil end
		local done, out = pcall(C_EncodingUtil.DecompressString, b, Enum.CompressionMethod.Zlib)
		return done and out or nil
	end,
	Fight = function() return InCombatLockdown() end,
}

local function name(inst, part) return "WowCompanion_Walk" .. inst .. (part and "_" .. part or "") end

local none = {}
function T.HasWalkMaps(inst) return T.Maps[inst] ~= nil or (not none[inst] and T.Game.AddOnExists(name(inst))) end

function T.WalkMaps(inst)
	local d = T.Maps[inst]
	if not d then
		if none[inst] then return nil end
		if not T.Game.AddOnExists(name(inst)) then
			none[inst] = true
			return nil
		end
		if T.Game.Fight() then return true end
		T.Game.LoadAddOn(name(inst))
		if not T.Maps[inst] then
			none[inst] = true
			return nil
		end
		return true
	end
	if not d.fixed then
		local fixed, drops, parts = T.Game.Inflate(d.reach), T.Game.Inflate(d.drops), T.Game.Inflate(d.parts)
		if not (fixed and drops and parts) then
			T.Maps[inst], none[inst] = nil, true
			return nil
		end
		d.fixed, d.dropBytes, d.dropCount, d.partOf, d.tried = fixed, drops, #drops / 8, parts, {}
		-- a call of its own: unpacked with a part's load after it, one call took 15 ms in game (2026-12-05)
		return true
	end
	return d
end

function T.WalkTile(d, inst, key)
	local part = byte(d.partOf, key + 1)
	if part == 0 then return false end
	local src = d.tiles[key]
	if src then return src end
	if d.tried[part] then return nil end
	if T.Game.Fight() then return true end
	d.tried[part] = true
	T.Game.LoadAddOn(name(inst, part))
	return true
end

function T.UnpackTile(src)
	local b = T.Game.Inflate(src)
	if not b then return nil end
	local b1, b2, b3, b4 = byte(b, 1, 4)
	local n = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	local at = 16388 + 5 * n
	local m = byte(b, at + 1) + byte(b, at + 2) * 256
	local comps = {}
	for k = 1, m do
		local o = at + 2 + k
		comps[k] = byte(b, o) + byte(b, o + m) * 256 + byte(b, o + 2 * m) * 65536 + byte(b, o + 3 * m) * 16777216
	end
	return { b = b, n = n, comps = comps }
end

function T.U32(s, o, count, k)
	return byte(s, o + k) + byte(s, o + count + k) * 256 + byte(s, o + 2 * count + k) * 65536 + byte(s, o + 3 * count + k) * 16777216
end
