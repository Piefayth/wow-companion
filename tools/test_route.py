"""The arrow's way on the minimap and the world map (addon/WowCompanion_Pins/Route.lua) on a stand-in of the game
(python -I tools/guard.py tools/test_route.py; needs lupa).

  1. the minimap: each segment of the way where it lies from the player (east the west yards' difference turned,
     north up, scaled by the minimap's width over its view radius), the first from the player, cut at the
     minimap's round edge; a segment wholly past it, or on another continent, not drawn; a rotating minimap
     puts what lies the way the player faces up; each kind its colour, the legs after the one under way fainter, the outline
     under the core; a mark inside the edge drawn, one past it not
  2. clipping: random segments against a circle, their cut ends on the segment and the circle (or inside it),
     agreeing with the segment's points sampled
  3. the world map: each point where the map shown puts it (C_Map.GetMapPosFromWorldPos) times the canvas, the
     first line from where the player stands (following them), the width kept on screen as the canvas zooms, a segment with an end off the map not drawn, placed again for a
     new way or another map; the first point of the line from the player moved in place by its owner: that
     point alone placed again, both maps drawing from it
  4. no way: nothing drawn on either
  5. the layers are made with no parent and parented after (WC.ChildFrame; the stand-in's CreateFrame throws
     on a parent); a new way is on the minimap at once and on the world map at its next frame, as is the map
     opened again; a turning minimap with no facing shows no way
  7. a new way morphs from the one drawn over MORPH seconds at 60 frames a second: its first frame exactly the old
     line, no point of the line moving further in a frame than a tenth of the most the two lines lie apart (the
     smoothstep's steepest step at 60 frames a second over 0.3 s is a twelfth), its last exactly the new; on the
     world map too; a frame of it makes nothing once its buffers have grown (the collector stopped)
  8. a walk dashed (on the minimap 0.8 of DASH long, DASH + GAP apart), flowing toward its end; a flight a line;
     nothing drawn with a hard edge: every line, dash and mark of the way a texture of the soft art (RouteLine,
     RouteDot), off the pixel grid
"""
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)

ROUTE = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Pins", "Route.lua")
STAND_IN = r"""
local function widget(kind, parent)
    local w = { kind = kind, shown = true, parent = parent, level = 1 }
    local m = {}
    function m.SetAllPoints() end
    function m.SetFrameLevel(self, l) self.level = l end
    function m.GetFrameLevel(self) return self.level end
    function m.Show(self) self.shown = true end
    function m.Hide(self) self.shown = false end
    function m.IsShown(self) return self.shown end
    function m.IsVisible(self) return self.visible == nil and self.shown or self.visible end
    -- (each write into the widget's own table, made once: a draw's allocations are the code's, not the stand-in's)
    local function put(self, k, a, b, c, d, e) local t = self[k] or {} t[1], t[2], t[3], t[4], t[5] = a, b, c, d, e self[k] = t end
    function m.SetColorTexture(self, r, g, b, a) put(self, "colour", r, g, b, a) end
    function m.SetVertexColor(self, r, g, b, a) put(self, "vertex", r, g, b, a) end
    function m.SetAlpha(self, a) self.alpha = a end
    function m.SetThickness(self, t) self.thick = t end
    function m.SetSnapToPixelGrid(self, on) self.snap = on end
    function m.SetTexelSnappingBias(self, b) self.bias = b end
    function m.SetStartPoint(self, point, rel, x, y) put(self, "start", point, rel, x, y) DRAWS = DRAWS + 1 end
    function m.SetEndPoint(self, point, rel, x, y) put(self, "finish", point, rel, x, y) end
    function m.SetAtlas() end
    function m.SetTexture(self, t) self.texture = t end
    function m.SetBlendMode(self, b) self.blend = b end
    function m.AddMaskTexture() end
    function m.ClearAllPoints(self) self.at = nil end
    function m.SetPoint(self, a, rel, b, x, y) put(self, "at", a, rel, b, x, y) end
    function m.SetSize(self, w_, h) put(self, "size", w_, h) end
    function m.SetScript(self, name, fn) self[name] = fn end
    function m.RegisterEvent(self, event)
        self.events = self.events or {}
        self.events[event] = true
    end
    function m.CreateLine(self) local l = widget("Line", self) LINES[#LINES + 1] = l return l end
    function m.CreateTexture(self) local t = widget("Texture", self) TEXTURES[#TEXTURES + 1] = t return t end
    function m.CreateMaskTexture(self) return widget("MaskTexture", self) end
    function m.GetWidth(self) return self.width end
    function m.GetHeight(self) return self.height end
    return setmetatable(w, { __index = function(_, k) if m[k] or k:match("^%l") then return m[k] end error("the stand-in lacks " .. k, 2) end })
end
LINES, TEXTURES, FRAMES, DRAWS, PLACED = {}, {}, {}, 0, 0
function frameOf(parent) for _, f in ipairs(FRAMES) do if f.parent == parent then return f end end end
function linesOf(frame) local out = {} for _, l in ipairs(LINES) do if l.parent == frame and l.shown and l.thick then out[#out + 1] = l end end return out end
function marksOf(frame, size) local out = {} for _, t in ipairs(TEXTURES) do if t.parent == frame and t.shown and t.at and t.size and t.size[1] == size then out[#out + 1] = t end end return out end
function CreateFrame(kind, name, parent)
    if parent then error("a frame made with a parent (docs/game-code-rules.md: WC.ChildFrame)", 2) end
    local f = widget(kind)
    FRAMES[#FRAMES + 1] = f
    return f
end
WC = { ChildFrame = function(kind, parent) local f = CreateFrame(kind) f.parent = parent return f end }
Minimap = widget("Frame")
Minimap.width = 140
RADIUS, ROTATE, FACING = 200, "0", 0
C_Minimap = { GetViewRadius = function() return RADIUS end }
function GetCVar() return ROTATE end
function GetPlayerFacing() return FACING end
TICK = nil
-- the game's clock: STEP seconds on at every read (1: any morph of a new way over at once; 0: held at NOW)
NOW, STEP = 0, 1
function GetTime() NOW = NOW + STEP return NOW end
C_Timer = { NewTicker = function(_, fn) TICK = fn return { Cancel = function() if TICK == fn then TICK = nil end end } end }
-- (the type names the stand-in's type() reads kept, as the game's own C function never makes one: collected, the next
-- read made the name again, 31 bytes counted as the frame's)
TYPE_NAMES = { "number", "string", "table", "boolean", "nil", "function" }
issecretvalue = function(v) return type(v) == "table" and v.secret end
PLAYER = { 0, 0, 1 }
function UnitPosition() if not PLAYER then error("hidden") end return PLAYER[1], PLAYER[2], 0, PLAYER[3] end
WCPins = {}
function CreateVector2D(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
-- the world map: map 900 covers continent 1 from north 1000, west 1000, 2000 yards a side
SHOWN, MAPSHOWN, CANVASSCALE = 900, true, 2
C_Map = { GetMapPosFromWorldPos = function(c, v, map)
    PLACED = PLACED + 1
    if c ~= 1 or map ~= 900 then return nil end
    local x, y = (1000 - v.y) / 2000, (1000 - v.x) / 2000
    if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    return map, CreateVector2D(x, y)
end }
CANVAS = widget("Frame")
CANVAS.width, CANVAS.height = 1000, 800
WorldMapFrame = { IsShown = function() return MAPSHOWN end, GetMapID = function() return SHOWN end,
    GetCanvas = function() return CANVAS end, GetCanvasScale = function() return CANVASSCALE end }
"""


def saved_route_settings(pins):
    lua = luagame.runtime()
    lua.execute(STAND_IN)
    lua.execute("WC.Saved = function() end; WC.SettingsPage = { Add = function() end, Remove = function() end }")
    lua.execute(pins)
    lua.execute("""
        local places = { { map = 900, x = 50, y = 50 } }
        WowCompanionPinsDB = { routeStyle = "Glow", routeDot = "Large", pins = places }
        for _, f in ipairs(FRAMES) do
            if f.events and f.events.ADDON_LOADED then f:OnEvent("ADDON_LOADED", "WowCompanion_Pins") end
        end
        assert(not WowCompanionPinsDB.routeStyle and not WowCompanionPinsDB.routeDot
            and WowCompanionPinsDB.pins == places, "obsolete route settings survived addon load")
        WowCompanionPinsDB.routeStyle, WowCompanionPinsDB.routeDot = "Dots", "Small"
    """)
    lua.execute(pins)
    lua.execute("assert(not WowCompanionPinsDB.routeStyle and not WowCompanionPinsDB.routeDot)")


def main():
    lua = luagame.runtime()
    lua.execute(STAND_IN)
    pins = open(os.path.join(os.path.dirname(ROUTE), "Pins.lua"), encoding="utf-8").read()
    saved_route_settings(pins)
    lua.execute(pins[pins.index("-- where a world point"):pins.index("WC.Saved(")])  # WCPins.OnMinimap, Pins.lua's
    lua.execute(open(ROUTE, encoding="utf-8").read())
    G = lua.globals()
    problems = []
    for f in list(G.FRAMES.values()):  # logged in: the layers made
        if f.OnEvent:
            f.OnEvent(None, "PLAYER_LOGIN")
    world = lua.eval("frameOf")(G.CANVAS)
    texturesOf = lua.eval("function(frame) local out = {} for _, t in ipairs(TEXTURES) do if t.parent == frame and t.shown then out[#out + 1] = t end end return out end")

    def table(rows):
        return lua.table_from([lua.table_from(r) if isinstance(r, dict) else r for r in rows])

    def pts(*ps):
        return table([{"x": x, "y": y} for x, y in ps])

    def shown(frame):
        out = list(lua.eval("linesOf")(frame).values())
        cores = [l for l in out if l.vertex and tuple(l.vertex.values())[:3] != (0, 0, 0)]
        edges = [l for l in out if l.vertex and tuple(l.vertex.values())[:3] == (0, 0, 0)]
        return cores, edges

    def ends(line):
        return (line.start[3], line.start[4]), (line.finish[3], line.finish[4])

    # 1: the player at north 0, west 0 on continent 1; the minimap 140 wide over 200 yards: 0.35 px a yard (the lines
    # here boats' and flights', drawn whole; a walk's dashes are 8's)
    half, scale = 70, 70 / 200
    way = {"c": 1, "kind": "ride", "from": True, "pts": pts((50, 0), (50, -100))}
    later = {"c": 1, "kind": "flight", "later": True, "pts": pts((50, -100), (900, -100))}
    away = {"c": 1, "kind": "ride", "later": True, "pts": pts((500, 500), (600, 600))}
    other = {"c": 2, "kind": "ride", "pts": pts((0, 0), (10, 0))}
    G.WCPins.Route(table([way, later, away, other]), table([{"c": 1, "x": 50, "y": -100}, {"c": 1, "x": 900, "y": 0}]))
    mini = lua.eval("frameOf")(G.Minimap)
    def tick_mini():
        fn = G.rawget(mini, "OnUpdate")
        if fn:
            fn(mini, 0.016)
    tick_mini()
    cores, edges = shown(mini)
    want = [((0, 0), (0, 50 * scale)), ((0, 50 * scale), (100 * scale, 50 * scale))]
    got = [ends(l) for l in cores]
    r = half - 2
    flight = [g for g in got if g not in want]
    ok = len(cores) == 3 and all(any(max(abs(a - b) for a, b in zip(sum(g, ()), sum(w, ()))) < 1e-9 for g in got) for w in want)
    if not ok:
        problems.append("1 the walk's segments where they lie from the player: %s" % got)
    if len(flight) != 1 or abs(math.hypot(*flight[0][1]) - r) > 1e-6 or abs(flight[0][0][0] - 100 * scale) > 1e-9:
        problems.append("1 the flight cut at the minimap's edge: %s" % flight)
    kinds = sorted((tuple(round(c, 2) for c in tuple(l.vertex.values())[:3]), round(tuple(l.vertex.values())[3], 2)) for l in cores)
    if kinds != [((0.45, 0.85, 0.7), 1), ((0.45, 0.85, 0.7), 1), ((0.55, 0.78, 1), 0.45)]:
        problems.append("1 colours and fainter later legs: %s" % kinds)
    # (each a pixel wider each side than its width, where its texture falls off: the soft edge)
    if len(edges) != 3 or any(e.thick != 7 for e in edges) or any(c.thick != 5 for c in cores):
        problems.append("1 an outline under each core: %d, %s" % (len(edges), [e.thick for e in edges]))
    marks = list(lua.eval("marksOf")(mini, 9).values())
    if len(marks) != 1 or (marks[0].at[4], marks[0].at[5]) != (100 * scale, 50 * scale):
        problems.append("1 the mark inside the edge, not the one past it: %d" % len(marks))
    # a rotating minimap: what lies the way the player faces (0.5 rad from north toward the west) is up
    G.ROTATE, G.FACING = "1", 0.5
    ahead = {"c": 1, "kind": "ride", "from": True, "pts": pts((60 * math.cos(0.5), 60 * math.sin(0.5)))}
    G.WCPins.Route(table([ahead]), None)
    tick_mini()
    cores, _ = shown(mini)
    if len(cores) != 1 or max(abs(a - b) for a, b in zip(ends(cores[0])[1], (0, 60 * scale))) > 1e-9:
        problems.append("1 a rotating minimap: ahead not up: %s" % [ends(l) for l in cores])
    G.ROTATE, G.FACING = "0", 0
    G.WCPins.Route(table([way, later, away, other]), table([{"c": 1, "x": 50, "y": -100}, {"c": 1, "x": 900, "y": 0}]))

    # 2: clipping against a circle
    rnd = random.Random(3)
    clip = G.WCPins.Clip
    for _ in range(400):
        ax, ay, bx, by = (rnd.uniform(-150, 150) for _ in range(4))
        R = 70
        got = clip(ax, ay, bx, by, R)
        inside = [(ax + (bx - ax) * t / 200, ay + (by - ay) * t / 200) for t in range(201)
                  if math.hypot(ax + (bx - ax) * t / 200, ay + (by - ay) * t / 200) < R - 1e-6]
        if got is None or got[0] is None:
            if len(inside) > 1:
                problems.append("2 a segment inside the circle not drawn: %s" % ((ax, ay, bx, by),))
            continue
        x0, y0, x1, y1 = got
        for x, y in ((x0, y0), (x1, y1)):
            cross = abs((bx - ax) * (y - ay) - (by - ay) * (x - ax))
            if cross > 1e-6 * max(1, math.hypot(bx - ax, by - ay)) or math.hypot(x, y) > R + 1e-6:
                problems.append("2 a cut end off the segment or the circle: %s" % ((ax, ay, bx, by),))
        if inside and (min(math.dist(p, (x0, y0)) for p in inside) > 2 or min(math.dist(p, (x1, y1)) for p in inside) > 2):
            problems.append("2 a cut not where the segment's inside points are: %s" % ((ax, ay, bx, by),))
        if len(problems) > 6:
            break

    # 3: the world map (its stand-in: x = (1000 - west) / 2000, y = (1000 - north) / 2000)
    world.OnUpdate(world, 0.2)
    cores, edges = shown(world)
    W, H = 1000, 800

    def wpos(n, w):
        return (1000 - w) / 2000 * W, -(1000 - n) / 2000 * H
    want = [(wpos(0, 0), wpos(50, 0)), (wpos(50, 0), wpos(50, -100)), (wpos(50, -100), wpos(900, -100)), (wpos(500, 500), wpos(600, 600))]
    got = [ends(l) for l in cores]
    if sorted(got) != sorted(want) or any(l.thick != 4 for l in cores):
        problems.append("3 the world map's segments where the map puts them: %s" % got)
    wmarks = list(lua.eval("marksOf")(world, 6.5).values())
    if [(m.at[4], m.at[5]) for m in wmarks] != [wpos(50, -100), wpos(900, 0)]:
        problems.append("3 the world map's marks where the map puts them: %s" % [(m.at[4], m.at[5]) for m in wmarks])
    # nothing changed: nothing placed or drawn again; the canvas zoomed alone: drawn again, nothing placed
    draws, placed = G.DRAWS, G.PLACED
    world.OnUpdate(world, 0.2)
    if (G.DRAWS, G.PLACED) != (draws, placed):
        problems.append("3 a tick with nothing changed drew %d and placed %d" % (G.DRAWS - draws, G.PLACED - placed))
    G.CANVASSCALE = 4
    world.OnUpdate(world, 0.2)
    if G.DRAWS == draws or G.PLACED != placed or any(l.thick != 3 for l in shown(world)[0]):
        problems.append("3 the canvas zoomed: not drawn again at its width, or placed again")
    G.CANVASSCALE = 2
    # the player's place hidden (the read throws): the way hidden on both maps until it is not
    player, G.PLAYER = G.PLAYER, None
    world.OnUpdate(world, 0.2)
    tick_mini()
    if shown(world)[0] or shown(mini)[0] or list(lua.eval("marksOf")(world, 6.5).values()):
        problems.append("3 a draw that threw left the way drawn")
    G.PLAYER = player
    world.OnUpdate(world, 0.2)
    tick_mini()
    if len(shown(world)[0]) != 4 or len(shown(mini)[0]) != 3:
        problems.append("3 the way not drawn again after a draw that threw")
    # the first point of the line from the player moved in place (the point of the way in sight slides): both
    # maps draw to it, the world map placing that one point again
    first = way["pts"][1]
    first.x, first.y = 40, -20
    placed = G.PLACED
    world.OnUpdate(world, 0.2)
    tick_mini()
    if (wpos(0, 0), wpos(40, -20)) not in [ends(l) for l in shown(world)[0]] or (wpos(40, -20), wpos(50, -100)) not in [ends(l) for l in shown(world)[0]]:
        problems.append("3 the first point moved in place: the world map not drawn to it")
    if G.PLACED - placed != 1:
        problems.append("3 the first point moved in place: %d points placed again" % (G.PLACED - placed))
    if ((0, 0), (20 * scale, 40 * scale)) not in [ends(l) for l in shown(mini)[0]]:
        problems.append("3 the first point moved in place: the minimap not drawn to it: %s" % [ends(l) for l in shown(mini)[0]])
    first.x, first.y = 50, 0
    world.OnUpdate(world, 0.2)
    tick_mini()
    # the player moved: the segment from them follows
    G.PLAYER = lua.table_from([20, 10, 1])
    world.OnUpdate(world, 0.2)
    cores, _ = shown(world)
    if (wpos(20, 10), wpos(50, 0)) not in [ends(l) for l in cores]:
        problems.append("3 the player moved, the segment from them not with them")
    G.PLAYER = lua.table_from([0, 0, 1])
    # a point off the map: its segments not drawn; a new way placed again
    G.WCPins.Route(table([{"c": 1, "kind": "ride", "pts": pts((0, 0), (5000, 0), (10, 10))}]), None)
    world.OnUpdate(world, 0.2)
    cores, _ = shown(world)
    if cores:
        problems.append("3 a segment with an end off the map drawn: %d" % len(cores))
    G.WCPins.Route(table([{"c": 1, "kind": "ride", "pts": pts((0, 0), (10, 10))}]), None)
    G.CANVASSCALE = 4
    world.OnUpdate(world, 0.2)
    cores, _ = shown(world)
    if len(cores) != 1 or ends(cores[0]) != (wpos(0, 0), wpos(10, 10)) or cores[0].thick != 3:
        problems.append("3 a new way, zoomed: %s" % [ends(l) for l in cores])
    G.SHOWN = 901
    world.OnUpdate(world, 0.2)
    if shown(world)[0]:
        problems.append("3 another map (where none is placed): drawn")
    G.SHOWN = 900

    # Two visible runs split by an unprojectable waypoint draw exactly as those runs do
    # individually, including the segment attached to the player.
    G.STEP = 0
    def world_walks(lines):
        G.WCPins.Route(None, None)
        G.WCPins.Route(table(lines), None)
        world.OnUpdate(world, 0.2)
        return sorted(ends(l) for l in shown(world)[0])
    before_gap = ((100, 0), (500, 0))
    after_gap = ((200, 300), (600, 300))
    runs = world_walks([{"c": 1, "kind": "walk", "from": True, "pts": pts(*before_gap)},
                        {"c": 1, "kind": "walk", "pts": pts(*after_gap)}])
    partial = world_walks([{"c": 1, "kind": "walk", "from": True,
                            "pts": pts(*before_gap, (5000, 0), *after_gap)}])
    assert len(runs) > 3 and partial == runs, (len(partial), len(runs))
    # Replace a route on 900, then switch projections before the first frame of its morph.
    lua.execute("""
        local project = C_Map.GetMapPosFromWorldPos
        function C_Map.GetMapPosFromWorldPos(c, v, map)
            if map ~= 901 then return project(c, v, map) end
            local _, p = project(c, v, 900)
            if p then return 901, CreateVector2D(1 - p.x, p.y) end
        end
    """)
    G.WCPins.Route(None, None)
    G.WCPins.Route(table([{"c": 1, "kind": "ride", "pts": pts((0, 600), (0, 400))}]), None)
    world.OnUpdate(world, 0.2)
    assert ends(shown(world)[0][0])[0][0] == 200
    G.WCPins.Route(table([{"c": 1, "kind": "ride", "pts": pts((0, 420), (0, 200))}]), None)
    G.SHOWN = 901
    world.OnUpdate(world, 1 / 60)
    assert ends(shown(world)[0][0])[0][0] == 710, "new map drew the previous projection"
    G.SHOWN = 900
    G.STEP = 1

    # 5: a new way drawn on the minimap at once, on the world map at its next frame however soon; the map
    # opened again draws at its first frame; a turning minimap with no facing shows nothing
    G.WCPins.Route(table([way]), None)
    if len(shown(mini)[0]) != 2:
        problems.append("5 a new way not on the minimap at once: %d" % len(shown(mini)[0]))
    world.OnUpdate(world, 0.001)
    if len(shown(world)[0]) != 2:
        problems.append("5 a new way not on the world map at its next frame: %d" % len(shown(world)[0]))
    world.OnUpdate(world, 0.05)
    G.WCPins.Route(None, None)
    G.WCPins.Route(table([way, later]), None)
    lua.execute("local d = WorldMapFrame.IsShown MAPSHOWN = false")
    world.OnUpdate(world, 0.2)
    G.MAPSHOWN = True
    world.OnShow(world)
    world.OnUpdate(world, 0.001)
    if len(shown(world)[0]) != 3:
        problems.append("5 the map opened again: the way not drawn at its first frame: %d" % len(shown(world)[0]))
    G.ROTATE, G.FACING = "1", None
    tick_mini()
    if shown(mini)[0]:
        problems.append("5 a turning minimap with no facing: the way drawn")
    G.ROTATE, G.FACING = "0", 0

    # 6: minimap dirty check (idle tick does zero draws), hidden minimap skipped, secret values do not throw
    #    and keep non-player world map legs visible, and unchanged laterLegs/marks reuse world-map projections
    later_tbl = lua.table_from(later)
    marks_tbl = table([{"c": 1, "x": 50, "y": -100}])
    way1 = lua.table_from({"c": 1, "kind": "ride", "from": True, "pts": pts((50, 0), (50, -100))})
    way2 = lua.table_from({"c": 1, "kind": "ride", "from": True, "pts": pts((50, -50), (50, -100))})
    G.WCPins.Route(lua.table_from([way1, later_tbl]), marks_tbl)
    world.OnUpdate(world, 0.2)
    tick_mini()
    idle_draws = G.DRAWS
    tick_mini()
    tick_mini()
    if G.DRAWS != idle_draws:
        problems.append("6 idle minimap ticks drew %d times" % (G.DRAWS - idle_draws))
    # advancing the first leg reuses laterLegs and marks projections on world map (only way2's 2 pts placed)
    placed_before = G.PLACED
    G.WCPins.Route(lua.table_from([way2, later_tbl]), marks_tbl)
    world.OnUpdate(world, 0.2)
    if G.PLACED - placed_before != 2:
        problems.append("6 the first leg advanced re-projected laterLegs/marks: %d placed" % (G.PLACED - placed_before))
    # detaching line.from hides player-origin segment without dropping the rest
    way2["from"] = False
    tick_mini()
    world.OnUpdate(world, 0.2)
    if (wpos(0, 0), wpos(50, -50)) in [ends(l) for l in shown(world)[0]] or len(shown(world)[0]) != 2:
        problems.append("6 detaching line.from did not drop player segment cleanly: %s" % [ends(l) for l in shown(world)[0]])
    way2["from"] = True
    tick_mini()
    world.OnUpdate(world, 0.2)
    # secret values in UnitPosition / GetPlayerFacing must not throw or hide non-player world-map legs
    secret_val = lua.table_from({"secret": True})
    saved_player = G.PLAYER
    G.PLAYER = lua.table_from([secret_val, secret_val, 1])
    tick_mini()
    world.OnUpdate(world, 0.2)
    if G.WCPins.routeError or G.WCPins.routeMapError:
        problems.append("6 secret UnitPosition threw: %s / %s" % (G.WCPins.routeError, G.WCPins.routeMapError))
    if shown(mini)[0] or len(shown(world)[0]) != 2:
        problems.append("6 secret UnitPosition did not hide minimap or keep non-player world legs: %d / %d" % (len(shown(mini)[0]), len(shown(world)[0])))
    G.PLAYER = saved_player
    G.ROTATE, G.FACING = "1", secret_val
    tick_mini()
    if G.WCPins.routeError or shown(mini)[0]:
        problems.append("6 secret GetPlayerFacing threw or drew: %s" % G.WCPins.routeError)
    G.ROTATE, G.FACING = "0", 0
    tick_mini()
    G.Minimap.visible = False
    G.PLAYER = lua.table_from([10, 10, 1])
    hidden_draws = G.DRAWS
    tick_mini()
    if G.DRAWS != hidden_draws:
        problems.append("6 hidden minimap still drew: %d" % (G.DRAWS - hidden_draws))
    G.Minimap.visible = True
    G.PLAYER = lua.table_from([0, 0, 1])

    # 7: the morph, the clock held and stepped by a frame
    G.STEP = 0
    old = lua.table_from({"c": 1, "kind": "ride", "from": True, "pts": pts((50, 0), (50, -100))})
    new = lua.table_from({"c": 1, "kind": "ride", "from": True, "pts": pts((0, 60), (80, 60), (120, 0))})
    G.WCPins.Route(table([old]), None)
    G.NOW = G.NOW + 1
    tick_mini()
    world.OnUpdate(world, 0.2)

    def poly(frame):
        cores = shown(frame)[0]
        out = [ends(cores[0])[0]] if cores else []
        for l in cores:
            out.append(ends(l)[1])
        return out

    before, before_w = poly(mini), poly(world)
    G.WCPins.Route(table([new]), None)
    frames, frames_w = [poly(mini)], []
    world.OnUpdate(world, 0.016)
    frames_w.append(poly(world))
    for _ in range(int(0.3 * 60) + 3):
        G.NOW = G.NOW + 1 / 60
        tick_mini()
        world.OnUpdate(world, 1 / 60)
        frames.append(poly(mini))
        frames_w.append(poly(world))
    G.NOW = G.NOW + 1
    G.WCPins.Route(table([new]), None)  # (drawn alone: what the new way draws, to compare the morph's end with)
    G.NOW = G.NOW + 1
    tick_mini()
    world.OnUpdate(world, 0.2)
    final, final_w = poly(mini), poly(world)
    def on(pt, line):  # (the distance from pt to polyline line)
        best = math.inf
        for a, b in zip(line, line[1:]):
            ex, ey = b[0] - a[0], b[1] - a[1]
            l2 = ex * ex + ey * ey
            t = max(0, min(1, ((pt[0] - a[0]) * ex + (pt[1] - a[1]) * ey) / l2)) if l2 else 0
            best = min(best, math.dist(pt, (a[0] + ex * t, a[1] + ey * t)))
        return best

    def same(p1, p2):  # (the same line: each one's points on the other, whatever points it is drawn through)
        return p1 and p2 and all(on(q, p2) < 1e-6 for q in p1) and all(on(q, p1) < 1e-6 for q in p2)

    for name, fr, first, last in (("minimap", frames, before, final), ("world map", frames_w, before_w, final_w)):
        if not same(fr[0], first):
            problems.append("7 %s: the morph's first frame not the old line: %s against %s" % (name, fr[0], first))
        if not same(fr[-1], last):
            problems.append("7 %s: the morph's end not the new line: %s against %s" % (name, fr[-1], last))
        apart = max(math.dist(a, b) for f in fr for a, b in zip(fr[0], f)) if fr else 0
        steps = [max(math.dist(a, b) for a, b in zip(f0, f1)) for f0, f1 in zip(fr, fr[1:]) if len(f0) == len(f1)]
        if not steps or max(steps) > apart / 10 + 1e-9:
            problems.append("7 %s: a frame moved the line %.2f px of %.2f apart" % (name, max(steps or [0]), apart))
    made = lua.eval('''function(mini, world)
        local function tick() mini.OnUpdate(mini, 1 / 60) end
        local route = WCPins.Route
        local old, new = { OLD }, { NEW }
        -- (the morph run through once, so the pools and buffers have grown, then again to the same frame)
        for pass = 1, 2 do
            NOW = NOW + 1
            route(old, nil)
            NOW = NOW + 1
            tick() world.OnUpdate(world, 0.2)
            route(new, nil)
            for f = 1, pass == 1 and 30 or 3 do
                NOW = NOW + 1 / 60
                tick() world.OnUpdate(world, 0.016)
            end
        end
        -- (the collection trims Lua's stack, and a frame deeper than the last grows it back, the collector's and not the
        -- frame's: grown back at once past any frame's need, as test_arrow's QUIET)
        -- (and the calls' records, which the collection halves too: grown back by calls nested deeper than a frame's)
        collectgarbage() collectgarbage("stop")
        unpack({}, 1, 7900)
        local function deep(n) if n > 0 then return deep(n - 1) + 0 end return 0 end
        deep(200)
        local before = collectgarbage("count")
        NOW = NOW + 1 / 60
        tick() world.OnUpdate(world, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        return made
    end''')
    G.OLD, G.NEW = old, new
    m = made(mini, world)
    if m > 0:
        problems.append("7 a frame of the morph made %s KB" % m)

    # 8: the walk dashed, the morph over; nothing with a hard edge
    G.NOW = G.NOW + 1
    straight = lua.table_from({"c": 1, "kind": "walk", "from": True, "pts": pts((150, 0))})
    flight = lua.table_from({"c": 1, "kind": "flight", "later": True, "pts": pts((150, 0), (150, 100))})
    G.WCPins.Route(table([straight, flight]), table([{"c": 1, "x": 150, "y": 0}]))
    G.NOW = G.NOW + 1
    tick_mini()

    def dashes():
        return [l for l in shown(mini)[0] if l.vertex and tuple(l.vertex.values())[:3] == (1, 0.82, 0)]

    ds = dashes()
    lengths = [round(math.dist(*ends(l)), 6) for l in ds]
    # (the first and last cut, at the minimap's edge and at the player)
    if not ds or any(abs(x - 7 * 0.8) > 1e-6 for x in lengths[1:-1]):
        problems.append("8 the walk not dashed %.1f long: %s" % (7 * 0.8, lengths))
    starts = sorted(ends(l)[0][1] for l in ds)
    gaps = [round(b - a, 6) for a, b in zip(starts, starts[1:])]
    if any(abs(g - 12 * 0.8) > 1e-6 for g in gaps[1:-1]):
        problems.append("8 the dashes not %.1f apart: %s" % (12 * 0.8, gaps))
    flights = [l for l in shown(mini)[0] if l.vertex and tuple(l.vertex.values())[:3] == (0.55, 0.78, 1)]
    if len(flights) != 1:
        problems.append("8 the flight not one line: %d" % len(flights))
    # flowing toward the walk's end (up the minimap: north)
    G.NOW = G.NOW + 0.1
    tick_mini()
    starts2 = sorted(ends(l)[0][1] for l in dashes())
    moved = [b - a for a, b in zip(starts, starts2) if abs(b - a) < 12 * 0.8 / 2]
    if not moved or any(abs(mv - 0.67 * 12 * 0.8 * 0.1) > 1e-6 for mv in moved[1:-1]):
        problems.append("8 the dashes not flowing toward the end: %s" % moved[:4])
    world.OnUpdate(world, 0.2)
    drawn = [t for f in (mini, world) for t in list(lua.eval("linesOf")(f).values()) + list(texturesOf(f).values())]
    hard = [t for t in drawn if t.colour or t.snap is not False or t.bias != 0
            or not (t.texture and ("RouteLine" in t.texture or "RouteDot" in t.texture))]
    if not drawn or hard:
        problems.append("8 drawn with a hard edge: %d of %d" % (len(hard), len(drawn)))
    G.STEP = 1

    # The whole walk misses the minimap. Clip its one segment once, then idle until the view moves.
    G.WCPins.Route(None, None)
    lua.execute("CLIPS = 0 local clip = WCPins.Clip; function WCPins.Clip(...) CLIPS = CLIPS + 1 return clip(...) end")
    G.PLAYER = lua.table_from([0, 0, 1])
    G.WCPins.Route(table([{"c": 1, "kind": "walk", "pts": pts((1000, 0), (11000, 0))}]), None)
    initial = G.CLIPS
    tick_mini()
    assert initial == 1 and G.CLIPS == initial and not dashes(), (initial, G.CLIPS)
    G.PLAYER[1] = 6000
    G.NOW, G.STEP = 0, 0
    tick_mini()
    assert G.CLIPS == initial + 1 and dashes(), "moving into a long walk must reveal its dashes"
    # At phase zero every dash starts a whole spacing back from the distant endpoint.
    top = (11000 - 6000) * scale
    expected = []
    for i in range(1, math.ceil((top + r) / (12 * 0.8)) + 1):
        hi = top - i * 12 * 0.8
        lo = hi - 7 * 0.8
        if lo < r and hi > -r:
            expected.append((min(hi, r), max(lo, -r)))
    actual = [(a[1], b[1]) for a, b in map(ends, dashes())]
    assert len(actual) == len(expected) and all(math.dist(a, b) < 1e-8 for a, b in zip(actual, expected))

    # 4: no way
    G.WCPins.Route(None, None)
    world.OnUpdate(world, 0.2)
    if (G.rawget(mini, "OnUpdate") is not None or shown(mini)[0] or shown(world)[0] or list(lua.eval("marksOf")(mini, 9).values())
            or any(t.at for t in texturesOf(world).values())):
        problems.append("4 no way, yet drawn")

    # Chained mid-morph route updates must never accumulate redundant collinear/sub-pixel points or explode segment pools.
    G.PLAYER = lua.table_from([0, 0, 1])
    G.NOW, G.STEP = 100, 0
    osc_a = lua.table_from({"c": 1, "kind": "walk", "from": True, "pts": pts(
        (10, 4), (25, 14), (45, 20), (65, 24), (85, 30), (105, 36), (125, 42), (145, 48), (165, 54), (185, 60))})
    osc_b = lua.table_from({"c": 1, "kind": "walk", "from": True, "pts": pts(
        (25, 14), (45, 20), (65, 24), (85, 30), (105, 36), (125, 42), (145, 48), (165, 54), (185, 60))})
    for step_i in range(250):
        G.NOW = G.NOW + 1 / 60
        G.WCPins.Route(table([osc_a if step_i % 2 == 0 else osc_b]), None)
        tick_mini()
        world.OnUpdate(world, 1 / 60)
    mini_segs = lua.eval("#WC.Kept('Route').miniPool.segs")
    world_segs = lua.eval("#WC.Kept('Route').worldPool.segs")
    if mini_segs > 60 or world_segs > 120:
        problems.append("chained mid-morph blew up segment pools: mini=%d world=%d" % (mini_segs, world_segs))
    G.WCPins.Route(None, None)
    world.OnUpdate(world, 0.2)
    G.STEP = 1

    # Dev-load after drawing the retired dot style. Its existing regions belong to the
    # old pools and stay visible until that renderer releases them.
    lua.execute("""
        OLD_DOTS = {}
        local k = WC.Kept("Route")
        for _, p in ipairs({ k.miniPool, k.worldPool }) do
            local dot = { under = p.frame:CreateTexture(), core = p.frame:CreateTexture() }
            OLD_DOTS[#OLD_DOTS + 1] = dot
            p.dots, p.dot = { dot }, function() return dot end
        end
    """)
    lua.execute(open(ROUTE, encoding="utf-8").read())
    lua.execute("""
        local k = WC.Kept("Route")
        for i, p in ipairs({ k.miniPool, k.worldPool }) do
            assert(not (p.dots or p.dot or OLD_DOTS[i].under:IsShown() or OLD_DOTS[i].core:IsShown()),
                "dev-load retained the previous style's dots")
        end
    """)

    for p in problems:
        print("FAILED:", p)
    print("route: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
