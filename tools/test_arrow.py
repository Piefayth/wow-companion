"""Our arrow (addon/WowCompanion_Nav/Arrow.lua) on a stand-in of the game (python -I tools/test_arrow.py; needs lupa).

Random players, facings and aims, the arrow's one frame after each:
  1. on the aim's continent, farther than HERE: the needle shown, turned so that the way the player faces
     turned by it points at the aim (to a thousandth of a radian), the words its yards, whole
  2. within HERE yards: no needle, "Here"
  3. on another continent, in an instance (no place), with no facing or a secret one: no needle, the
     aim's map's name
  4. on a taxi: the whole arrow unseen (alpha 0), shown again after
  5. release: the arrow hidden; aim again: shown
The frames, textures and font strings are strict stand-ins: a method no bare widget of the game has fails.
"""
import math
import os
import random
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
		SetSize = function() end, SetPoint = function() end, SetFrameStrata = function() end,
		SetAllPoints = function() end, SetTexture = function(self, t) self.texture = t end,
		SetJustifyH = function() end, SetJustifyV = function() end, SetTextColor = function() end,
		Show = function(self) self.shown = true end, Hide = function(self) self.shown = false end,
		IsShown = function(self) return self.shown end, SetAlpha = function(self, a) self.alpha = a end,
		SetText = function(self, t) self.text = t end, GetText = function(self) return self.text end,
		SetRotation = function(self, r) self.rotation = r end,
		SetScript = function(self, name, fn) self[name] = fn end,
		CreateTexture = function() local t = widget("Texture") made[#made + 1] = t return t end,
		CreateFontString = function() local f = widget("FontString") made[#made + 1] = f return f end,
	}
	return setmetatable(w, { __index = function(_, name)
		if not Widget(name) then Unknown(name) end
		return methods[name] or error("the stand-in lacks " .. name, 2)
	end })
end
UIParent = widget("Frame")
function CreateFrame(kind) local f = widget(kind) made[#made + 1] = f ARROW_FRAME = f return f end
Made = made
WC = { Style = { FONT = { caption = "caption" }, PARCHMENT = {}, LABEL = {} } }
function WC.Style.Font(parent) return parent:CreateFontString() end
function WC.Provide(cap, name, impl) PROVIDED = impl end
issecretvalue = function(v) return type(v) == "table" and v.secret end
Player = { north = 0, west = 0, cont = 1, facing = 0, taxi = false }
function UnitPosition() return Player.north, Player.west, 0, Player.cont end
function GetPlayerFacing() return Player.facing end
function UnitOnTaxi() return Player.taxi end
function CreateVector2D(x, y) return { x = x, y = y } end
Maps = {}
C_Map = {
	GetWorldPosFromMapPos = function(map, v)
		local m = Maps[map]
		return m.cont, { GetXY = function() return m.north0 - v.y * 1000, m.west0 - v.x * 1000 end }
	end,
	GetMapInfo = function(map) return { name = Maps[map].name } end,
}
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(STAND_IN)
    lua.execute(open(ARROW, encoding="utf-8").read())
    G = lua.globals()
    impl, frame = G.PROVIDED, G.ARROW_FRAME
    made = list(G.Made.values())
    needle = next(w for w in made if w.kind == "Texture")
    words = next(w for w in made if w.kind == "FontString")
    here = 11.6
    problems = []
    rng = random.Random(7)
    G.Maps[1440] = lua.table_from({"cont": 1, "north0": 3000, "west0": 2000, "name": "Ashenvale"})
    G.Maps[1429] = lua.table_from({"cont": 0, "north0": -9000, "west0": 500, "name": "Elwynn Forest"})

    def step():
        frame.OnUpdate(frame, 0.016)

    for case in range(2000):
        map_ = 1440 if rng.random() < 0.85 else 1429
        x, y = rng.uniform(0, 100), rng.uniform(0, 100)
        if not impl.aim(map_, x, y, "a place"):
            problems.append("aim refused")
            break
        tn, tw = (3000 - y / 100 * 1000, 2000 - x / 100 * 1000) if map_ == 1440 else None, None
        P = G.Player
        P.cont, P.taxi = 1, False
        near = rng.random() < 0.1
        if map_ == 1440:
            tn, tw = 3000 - y / 100 * 1000, 2000 - x / 100 * 1000
            if near:
                a, r = rng.uniform(0, 2 * math.pi), rng.uniform(0, here - 0.01)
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
            want = "Elwynn Forest" if map_ == 1429 else "Ashenvale"
            if needle.shown or words.text != want:
                problems.append("3 case %d: needle %s, words %r, want none and %r" % (case, needle.shown, words.text, want))
            continue
        dn, dw = tn - P.north, tw - P.west
        yards = math.hypot(dn, dw)
        if yards <= here:
            if needle.shown or words.text != "Here":
                problems.append("2 case %d: %.1f yd: needle %s, words %r" % (case, yards, needle.shown, words.text))
            continue
        want = math.atan2(dw, dn)
        got = P.facing + needle.rotation
        off = math.atan2(math.sin(got - want), math.cos(got - want))
        if not needle.shown or abs(off) > 1e-3 or words.text != "%d yd" % int(yards):
            problems.append("1 case %d: needle %s, off by %.4f rad, words %r for %.1f yd" % (case, needle.shown, off, words.text, yards))
        if rng.random() < 0.05:
            P.taxi = True
            step()
            if frame.alpha != 0:
                problems.append("4 case %d: on a taxi the arrow is seen" % case)
            P.taxi = False
            step()
            if frame.alpha != 1:
                problems.append("4 case %d: off the taxi the arrow is not seen again" % case)
        if rng.random() < 0.05:
            impl.release()
            if frame.shown:
                problems.append("5 case %d: released, the arrow is shown" % case)
        if len(problems) > 8:
            break
    for p in problems:
        print("FAILED:", p)
    print("arrow: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
