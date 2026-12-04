-- The plate probe (the developers', for the nameplate triangulation analysis; tools/plates.py
-- puts it in the AddOns folder and reads its save). While a run is active it writes lines into
-- HarvestPlateProbeDB.runs[n].lines, each "<kind> <ms since the run began> ...":
--   P ms east south z ux uy facing   the player, every 50 ms when anything changed: yards east and
--                                    south of the run's map's top left (C_Map.GetPlayerMapPosition
--                                    at full precision times the map's world size), UnitPosition's
--                                    height and its first two values as given, GetPlayerFacing
--   E ms guid                        a creature's plate already up as the run began (no edge)
--   A ms guid sx sy behind dead      a creature's plate came: its screen position in pixels from the
--                                    bottom left (always "-": GetCenter on a plate fails, "Can't measure
--                                    restricted regions", 2026-12-03; run.screenWhy keeps the error),
--                                    whether its unit is behind the camera, dead
--   R ms guid dead                   its plate went
--   N ms guid bits                   the interaction distances (CheckInteractDistance 1-4 as bits 1,
--                                    2, 4, 8) a plated creature is within, on each change, out of a fight
--   K ms guid results                the watched creature's range checks (run.checks, in order: 1, 0
--                                    or - for no answer), on each change, out of a fight
--   V ms guid alpha scale level behind target soft escale uiscale
--                                    a plate's look: its frame's alpha and scale (Blizzard's engine sets
--                                    both from distance and sight; nothing in its Lua does), frame level,
--                                    behind the camera, whether it is the target, the soft target (e
--                                    enemy, f friend, i interact, - none), the plate's effective scale and
--                                    UIParent's (scale alone hides the parents'); the watched creature's every
--                                    sample, every plate's every 5th, written on a change
--   Z ms zoom                        the camera's zoom (GetCameraZoom), on a change over 0.05 yd
--   H ms z ze | H ms - why           the player's height from Harvest.Height (yards, its standard error),
--                                    tried each second; why when none could be taken
--   D guid npc e,s;e,s...            the database's spawns of a plated creature's ID on the run's map
--                                    (Harvest_Checklist's sources, when loaded), once an ID a run
--   C ms name value                  a setting changed (CVAR_UPDATE)
--   F ms 1|0                         a fight began or ended
--   L ms 1|0                         a loading screen came or went
--   M ms text                        a note (HarvestPlateProbe.Note)
-- "-" is unknown. Only creatures' plates (no player's, no player's pet or totem).
--
-- Driven through the strip: HarvestPlateProbe.Start(step, who) (who: "target", a creature's GUID,
-- an NPC ID, or "all"), .Stop(), .Note(text), .Discover() (step 0: which range checks answer on
-- the target), .Status() (a short live summary). Each returns its text.
local P = {}
HarvestPlateProbe = P

local MAX_LINES = 150000 -- every run's lines together; the oldest runs go first
local EVERY = 0.05
-- the settings that decide plates and the camera, written at each run's start
local CVARS = { "nameplateShowFriendlyNpcs", "nameplateShowEnemies", "nameplateShowEnemyMinus",
	"nameplateShowAll", "nameplateShowOffscreen", "nameplateMaxDistance", "nameplateTargetBehindMaxDistance",
	"nameplateOccludedAlphaMult", "nameplateMinAlpha", "nameplateMaxAlpha", "nameplateOtherTopInset",
	"nameplateOtherBottomInset", "nameplateLargeTopInset", "nameplateLargeBottomInset", "nameplateMotion",
	"nameplateOverlapV", "nameplateOverlapH", "cameraFov", "cameraDistanceMaxZoomFactor",
	"test_cameraDynamicPitch", "cameraPivot", "cameraSmoothStyle", "cameraYawSmoothSpeed",
	"nameplateMinAlphaDistance", "nameplateMaxAlphaDistance", "nameplateMinScale", "nameplateMaxScale",
	"nameplateMinScaleDistance", "nameplateMaxScaleDistance", "nameplateSelectedScale", "nameplateSelectedAlpha",
	"nameplateNotSelectedAlpha", "nameplateLargerScale", "nameplateGlobalScale", "SoftTargetEnemy",
	"SoftTargetFriend", "SoftTargetInteract", "SoftTargetEnemyArc", "SoftTargetEnemyRange", "SoftTargetFriendArc",
	"SoftTargetFriendRange", "SoftTargetInteractArc", "SoftTargetInteractRange" }
-- items whose use answers a range check, every 5 yards (the game's tables): Discover tries each on
-- the target, held or not
local LADDER = { 1251, 10645, 13289, 835, 18904, 4945, 4390, 274093, 273771, 5507 }

local secret = issecretvalue or function() return false end
local function plain(v) if secret(v) then return nil end return v end

local db
local run -- the active run, nil when none
local t0 -- GetTimePreciseSec at the run's start
local units = {} -- nameplate unit -> creature GUID, kept whether a run is active or not
local fight = false

local function ms() return math.floor((GetTimePreciseSec() - t0) * 1000 + 0.5) end

local function total()
	local n = 0
	for _, r in ipairs(db.runs) do n = n + #r.lines end
	return n
end

local function put(text)
	if not run or run.full then return end
	if total() >= MAX_LINES then
		while #db.runs > 1 and db.runs[1] ~= run and total() >= MAX_LINES do table.remove(db.runs, 1) end
		if total() >= MAX_LINES then
			run.full = true
			return
		end
	end
	run.lines[#run.lines + 1] = text
end

local function num(v, fmt) if v == nil then return "-" end return (fmt):format(v) end
local function flag(v) if v == nil then return "-" end return v and "1" or "0" end

-- a creature's GUID: its kind and NPC ID, nil for anything else
local function creature(guid)
	if type(guid) ~= "string" then return nil end
	local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

local function watched(guid)
	if not run or not guid then return false end
	local who = run.who
	if who == "all" then return false end
	if type(who) == "number" then return creature(guid) == who end
	return guid == who
end

local function unitOf(guid)
	for unit, g in pairs(units) do
		if g == guid then return unit end
	end
	if plain(UnitGUID("target")) == guid then return "target" end
end

-- a unit's plate on the screen, in pixels from the bottom left, and whether it is behind the camera
-- GetCenter on a plate fails (restricted regions, 2026-12-03), so its place is tried once a run
-- and the reason kept; only the behind flag is read
local function screen(unit)
	local behind = plain(C_NamePlateManager.IsNamePlateUnitBehindCamera(unit))
	if run and not run.screenWhy then
		local plate = C_NamePlate.GetNamePlateForUnit(unit, false)
		if plate then
			local ok, x = pcall(plate.GetCenter, plate)
			run.screenWhy = not ok and tostring(x):match("^[^\n]*") or x == nil and "nil" or secret(x) and "secret" or "read"
		end
	end
	return nil, nil, behind
end

local SOFT = { { "softenemy", "e" }, { "softfriend", "f" }, { "softinteract", "i" } }
-- a plate's look: alpha, scale, level, behind, target, soft target
local function look(unit)
	local plate = C_NamePlate.GetNamePlateForUnit(unit, false)
	if not plate then return nil end
	local soft = "-"
	for _, s in ipairs(SOFT) do
		if plain(UnitIsUnit(unit, s[1])) then soft = s[2] break end
	end
	return plain(plate:GetAlpha()), plain(plate:GetScale()), plate:GetFrameLevel(),
		plain(C_NamePlateManager.IsNamePlateUnitBehindCamera(unit)), plain(UnitIsUnit(unit, "target")), soft,
		plain(plate:GetEffectiveScale()), plain(UIParent:GetEffectiveScale())
end

-- the player: yards east and south of the run's map's top left, height, UnitPosition's own values, facing
local function where()
	local pos = C_Map.GetPlayerMapPosition(run.map, "player")
	local mx, my
	if pos then mx, my = pos:GetXY() end
	local ux, uy, uz = UnitPosition("player")
	ux, uy, uz = plain(ux), plain(uy), plain(uz)
	local east, south = mx and mx * run.w or nil, my and my * run.h or nil
	return east, south, uz, ux, uy, plain(GetPlayerFacing())
end

-- the run's live state for Status: the watched creature's ring crossings (interaction distance 1)
local live

-- the circle through points { {x, y}, ... } by least squares (Kasa): centre x, y and radius, rms
local function circle(pts)
	local n = #pts
	if n < 3 then return nil end
	local sx, sy, sxx, syy, sxy, sz, sxz, syz = 0, 0, 0, 0, 0, 0, 0, 0
	for _, p in ipairs(pts) do
		local x, y = p[1], p[2]
		local z = x * x + y * y
		sx, sy, sxx, syy, sxy = sx + x, sy + y, sxx + x * x, syy + y * y, sxy + x * y
		sz, sxz, syz = sz + z, sxz + x * z, syz + y * z
	end
	-- x^2 + y^2 + D x + E y + F = 0: the normal equations' 3x3 by Cramer's rule
	local a = { { sxx, sxy, sx }, { sxy, syy, sy }, { sx, sy, n } }
	local b = { -sxz, -syz, -sz }
	local function det(m)
		return m[1][1] * (m[2][2] * m[3][3] - m[2][3] * m[3][2]) - m[1][2] * (m[2][1] * m[3][3] - m[2][3] * m[3][1])
			+ m[1][3] * (m[2][1] * m[3][2] - m[2][2] * m[3][1])
	end
	local d = det(a)
	if math.abs(d) < 1e-9 then return nil end
	local function with(col)
		local m = { { a[1][1], a[1][2], a[1][3] }, { a[2][1], a[2][2], a[2][3] }, { a[3][1], a[3][2], a[3][3] } }
		for i = 1, 3 do m[i][col] = b[i] end
		return det(m) / d
	end
	local D, E, F = with(1), with(2), with(3)
	local cx, cy = -D / 2, -E / 2
	local r2 = cx * cx + cy * cy - F
	if r2 <= 0 then return nil end
	local r, ss = math.sqrt(r2), 0
	for _, p in ipairs(pts) do
		local e = math.sqrt((p[1] - cx) ^ 2 + (p[2] - cy) ^ 2) - r
		ss = ss + e * e
	end
	return cx, cy, r, math.sqrt(ss / n)
end

local spawned -- npc ID -> true: its database spawns written this run
local function spawns(guid)
	local npc = creature(guid)
	if not npc or spawned[npc] then return end
	spawned[npc] = true
	local S = HarvestChecklist and HarvestChecklist.Sources
	if not (S and S.State and S.State() == "ready" and S.Spawns) then return end
	local ok, list = pcall(S.Spawns, npc, run.map, run.w, run.h)
	if not ok or type(list) ~= "table" or #list == 0 then return end
	local parts = {}
	for _, s in ipairs(list) do parts[#parts + 1] = ("%.2f,%.2f"):format(s.x, s.y) end
	put(("D %s %d %s"):format(guid, npc, table.concat(parts, ";")))
end

-- each plated creature's interaction bits and the watched one's checks and screen place, as last written
local bitsOf, checksOf, screenOf, lookOf = {}, {}, {}, {}
local zoomWas, heightAt = nil, 0
local last -- the last P line's text after its time

local tick = 0 -- samples this run
local function sample()
	tick = tick + 1
	local east, south, z, ux, uy, facing = where()
	local text = ("%s %s %s %s %s %s"):format(num(east, "%.3f"), num(south, "%.3f"), num(z, "%.3f"),
		num(ux, "%.3f"), num(uy, "%.3f"), num(facing, "%.4f"))
	if text ~= last then
		last = text
		put(("P %d %s"):format(ms(), text))
		live.east, live.south = east, south
	end
	local zoom = plain(GetCameraZoom())
	if zoom and (not zoomWas or math.abs(zoom - zoomWas) > 0.05) then
		zoomWas = zoom
		put(("Z %d %.2f"):format(ms(), zoom))
	end
	if Harvest and Harvest.Height and GetTime() - heightAt >= 1 then
		heightAt = GetTime()
		local at = ms()
		local ok, why = Harvest.Height(function(hz, ze)
			if run then put(("H %d %s %s"):format(at, num(hz, "%.3f"), num(ze, "%.3f"))) end
		end)
		if ok == false and why ~= "broken" then put(("H %d - %s"):format(at, tostring(why))) end
	end
	for unit, guid in pairs(units) do
		if not fight then
			local bits = 0
			for i = 1, 4 do
				if plain(CheckInteractDistance(unit, i)) then bits = bits + 2 ^ (i - 1) end
			end
			if bitsOf[guid] ~= bits then
				if watched(guid) and bitsOf[guid] and (bitsOf[guid] % 2) ~= (bits % 2) and east then
					live.ring[#live.ring + 1] = { east, south }
				end
				bitsOf[guid] = bits
				put(("N %d %s %d"):format(ms(), guid, bits))
			end
		end
		-- the watched creature's look every sample, every plate's every 5th
		if watched(guid) or tick % 5 == 0 then
			local al, sc, lv, behind, tg, soft, es, us = look(unit)
			local w = lookOf[guid]
			if al and (not w or math.abs(w[1] - al) > 0.005 or math.abs(w[2] - (sc or 0)) > 0.001 or w[3] ~= lv
				or w[4] ~= behind or w[5] ~= tg or w[6] ~= soft or math.abs(w[7] - (es or 0)) > 0.0005 or w[8] ~= us) then
				lookOf[guid] = { al, sc or 0, lv, behind, tg, soft, es or 0, us }
				put(("V %d %s %.3f %s %d %s %s %s %s %s"):format(ms(), guid, al, num(sc, "%.4f"), lv, flag(behind), flag(tg), soft,
					num(es, "%.4f"), num(us, "%.4f")))
			end
		end
	end
	-- the watched creature's range checks, through any unit the game has for it
	if not fight and run.who ~= "all" and #run.checks > 0 then
		local guid = type(run.who) == "string" and run.who or nil
		if not guid then
			for _, g in pairs(units) do
				if watched(g) then guid = g break end
			end
		end
		local unit = guid and unitOf(guid)
		if unit then
			local out = {}
			for i, c in ipairs(run.checks) do
				local r
				if c.kind == "spell" then r = plain(C_Spell.IsSpellInRange(c.id, unit))
				else r = plain(C_Item.IsItemInRange(c.id, unit)) end
				out[i] = r == nil and "-" or (r and "1" or "0")
			end
			local s = table.concat(out)
			if checksOf[guid] ~= s then
				checksOf[guid] = s
				put(("K %d %s %s"):format(ms(), guid, s))
			end
		end
	end
end

local panel = CreateFrame("Frame", nil, UIParent)
panel:SetSize(420, 40)
panel:SetPoint("TOP", UIParent, "TOP", 0, -110)
panel:Hide()
local back = panel:CreateTexture(nil, "BACKGROUND")
back:SetAllPoints()
back:SetColorTexture(0, 0, 0, 0.5)
local words = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
words:SetPoint("TOPLEFT", 6, -4)
words:SetPoint("BOTTOMRIGHT", -6, 4)
words:SetJustifyH("LEFT")

local function summary()
	if not run then return "no run" end
	local secs = math.floor(GetTimePreciseSec() - t0)
	local out = { ("run %d, step %s, who %s: %d s, %d lines%s%s"):format(#db.runs, tostring(run.step),
		tostring(run.who), secs, #run.lines, run.full and " (FULL: stop and reload)" or "", fight and ", in a fight" or "") }
	out[#out + 1] = ("plates: %d up now, %d came, %d went"):format(live.up, live.came, live.went)
	if run.who ~= "all" then
		local cx, cy, r, rms = circle(live.ring)
		if cx then
			local sectors = {}
			for _, p in ipairs(live.ring) do
				sectors[math.floor((math.atan2(p[2] - cy, p[1] - cx) + math.pi) / (math.pi / 4)) % 8] = true
			end
			local n = 0
			for _ in pairs(sectors) do n = n + 1 end
			local now = live.east and math.sqrt((live.east - cx) ^ 2 + (live.south - cy) ^ 2)
			if now and now > live.far then live.far = now end
			out[#out + 1] = ("ring 1: %d crossings, centre %.1f,%.1f r %.1f rms %.2f, %d of 8 sides; now %s yd, farthest %.1f")
				:format(#live.ring, cx, cy, r, rms, n, now and ("%.1f"):format(now) or "-", live.far)
		else
			out[#out + 1] = ("ring 1: %d crossings (3 needed for a centre)"):format(#live.ring)
		end
	end
	return table.concat(out, "\n")
end

local clock, shown = 0, 0
local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function(_, elapsed)
	if not run then return end
	clock, shown = clock + elapsed, shown + elapsed
	if clock >= EVERY then
		clock = 0
		local ok, err = pcall(sample)
		if not ok then put("M " .. ms() .. " error " .. tostring(err)) end
	end
	if shown >= 0.5 then
		shown = 0
		words:SetText(summary())
	end
end)

local function cvars()
	local out = {}
	for _, name in ipairs(CVARS) do out[name] = C_CVar.GetCVar(name) end
	return out
end

function P.Start(step, who)
	if run then P.Stop() end
	if who == "target" then
		who = plain(UnitGUID("target"))
		if not creature(who) then return "no creature targeted" end
	elseif who == nil then
		who = "all"
	end
	local map = C_Map.GetBestMapForUnit("player")
	if not map then return "no map for the player here" end
	local w, h = C_Map.GetMapWorldSize(map)
	local _, origin = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(0, 0))
	local uiScale = UIParent:GetEffectiveScale()
	local pw, ph = GetPhysicalScreenSize()
	run = { step = step, who = who, at = GetServerTime(), map = map, w = w, h = h,
		origin = origin and { plain(origin.x), plain(origin.y) } or nil,
		screen = { w = GetScreenWidth() * uiScale, h = GetScreenHeight() * uiScale, pw = pw, ph = ph, scale = uiScale },
		cvars = cvars(), checks = db.checks or {}, lines = {} }
	db.runs[#db.runs + 1] = run
	t0 = GetTimePreciseSec()
	live = { ring = {}, up = 0, came = 0, went = 0, far = 0 }
	spawned, bitsOf, checksOf, screenOf, last, tick = {}, {}, {}, {}, nil, 0
	lookOf, zoomWas, heightAt = {}, nil, 0
	fight = InCombatLockdown() and true or false
	for unit, guid in pairs(units) do
		put(("E 0 %s"):format(guid))
		live.up = live.up + 1
		spawns(guid)
	end
	clock, shown = EVERY, 0.5
	panel:Show()
	local c = run.cvars
	-- Harvest's hidden plates set the alphas to 0: alpha then measures nothing
	run.alphaDead = tonumber(c.nameplateMinAlpha) == 0 and tonumber(c.nameplateMaxAlpha) == 0 or nil
	return (run.alphaDead and "ALPHA DEAD: the plates are hidden (alphas 0), so the fade is not measured\n" or "") .. summary() .. ("\nsettings: offscreen %s, reach %s, always shown %s, friendly %s, enemies %s, minor %s; %d range checks")
		:format(tostring(c.nameplateShowOffscreen), tostring(c.nameplateMaxDistance), tostring(c.nameplateShowAll),
			tostring(c.nameplateShowFriendlyNpcs), tostring(c.nameplateShowEnemies), tostring(c.nameplateShowEnemyMinus), #run.checks)
end

function P.Stop()
	if not run then return "no run" end
	local text = summary()
	run.seconds = GetTimePreciseSec() - t0
	local stopped = run
	run = nil
	panel:Hide()
	return text .. ("\nscreen place: %s"):format(tostring(stopped.screenWhy)) .. "\nstopped: a reload writes it to the save"
end

function P.Note(text)
	if not run then return "no run" end
	put(("M %d %s"):format(ms(), tostring(text)))
	return "noted"
end

function P.Status() return summary() end

-- step 0: which of the character's spells and bag items answer a range check on the target,
-- each tried once (one spell per distinct range); added to the checks every later run samples,
-- those an earlier target answered kept (a friendly and a hostile one answer differently)
function P.Discover()
	if InCombatLockdown() then return "out of a fight only" end
	if not plain(UnitExists("target")) then return "target a creature first" end
	local checks, seen, out, have = db.checks or {}, {}, {}, {}
	for _, c in ipairs(checks) do have[c.kind .. c.id] = true end
	local function keep(c)
		if have[c.kind .. c.id] then return end
		have[c.kind .. c.id] = true
		checks[#checks + 1] = c
	end
	local bank = Enum.SpellBookSpellBank.Player
	for tab = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local info = C_SpellBook.GetSpellBookSkillLineInfo(tab)
		if info then
			for at = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
				local item = C_SpellBook.GetSpellBookItemInfo(at, bank)
				local spell = item and not item.isPassive and item.spellID
				local si = spell and C_Spell.GetSpellInfo(spell)
				if si and si.maxRange and si.maxRange > 0 then
					local key = (si.minRange or 0) .. "-" .. si.maxRange
					if not seen[key] then
						local r = plain(C_Spell.IsSpellInRange(spell, "target"))
						if r ~= nil then
							seen[key] = true
							keep({ kind = "spell", id = spell, min = si.minRange, max = si.maxRange })
							out[#out + 1] = ("spell %d %s: %s-%s yd, now %s"):format(spell, tostring(si.name), tostring(si.minRange), tostring(si.maxRange), r and "in" or "out")
						end
					end
				end
			end
		end
	end
	local items = {}
	for bag = 0, 4 do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local it = C_Container.GetContainerItemInfo(bag, slot)
			if it and it.itemID and not items[it.itemID] then
				items[it.itemID] = true
				if C_Item.GetItemSpell(it.itemID) then
					local r = plain(C_Item.IsItemInRange(it.itemID, "target"))
					if r ~= nil then
						keep({ kind = "item", id = it.itemID })
						out[#out + 1] = ("item %d %s: now %s"):format(it.itemID, tostring(it.itemName), r and "in" or "out")
					end
				end
			end
		end
	end
	for _, id in ipairs(LADDER) do
		if not items[id] then
			items[id] = true
			local ok, r = pcall(C_Item.IsItemInRange, id, "target")
			r = ok and plain(r) or nil
			local spell = select(2, C_Item.GetItemSpell(id))
			local si = spell and C_Spell.GetSpellInfo(spell)
			if r ~= nil then
				keep({ kind = "item", id = id, max = si and si.maxRange })
			end
			out[#out + 1] = ("ladder %d (%s yd): %s"):format(id, tostring(si and si.maxRange), r == nil and "no answer" or r and "in" or "out")
		end
	end
	-- one-call distance reads on a unit, each said as it answers
	local function try(name, f, ...)
		local ok, a, b, c = pcall(f, ...)
		if not ok then return ("%s: error"):format(name) end
		return ("%s: %s %s %s"):format(name, tostring(plain(a)), tostring(plain(b)), tostring(plain(c)))
	end
	if UnitDistanceSquared then out[#out + 1] = try("UnitDistanceSquared", UnitDistanceSquared, "target") end
	out[#out + 1] = try("UnitPosition(target)", UnitPosition, "target")
	db.checks = checks
	local _, _, z = UnitPosition("player")
	out[#out + 1] = ("%d checks kept; UnitPosition height: %s; facing: %s"):format(#checks, tostring(plain(z)), tostring(plain(GetPlayerFacing())))
	db.discovered = db.discovered or {}
	for _, line in ipairs(out) do db.discovered[#db.discovered + 1] = line end
	return table.concat(out, "\n")
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
events:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
events:RegisterEvent("CVAR_UPDATE")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("LOADING_SCREEN_ENABLED")
events:RegisterEvent("LOADING_SCREEN_DISABLED")
events:SetScript("OnEvent", function(_, event, a, b)
	if event == "ADDON_LOADED" then
		if a == "Harvest_PlateProbe" then
			HarvestPlateProbeDB = HarvestPlateProbeDB or {}
			db = HarvestPlateProbeDB
			db.runs = db.runs or {}
		end
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		local guid = plain(UnitGUID(a))
		if not creature(guid) or plain(UnitPlayerControlled(a)) ~= false then return end
		units[a] = guid
		if not run then return end
		live.up, live.came = live.up + 1, live.came + 1
		local sx, sy, behind = screen(a)
		put(("A %d %s %s %s %s %s"):format(ms(), guid, num(sx, "%.1f"), num(sy, "%.1f"), flag(behind), flag(plain(UnitIsDead(a)))))
		spawns(guid)
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		local guid = units[a]
		units[a] = nil
		if not guid or not run then return end
		live.up, live.went = math.max(0, live.up - 1), live.went + 1
		bitsOf[guid], screenOf[guid] = nil, nil
		put(("R %d %s %s"):format(ms(), guid, flag(plain(UnitIsDead(a)))))
	elseif event == "CVAR_UPDATE" then
		if run then put(("C %d %s %s"):format(ms(), tostring(a), tostring(b))) end
	elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
		fight = event == "PLAYER_REGEN_DISABLED"
		if run then put(("F %d %s"):format(ms(), fight and "1" or "0")) end
	elseif run then
		put(("L %d %s"):format(ms(), event == "LOADING_SCREEN_ENABLED" and "1" or "0"))
	end
end)
