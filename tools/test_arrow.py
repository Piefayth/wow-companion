"""Our arrow (addon/WowCompanion_Nav/Arrow.lua) on a stand-in of the game (python -I tools/test_arrow.py; needs lupa).

Random players, facings and aims, the arrow's one frame after each:
  1. on the aim's continent: the arrow shown with the aim's words, the needle's nearest heading (body and
     highlight alike) turned the rest of the way so that the way the player faces turned by the heading shown
     points at the aim (to a thousandth of a radian), the words its yards, whole
  2. on another continent, in an instance (no place), with no facing or a secret one: no needle, the
     aim's map's name ("" when the game names none)
  3. on a taxi: the whole arrow unseen (alpha 0), seen again after
  4. release: the arrow hidden; the next aim shows it again
  5. an aim at a map with no place in the world: refused (nil), and the last aim let go
  6. the Crown: each way's bar shown, as long and coloured as its warmth, hollow and bronze where unknown,
     notched where notched, none where the way holds no ground, turned to its bearing against the facing;
     the done mark only with "done"; a new aim or a release clears it; unseen with no place; refused with
     no aim
  7. WC.Arrow.Look: Arrowhead and Broad each on every layer of the needle (bodies blended, highlights added);
     a name of no look changes nothing
  8. the committed sheets: each frame's tip where its heading puts it (the tool's tilt), within 8 degrees,
     and nothing in a frame's 2 px margin
  9. the planner's waypoint (WowCompanion_Travel's Travel.lua and Plan.lua, walking the test's own straight
     line): no walk, the aim itself; no node known, the aim; a flight map listing Orgrimmar and Thunder
     Bluff, planned again in slices: the needle at Orgrimmar's master, the words the flight; an aim in a
     fight or with no place, planned once out of it; a newer plan's way never overwritten by an older one
     done later; landed (moved on a taxi), planned again: the aim; walked on one's own feet, no plan;
     released on a taxi and aimed after landing, one plan
  11. the way drawn (the pins capability's route): the walk from the player along the corners left, the
     flight along its masters' tracks with a mark where it begins; none on a new aim, a taxi (drawn again
     on landing) or a release
  10. the way's corners (the walk's path): the needle at the furthest point of the path in sight (Furthest:
     a leg's end in sight, on to the next), the yards to it and on along the path; a leg part in sight: the
     needle at the cells' corner the sight turns about, the yards through the point in sight, the way drawn
     from it, and the same leg's point moved in place, nothing drawn anew; a new way shown only at its first
     look; any other place, looked at again, the same place, not; out of sight of the way, planned again;
     Harvest's height, when its fix gives one, the start of the walk, nothing planned before it; over a
     drop, its landing aimed at from its top without a new way, and walked away from its top, a new one
     (the real T.Walk, T.Sight and T.Furthest under the arrow: tools/test_walk.py); stepped back so that
     no point of the leg under way is in sight: the leg before it, no new way; a look that throws is over
     and the next place looks again
  12. a frame with nothing changed makes nothing (the collector stopped, the Lua heap after the frame what it
     was before) and formats no string; nor does a look from a hair further on along the same leg, the whole
     yards the same (the frame, the look's background work and the frame after)
The stand-in's conventions are the game's as Providers/Nav.lua's world and here read them (north and west
yards, facing 0 north growing toward the west, SetRotation counterclockwise): the test holds the arrow to
them, not them to the game, which only the game can.
The frames, textures and font strings are strict stand-ins: a method no bare widget of the game has fails.
"""
import math
import os
import random
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)

ARROW = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Nav", "Arrow.lua")
STAND_IN = r"""
local made = {}
local function widget(kind)
	local w = { kind = kind, shown = true, alpha = 1, text = nil, rotation = 0 }
	local methods = {
		SetSize = function() end, SetWidth = function() end, SetPoint = function() end, SetFrameStrata = function() end,
		SetAllPoints = function() end, SetTexture = function(self, t) self.texture = t end,
		SetJustifyH = function() end, SetJustifyV = function() end, SetTextColor = function() end,
		Show = function(self) self.shown = true end, Hide = function(self) self.shown = false end,
		IsShown = function(self) return self.shown end, SetAlpha = function(self, a) self.alpha = a end,
		SetText = function(self, t) self.text = t end, GetText = function(self) return self.text end,
		SetRotation = function(self, r) self.rotation = r end,
		SetVertexColor = function(self, r, g, b) self.colour = { r, g, b } end,
		SetTexCoord = function(self, ...)
			-- (into the table it has: the stand-in makes nothing where the game's own widget would not)
			local c = rawget(self, "coords") or {}
			for i = 1, select("#", ...) do c[i] = (select(i, ...)) end
			self.coords = c
		end,
		SetBlendMode = function(self, m) self.blend = m end,
		GetFont = function(self) return rawget(self, "face") or "Fonts\FRIZQT__.TTF", rawget(self, "size") or 12, rawget(self, "flags") end,
		SetFont = function(self, face, size, flags) self.face, self.size, self.flags = face, size, flags end,
		SetShown = function(self, on) self.shown = on and true or false end,
		SetScript = function(self, name, fn) self[name] = fn end,
		RegisterEvent = function() end,
		CreateTexture = function() local t = widget("Texture") made[#made + 1] = t return t end,
		CreateFontString = function() local f = widget("FontString") made[#made + 1] = f return f end,
	}
	return setmetatable(w, { __index = function(_, name)
		if not Widget(name) then Unknown(name) end
		return methods[name] or error("the stand-in lacks " .. name, 2)
	end })
end
UIParent = widget("Frame")
function CreateFrame(kind) local f = widget(kind) made[#made + 1] = f ARROW_FRAME = ARROW_FRAME or f return f end
Made = made
WC = { Style = { FONT = { caption = "caption" }, PARCHMENT = {}, LABEL = {}, BRONZE = { 0.78, 0.66, 0.45 } } }
function WC.Style.Font(parent) return parent:CreateFontString() end
function WC.Provide(cap, name, impl) PROVIDED = impl end
-- the pins capability's route, kept: each call's lines and marks (nil lines: none)
ROUTES = {}
function WC.Has(cap, method) return cap == "pins" and method == "route" end
function WC.Use(cap)
    return { route = function(lines, marks) ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks } return true end }
end
issecretvalue = function(v) return type(v) == "table" and v.secret end
Player = { north = 0, west = 0, cont = 1, facing = 0, taxi = false }
function UnitPosition() return Player.north, Player.west, 0, Player.cont end
function GetPlayerFacing() return Player.facing end
function UnitOnTaxi() return Player.taxi end
Fight = false
function InCombatLockdown() return Fight end
function GetServerTime() return 0 end
Clock = 0
function debugprofilestop() Clock = Clock + 1 return Clock end
Jobs = {}
function WC.Background(job) for _, j in ipairs(Jobs) do if j == job then return end end Jobs[#Jobs + 1] = job end
-- the runner's turns: each job a slice in turn (a slice ends after `slice` clock reads), until all are done
function RunJobs(slice)
	while #Jobs > 0 do
		local j = table.remove(Jobs, 1)
		if not j(Clock + (slice or 1e9)) then Jobs[#Jobs + 1] = j end
	end
end
function WC.Saved(addon, global) _G[global] = _G[global] or {} end
function GetUnitSpeed() return Player.speed or 0, 7, 0, 4.72 end
Enum = { UIMapType = { Continent = 2 } }
Listed = {} -- the open flight map's nodes
C_TaxiMap = { GetAllTaxiNodes = function(m)
	local out = {}
	for _, n in ipairs(m == 1414 and Listed or {}) do out[#out + 1] = { nodeID = n, state = 1 } end
	return out
end }
Loaded = 0
C_AddOns = { LoadAddOn = function(name) if name == "WowCompanion_Travel" then Loaded = Loaded + 1 LOAD_TRAVEL() end end }
function CreateVector2D(x, y) return { x = x, y = y } end
Maps = {}
C_Map = {
	GetWorldPosFromMapPos = function(map, v)
		local m = Maps[map]
		if not m then return nil end
		return m.cont, { GetXY = function() return m.north0 - v.y * 1000, m.west0 - v.x * 1000 end }
	end,
	GetMapInfo = function(map)
		if map == 1414 then return { name = "Kalimdor", mapType = 2 } end
		return Maps[map].name and { name = Maps[map].name, mapType = 3, parentMapID = 1414 } or nil
	end,
	GetBestMapForUnit = function() return 3000 end,
}
"""


# the walking maps' stand-in: WALK_MODE "none" (no way), "straight" (a straight line at run speed) or
# "corner" (to the aim by CORNER); Sight by SIGHT_FN, Furthest by FURTHEST_FN; the heights the walks began
# from kept in FROM_Z
WALK_STAND_IN = r"""
WALK_MODE, FROM_Z = "none", {}
function WC.Travel.Walk(from, to, speeds)
    local job = {}
    function job.Step()
        FROM_Z[#FROM_Z + 1] = from.z or false
        if WALK_MODE == "none" or from.c ~= to.c then return true end
        local path = { { x = from.x, y = from.y }, { x = to.x, y = to.y } }
        if WALK_MODE == "corner" and to.x == AIMX and to.y == AIMY then table.insert(path, 2, CORNER) end
        if WALK_MODE == "drop" and to.x == AIMX and to.y == AIMY then
            table.insert(path, 2, TOP)
            table.insert(path, 3, LANDING)
        end
        local yards = 0
        for k = 1, #path - 1 do yards = yards + math.sqrt((path[k + 1].x - path[k].x) ^ 2 + (path[k + 1].y - path[k].y) ^ 2) end
        job.seconds, job.path = yards / speeds.run, path
        return true
    end
    return job
end
SIGHT_FN = function() return true end
FURTHEST_FN = function() return 1 end
LOOKS = 0
WC.Travel.CELL = (1600 / 3) / 128
function WC.Travel.Sight(a, b) return SIGHT_FN(a, b) end
function WC.Travel.Furthest(a, p, q) LOOKS = LOOKS + 1 return FURTHEST_FN(a, p, q) end
PLANS = 0
local plan = WC.Travel.Plan
function WC.Travel.Plan(...) PLANS = PLANS + 1 return plan(...) end
"""


def game(lua):
    """The game as the arrow asks it, stood in for in lua (tools/test_walk.py runs the arrow on it too)."""
    luagame.strict(lua)
    lua.execute(STAND_IN)


def main():
    lua = luagame.runtime()
    game(lua)
    travel = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Travel")
    def load_travel():
        for f in ("TravelData.lua", "Travel.lua", "Plan.lua"):
            lua.execute(open(os.path.join(travel, f), encoding="utf-8").read())
        lua.execute(WALK_STAND_IN)
    lua.globals().LOAD_TRAVEL = load_travel
    lua.execute(open(ARROW, encoding="utf-8").read())
    G = lua.globals()
    impl, frame = G.PROVIDED, G.ARROW_FRAME
    made = list(G.Made.values())
    layers = [w for w in made if w.kind == "Texture"][:2]  # the needle: the body's frame, the highlight's

    class Needle:
        @property
        def shown(self):
            return all(t.shown for t in layers)

        def heading(self):
            """The heading the needle shows (radians counterclockwise from up): one frame of the sheet, the
            body's and the highlight's the same, whole (never two faded together), turned about its own
            middle by its corners' coordinates; the turn on the screen brought back to the ground's (the
            sheets see the ground at 52 degrees)."""
            if any(t.alpha not in (None, 1) for t in layers):
                return None

            def frame(t, row):
                """(the frame of its sheet a layer shows, how far it is turned), a sheet row frames a row."""
                c = list(t.coords.values())
                if len(c) != 8:
                    return None
                (ulx, uly, llx, lly, urx, ury, lrx, lry) = c
                cu, cv = (ulx + lrx) / 2, (uly + lry) / 2
                if abs(cu - (llx + urx) / 2) > 1e-9 or abs(cv - (lly + ury) / 2) > 1e-9:
                    return None  # not a frame turned about its middle
                q, r = cu * row - 0.5, cv * row - 0.5
                if abs(q - round(q)) > 1e-6 or abs(r - round(r)) > 1e-6:
                    return None  # its middle is no frame's
                if abs(math.hypot(urx - ulx, ury - uly) - 1.0 / row) > 1e-9 or abs(math.hypot(llx - ulx, lly - uly) - 1.0 / row) > 1e-9:
                    return None  # not one whole frame
                return int(round(r)) * row + int(round(q)), math.atan2(ury - uly, urx - ulx)
            body, shine = frame(layers[0], 4), frame(layers[1], 8)
            sheet = re.search(r"Body(\d)-3$", layers[0].texture or "")
            if not (body and shine and sheet):
                return None
            i, turned = (int(sheet.group(1)) - 1) * 16 + body[0], body[1]
            if shine[0] != i or abs(shine[1] - turned) > 1e-9:
                return None  # the highlight is not on the body's frame
            self.most = max(getattr(self, "most", 0), abs(turned))
            th, tilt = 2 * math.pi * i / 64, math.sin(math.radians(52))
            return th + turned * (math.cos(th) ** 2 * tilt ** 2 + math.sin(th) ** 2) / tilt
    needle = Needle()
    words, label = [w for w in made if w.kind == "FontString"][:2]
    problems = []
    rng = random.Random(7)
    G.Maps[1440] = lua.table_from({"cont": 1, "north0": 3000, "west0": 2000, "name": "Ashenvale"})
    G.Maps[1429] = lua.table_from({"cont": 0, "north0": -9000, "west0": 500, "name": "Elwynn Forest"})
    G.Maps[2000] = lua.table_from({"cont": 2, "north0": 0, "west0": 0})  # a map the game names nothing

    def step():
        frame.OnUpdate(frame, 0.016)

    for case in range(2000):
        map_ = rng.choice([1440] * 17 + [1429, 1429, 2000])
        x, y = rng.uniform(0, 100), rng.uniform(0, 100)
        text = "place %d" % case
        if rng.random() < 0.03:
            if impl.aim(999, x, y, text) is not None or frame.shown:
                problems.append("5 case %d: an aim at a map with no place: answered %s, shown %s" % (case, impl.aim(999, x, y, text), frame.shown))
            continue
        if not impl.aim(map_, x, y, text) or not frame.shown or label.text != text:
            problems.append("1 case %d: aimed, the arrow %s with words %r" % (case, frame.shown, label.text))
            break
        P = G.Player
        P.cont, P.taxi = 1, False
        near = rng.random() < 0.1
        if map_ == 1440:
            tn, tw = 3000 - y / 100 * 1000, 2000 - x / 100 * 1000
            if near:
                a, r = rng.uniform(0, 2 * math.pi), rng.uniform(0.5, 12)  # close by: the turn holds there too
                P.north, P.west = tn + r * math.cos(a), tw + r * math.sin(a)
            else:
                P.north, P.west = tn + rng.uniform(-3000, 3000), tw + rng.uniform(-3000, 3000)
        else:
            P.north, P.west = rng.uniform(-5000, 5000), rng.uniform(-5000, 5000)
        P.facing = rng.uniform(0, 2 * math.pi)
        odd = rng.random()
        if odd < 0.05:
            P.facing = None
        elif odd < 0.08:
            P.facing = lua.table_from({"secret": True})
        elif odd < 0.11:
            P.north = None
        step()
        lost = map_ != 1440 or odd < 0.11
        if lost:
            want = {1440: "Ashenvale", 1429: "Elwynn Forest", 2000: ""}[map_]
            if needle.shown or words.text != want:
                problems.append("2 case %d: needle %s, words %r, want none and %r" % (case, needle.shown, words.text, want))
            continue
        dn, dw = tn - P.north, tw - P.west
        yards = math.hypot(dn, dw)
        want = math.atan2(dw, dn)
        shown_heading = needle.heading()
        got = P.facing + (shown_heading if shown_heading is not None else 99)
        off = math.atan2(math.sin(got - want), math.cos(got - want))
        if not needle.shown or abs(off) > 1e-3 or words.text != "%d yd" % int(yards):
            problems.append("1 case %d: needle %s, off by %.4f rad, words %r for %.1f yd" % (case, needle.shown, off, words.text, yards))
        if rng.random() < 0.05:
            P.taxi = True
            step()
            if frame.alpha != 0:
                problems.append("3 case %d: on a taxi the arrow is seen" % case)
            P.taxi = False
            step()
            if frame.alpha != 1:
                problems.append("3 case %d: off the taxi the arrow is not seen again" % case)
        if rng.random() < 0.05:
            impl.release()
            if frame.shown:
                problems.append("4 case %d: released, the arrow is shown" % case)
        if len(problems) > 8:
            break
    # the Crown: each way's bar as the ways say, turned to its bearing against the facing
    textures = [w for w in made if w.kind == "Texture"]
    bars, notches, done = textures[2:26:2], textures[3:26:2], textures[26]
    # the looks the player judges: each its own sheets on every layer; a name of none changes nothing
    for look in ("Broad", "Arrowhead"):
        if lua.eval("WC.Arrow.Look")(look) != look or not (re.search(look + r"Body\d-3$", layers[0].texture)
                                                         and layers[1].texture.endswith(look + "Shine-3")):
            problems.append("7: the look %s is not shown on the needle's layers" % look)
    if lua.eval("WC.Arrow.Look")("Barbed") != "Arrowhead":
        problems.append("7: a look of none changed the needle")
    if [t.blend for t in layers] != ["BLEND", "ADD"]:
        problems.append("7: the needle's layers blend %s" % [t.blend for t in layers])
    # 8: the sheets themselves: frame i's tip where a turn of i / 64 counterclockwise puts it, seen from the
    # tool's tilt (ELEVATION), and nothing drawn in a frame's margin
    from PIL import Image
    # a frame is 256 pixels: on a 2160 screen the arrow is 173 across, so the game only ever makes it
    # smaller (64 a frame, enlarged 2.7 times, was blurred); its margin 8 (2 of the design's 64), which a
    # frame turned half a step about its middle stays within (its corners reach 11.3 past it: its own
    # margin is its neighbour's too)
    CELL, MARGIN = 256, 8
    art = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Nav", "Art")
    for look in ("Arrowhead", "Broad"):
        sheets = [Image.open(os.path.join(art, "%sBody%d-3.tga" % (look, k))).convert("RGBA") for k in (1, 2, 3, 4)]
        if any(sheet.size != (4 * CELL, 4 * CELL) for sheet in sheets):
            problems.append("8: %s's sheets are %s, not 16 frames of %d each" % (look, [sheet.size for sheet in sheets], CELL))
            continue
        if Image.open(os.path.join(art, "%sShine-3.tga" % look)).size != (4 * CELL, 4 * CELL):
            problems.append("8: %s's highlight is not 64 frames of %d" % (look, CELL // 2))
        alphas = [sheet.getchannel("A") for sheet in sheets]
        mid = (CELL - 1) / 2.0
        strips = ((0, 0, CELL, MARGIN), (0, CELL - MARGIN, CELL, CELL), (0, 0, MARGIN, CELL), (CELL - MARGIN, 0, CELL, CELL))
        worst = 0
        for i in range(64):
            q, r = i % 16 % 4, i % 16 // 4
            cell = alphas[i // 16].crop((q * CELL, r * CELL, (q + 1) * CELL, (r + 1) * CELL))
            if any(cell.crop(s).getbbox() for s in strips):
                problems.append("8: %s frame %d draws in its margin" % (look, i))
            solid = cell.tobytes()
            best, at = -1, None
            for y in range(0, CELL, 2):  # every other pixel: the tip to a pixel of 256
                row = y * CELL
                for x in range(0, CELL, 2):
                    if solid[row + x] > 128:
                        d = (x - mid) ** 2 + (y - mid) ** 2
                        if d > best:
                            best, at = d, (x - mid, mid - y)
            th = 2 * math.pi * i / 64
            want = math.atan2(-math.sin(th), math.cos(th) * math.sin(math.radians(52)))
            got = math.atan2(at[0], at[1])
            worst = max(worst, abs(math.atan2(math.sin(got - want), math.cos(got - want))))
        if worst > math.radians(8):
            problems.append("8: %s's tips stray %.1f degrees from their headings" % (look, math.degrees(worst)))
    crown = next(w for w in made[1:] if w.kind == "Frame")
    WARM = [(0, (0.42, 0.52, 0.62)), (0.35, (0.50, 0.50, 0.48)), (0.7, (0.84, 0.58, 0.30)), (1, (0.98, 0.82, 0.50))]

    def warm(w):
        for (x0, c0), (x1, c1) in zip(WARM, WARM[1:]):
            if w <= x1:
                t = (w - x0) / (x1 - x0)
                return tuple(c0[i] + (c1[i] - c0[i]) * t for i in range(3))
        return WARM[-1][1]
    for case in range(400):
        impl.aim(1440, 50, 50, "x")
        if crown.shown:
            problems.append("6 case %d: a new aim keeps the last Crown" % case)
        P = G.Player
        P.cont, P.taxi, P.north, P.west = 1, False, 2400, 1400
        P.facing = rng.uniform(0, 2 * math.pi)
        ways = {}
        for k in range(1, 13):
            r = rng.random()
            if r < 0.15:
                continue
            if r < 0.3:
                ways[k] = {"unknown": True}
            else:
                ways[k] = {"w": rng.random() if r > 0.4 else 0.0, "notched": rng.random() < 0.2 or None}
        centre = "done" if rng.random() < 0.3 else None
        lw = lua.table_from({k: lua.table_from({kk: vv for kk, vv in v.items() if vv is not None}) for k, v in ways.items()})
        impl.crown(lw, centre)
        step()
        if not crown.shown or done.shown != (centre == "done"):
            problems.append("6 case %d: crown shown %s, done %s for %s" % (case, crown.shown, done.shown, centre))
        for k in range(1, 13):
            bar, notch, way = bars[k - 1], notches[k - 1], ways.get(k)
            turn = -(k - 1) * math.pi / 6 - P.facing
            if way is None:
                if bar.shown or notch.shown:
                    problems.append("6 case %d way %d: drawn with no ground" % (case, k))
                continue
            if not bar.shown or abs(math.atan2(math.sin(bar.rotation - turn), math.cos(bar.rotation - turn))) > 1e-9:
                problems.append("6 case %d way %d: shown %s, turned %.3f for %.3f" % (case, k, bar.shown, bar.rotation, turn))
            if way.get("unknown"):
                want_tex, want_col = "CrownHollow-1", (0.78, 0.66, 0.45)
            else:
                want_tex = "CrownBar%d-1" % (1 + min(4, int(math.floor(way["w"] * 5))))
                want_col = warm(way["w"])
            col = tuple(bar.colour.values()) if bar.colour else None
            if not bar.texture.endswith(want_tex) or col is None or max(abs(col[i] - want_col[i]) for i in range(3)) > 1e-9:
                problems.append("6 case %d way %d: %s %s, want %s %s" % (case, k, bar.texture, col, want_tex, want_col))
            if notch.shown != bool(way.get("notched")):
                problems.append("6 case %d way %d: notch %s" % (case, k, notch.shown))
        if len(problems) > 8:
            break
    # the place unknown (an instance): the Crown unseen with the needle; back on the map: seen again
    G.Player.north = None
    step()
    if crown.alpha != 0:
        problems.append("6: with no place, the Crown is seen")
    G.Player.north = 2400
    step()
    if crown.alpha != 1:
        problems.append("6: the place back, the Crown is not seen again")
    impl.release()
    if crown.shown:
        problems.append("6: released, the Crown stays")
    if impl.crown(lua.table_from({}), None) is not None or crown.shown:
        problems.append("6: a Crown with no aim is taken")
    # 9: the planner's waypoint
    org, tbn = lua.eval("WowCompanionNavData.nodes[23]"), lua.eval("WowCompanionNavData.nodes[22]")
    G.Maps[3000] = lua.table_from({"cont": 1, "north0": -1100, "west0": 30, "name": "Mulgore"})  # near Thunder Bluff
    G.Player.cont, G.Player.north, G.Player.west, G.Player.facing, G.Player.taxi = 1, org.x + 30, org.y + 40, 0, False
    G.Player.speed = 0
    G.WALK_MODE = "none"

    def at(n, w):
        h = needle.heading()
        if h is None or not needle.shown:
            return False
        dn, dw = n - G.Player.north, w - G.Player.west
        return abs(((math.atan2(dw, dn) - G.Player.facing - h) + math.pi) % (2 * math.pi) - math.pi) < 1e-3

    def straight():
        return at(-1100, 30) and words.text == "%d yd" % math.dist((G.Player.north, G.Player.west), (-1100, 30))

    def flight():
        return at(org.x, org.y) and str(words.text).endswith("fly to Thunder Bluff, Mulgore")

    def settle(slice=None):  # frames until nothing is left to plan or run (a place jumped to with speed 0 is
        for _ in range(4):     # carried for a frame, as the game's loading screens and landings are; a way
                               # found is looked along at the frame after)
            step()
            G.RunJobs(slice)

    impl.release()
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if not straight():
        problems.append("9 no walking: %s" % words.text)
    G.WALK_MODE = "straight"
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if not straight():
        problems.append("9 no node known: %s" % words.text)
    G.Listed = lua.table_from([22, 23])
    frame.OnEvent(frame, "TAXIMAP_OPENED")  # a flight map opened: the nodes known grew, a way wanted again
    settle(slice=3)
    if not flight():
        problems.append("9 a flight map opened, then sliced: %s" % words.text)
    # an aim in a fight: planned at the fight's end
    G.Fight = True
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if not straight():
        problems.append("9 in a fight: %s" % words.text)
    G.Fight = False
    settle()
    if not flight():
        problems.append("9 the fight over: %s" % words.text)
    # an aim where the game gives no place, then out: planned there
    G.Player.north = None
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    G.Player.north = org.x + 30
    settle()
    if not flight():
        problems.append("9 out of an instance: %s" % words.text)
    # a newer plan while the older runs: the older writes nothing, even done last
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    old = lua.eval("table.remove(Jobs, 1)")
    G.Player.north, G.Player.west = tbn.x, tbn.y + 300  # carried (own speed 0) near Thunder Bluff
    step()
    step()  # not carried now: a way wanted from here
    G.RunJobs()
    old(1e9)
    step()
    if flight() or not straight():
        problems.append("9 an older plan's way taken over the newer: %s" % words.text)
    # landed from a flight: planned again from where it landed
    G.Player.north, G.Player.west = org.x + 30, org.y + 40
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    G.Player.taxi = True
    step()
    G.Player.taxi, G.Player.north, G.Player.west = False, tbn.x, tbn.y
    settle()
    if not straight():
        problems.append("9 landed: %s" % words.text)
    # walked (own speed not 0) away from the master: no plan
    G.Player.north, G.Player.west = org.x + 30, org.y + 40
    settle()
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    p0 = G.PLANS
    G.Player.speed, G.Player.north = 7, org.x + 60
    step()
    step()
    planned = G.PLANS - p0
    if planned or not flight():
        problems.append("9 walked: %d plans, %s" % (planned, words.text))
    G.Player.speed = 0
    # released on a taxi, aimed after landing: one plan
    G.Player.taxi = True
    step()
    impl.release()
    G.Player.taxi, G.Player.north = False, org.x + 90  # landed elsewhere
    p0 = G.PLANS
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    step()
    if G.PLANS - p0 != 1:
        problems.append("9 released on a taxi: %d plans" % (G.PLANS - p0))
    G.RunJobs()
    # 11: the way drawn: a plan's flight (section 9's last flight way) and the walk under way
    impl.aim(3000, 0, 0, "Mulgore")
    if G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 a new aim keeps the last way drawn")
    lua.execute("WowCompanionNavKnown = { [22] = true, [23] = true }")
    G.Player.north, G.Player.west, G.Player.speed = org.x + 30, org.y + 40, 0
    G.WALK_MODE = "straight"
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    last = G.ROUTES[len(G.ROUTES)]
    lines = list(last.lines.values()) if last.lines else []
    kinds = [l.kind for l in lines]
    first = lines[0] if lines else None
    track = lua.eval("WowCompanionNavData.flights[23][22].track")
    fl = lines[1] if len(lines) > 1 else None
    if not (flight() and kinds == ["walk", "flight", "walk"] and first["from"] and not first.later
            and [(p.x, p.y) for p in first.pts.values()] == [(org.x, org.y)]
            and fl.later and (fl.pts[1].x, fl.pts[1].y) == (org.x, org.y) and (fl.pts[2].x, fl.pts[2].y) == (track[1], track[2])
            and (fl.pts[len(fl.pts)].x, fl.pts[len(fl.pts)].y) == (tbn.x, tbn.y)
            and [(m.x, m.y) for m in last.marks.values()] == [(org.x, org.y)]):
        problems.append("11 the flight's way drawn: %s" % kinds)
    G.Player.taxi = True
    step()
    if G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 on a taxi, the way from where they stood still drawn")
    G.Player.taxi = False
    G.Player.north, G.Player.west = org.x + 30, org.y + 40
    settle()
    if not G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 landed, no way drawn again")
    impl.release()
    if G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 released, the way still drawn")

    # 10: the way's corners: the needle at the furthest in sight, the yards along the path, looked at again
    # in another cell; out of sight, a way wanted again; Harvest's height, when it gives one, the walk's start
    lua.execute("WowCompanionNavKnown = {} FROM_Z = {}")
    G.Player.north, G.Player.west, G.Player.speed, G.Player.taxi = org.x + 30, org.y + 40, 0, False
    px, py = org.x + 30, org.y + 40
    cx, cy = px - 300, py + 100
    G.AIMX, G.AIMY, G.CORNER = -1100, 30, lua.table(x=cx, y=cy)
    lua.execute("""SIGHT_FN = function() return not FAR end
        FURTHEST_FN = function(a, p, q)
            if FAR then return false end
            if q.x ~= AIMX or q.y ~= AIMY or a.x <= CORNER.x then return 1 end
            if PART then return PART, VX, VY end
            return 0
        end""")
    G.WALK_MODE = "corner"
    G.Harvest = lua.table(Height=lua.eval("function(done) HEIGHT = done return true end"))
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if G.HEIGHT is None or len(list(G.FROM_Z.values())) != 0:
        problems.append("10 planned before Harvest's height: %d walks" % len(list(G.FROM_Z.values())))
    G.HEIGHT(12.5, 0.1)
    settle()
    zs = list(G.FROM_Z.values())
    if 12.5 not in zs:
        problems.append("10 the walk's start not Harvest's height: %s" % zs)
    G.Harvest = None
    along = math.dist((px, py), (cx, cy)) + math.dist((cx, cy), (-1100, 30))
    if not at(cx, cy) or words.text != "%d yd" % along:
        problems.append("10 the corner first: %s" % words.text)
    # the same place: not looked at again; a leg part in sight: the needle at the corner the sight turns
    # about, the yards through the point in sight, the way drawn from that point
    looks = G.LOOKS
    settle()
    if G.LOOKS != looks:
        problems.append("10 the same place looked at again: %d" % (G.LOOKS - looks))
    G.PART, G.VX, G.VY = 0.25, cx + 3, cy + 4
    G.Player.north, G.Player.speed = px - 1, 7
    settle()
    hx, hy = cx + (-1100 - cx) * 0.25, cy + (30 - cy) * 0.25
    through = math.dist((px - 1, py), (hx, hy)) + math.dist((hx, hy), (-1100, 30))
    drawn = G.ROUTES[len(G.ROUTES)].lines
    if not at(cx + 3, cy + 4) or words.text != "%d yd" % through or tuple(lua.eval("{ WC.Arrow.At() }").values()) != (1, cx + 3, cy + 4):
        problems.append("10 a leg part in sight: the needle not at the corner the sight turns about, or the yards not through the point in sight: %s" % words.text)
    if not drawn or [(p.x, p.y) for p in drawn[1].pts.values()] != [(hx, hy), (-1100, 30)]:
        problems.append("11 a leg part in sight: the way not drawn from the point in sight")
    # further along the same leg: the point moved in place, nothing drawn anew
    routes = len(G.ROUTES)
    G.PART = 0.5
    G.Player.north = px - 2
    settle()
    if len(G.ROUTES) != routes or (drawn[1].pts[1].x, drawn[1].pts[1].y) != (cx + (-1100 - cx) * 0.5, cy + (30 - cy) * 0.5):
        problems.append("11 the point in sight moved along its leg: drawn anew, or not moved")
    # 12: nothing made by a frame with nothing changed, nor by a look from a hair on along the same leg
    made, formats = lua.eval("""function(frame)
        local format, n = string.format, 0
        string.format = function(...) n = n + 1 return format(...) end
        collectgarbage()
        collectgarbage("stop")
        frame.OnUpdate(frame, 0.016)
        local before = collectgarbage("count")
        frame.OnUpdate(frame, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        string.format = format
        return made, n
    end""")(frame)
    if made != 0 or formats != 0:
        problems.append("12 a frame with nothing changed made %s KB and formatted %d strings" % (made, formats))
    words_before = words.text
    made, looked = lua.eval("""function(frame)
        local function move()
            Player.north = Player.north - 0.0001
            frame.OnUpdate(frame, 0.016)
            RunJobs()
            frame.OnUpdate(frame, 0.016)
        end
        collectgarbage()
        collectgarbage("stop")
        move()
        local before, looks = collectgarbage("count"), LOOKS
        move()
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        return made, LOOKS - looks
    end""")(frame)
    if made != 0 or looked != 1 or words.text != words_before:
        problems.append("12 a look from a hair on along the same leg made %s KB (%d looks, the words %r then %r)" % (made, looked, words_before, words.text))
    G.PART = None
    G.Player.north, G.Player.west, G.Player.speed = cx - 1, cy, 7  # walked there
    settle()
    if not at(-1100, 30) or words.text != "%d yd" % math.dist((cx - 1, cy), (-1100, 30)):
        problems.append("10 past the corner, the aim in sight: %s" % words.text)
    drawn = G.ROUTES[len(G.ROUTES)].lines
    if not drawn or [(p.x, p.y) for p in drawn[1].pts.values()] != [(-1100, 30)]:
        problems.append("11 past the corner, the way drawn from it: %s" % (drawn and [(p.x, p.y) for p in drawn[1].pts.values()]))
    # stepped back round the corner: nothing of the last leg in sight, the first leg's end is: no new way
    p0 = G.PLANS
    lua.execute("local f = FURTHEST_FN FURTHEST_FN = function(a, p, q) if BACK and q.x == AIMX and q.y == AIMY then return false end return f(a, p, q) end")
    lua.execute("local s = SIGHT_FN SIGHT_FN = function(a, b) if BACK and b.x == AIMX and b.y == AIMY then return false end return s(a, b) end")
    G.BACK = True
    G.Player.north = cx - 2
    settle()
    if not at(cx, cy) or G.PLANS != p0 or words.text != "%d yd" % (math.dist((cx - 2, cy), (cx, cy)) + math.dist((cx, cy), (-1100, 30))):
        problems.append("10 stepped back out of sight of the leg: %d new plans, %s" % (G.PLANS - p0, words.text))
    G.BACK = False
    # a look that throws is over: the next place looks again
    lua.execute("THROW = FURTHEST_FN FURTHEST_FN = function() error('thrown') end")
    G.Player.north = cx - 3
    step()
    try:
        G.RunJobs()
    except Exception:
        pass
    lua.execute("FURTHEST_FN = THROW Jobs = {}")
    G.Player.north = cx - 1
    settle()
    if not at(-1100, 30):
        problems.append("10 after a look that threw, no look again: %s" % words.text)
    G.FAR = True
    p0 = G.PLANS
    G.Player.north = cx - 20
    step()
    G.RunJobs()
    step()
    if G.PLANS - p0 != 1:
        problems.append("10 out of sight of the way: %d plans" % (G.PLANS - p0))
    G.FAR = False
    G.RunJobs()
    impl.release()
    # a drop on the way: past its top once the player stands in the top's cell, the landing aimed at though
    # out of sight from above (no new way), the aim once in sight from below
    G.Player.north, G.Player.west, G.Player.speed = px, py, 0
    tx_, lx = px - 100, px - 130
    G.TOP, G.LANDING = lua.table(x=tx_, y=py), lua.table(x=lx, y=py, drop=True)
    lua.execute("""SIGHT_FN = function(a, b) return b ~= LANDING or a.x <= LANDING.x end
        FURTHEST_FN = function(a, p, q) if p == LANDING and a.x > LANDING.x then return false end return 1 end""")
    G.WALK_MODE = "drop"
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if not at(tx_, py):
        problems.append("10 a drop: its top first: %s" % words.text)
    p0 = G.PLANS
    G.Player.north, G.Player.speed = tx_, 7  # in the top corner's cell
    settle()
    if not at(lx, py) or words.text != "%d yd" % (30 + math.dist((lx, py), (-1100, 30))) or G.PLANS != p0:
        problems.append("10 a drop: at its top, the landing aimed at, %d new plans: %s" % (G.PLANS - p0, words.text))
    G.Player.north = lx - 1
    settle()
    if not at(-1100, 30) or G.PLANS != p0:
        problems.append("10 a drop: landed, the aim: %s, %d new plans" % (words.text, G.PLANS - p0))
    # walked away from the top without dropping: a way wanted again
    impl.release()
    G.Player.north, G.Player.west, G.Player.speed = px, py, 0
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    G.Player.north, G.Player.speed = tx_, 7
    settle()
    p0 = G.PLANS
    G.Player.north = tx_ + 50
    settle()
    if G.PLANS - p0 != 1:
        problems.append("10 a drop: walked away from its top, %d new plans: %s" % (G.PLANS - p0, words.text))
    G.Player.speed = 0
    impl.release()
    # a frame is turned at most half a step as the screen shows it (3.6 degrees across the view): its
    # corners then stay inside its neighbours' margins
    if getattr(needle, "most", 0) > math.pi / 64 / math.sin(math.radians(52)) + 1e-9:
        problems.append("1: a frame turned %.2f degrees, past half a step" % math.degrees(needle.most))
    if 128 * math.sqrt(2) * math.sin(math.pi / 64 / math.sin(math.radians(52))) > 2 * 8:
        problems.append("8: a frame turned half a step reaches past its neighbour's margin")
    for p in problems:
        print("FAILED:", p)
    print("arrow: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
