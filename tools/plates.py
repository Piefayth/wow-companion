"""The nameplate triangulation analysis: reads the plate probe's save (tools/plate_probe, the
addon Harvest_PlateProbe; its lines are described at the top of its Probe.lua) and says what
nameplates, interaction distances, range checks and a plate's place on the screen tell of
where a creature stands.

    python -I tools/plates.py install|remove   put the probe in the game's AddOns folder, or take it
                                               out (a new folder: the game needs a full restart)
    python -I tools/plates.py runs             the runs saved: step, who, length, lines
    python -I tools/plates.py [report] [--save PATH] [--runs 3,4,...]
                                               the whole analysis over the runs (all by default)

What it solves, from nothing assumed but the probe's lines:
- truth: each watched creature's spot (from the runs watching one creature or ID; an "all"
  run's lines are only placed and scored, never measured from), by a least-squares circle through the player's places
  where interaction distance 1 switched (the ring's radius solved too, with its residuals and
  how many of 8 sides around it were crossed); in 3D (a sphere, the creature's height solved)
  when the crossings' heights differ;
- the other rings: interaction distances 2-4 and each range check that answered, radius solved
  against that truth;
- reach: each plate edge's distance from the truth, coming and going, in 2D and 3D, with the
  player's speed toward or away from the creature, and by least squares the reach coming, the
  reach going and the latency (seconds) that best explain them (d = R + latency * radial speed);
- why each plate went: dead, a loading screen, a fight, at the reach, or nearer than it (a cause
  that is not distance), and for creatures with no truth whether an interaction distance held;
- bearings: the camera (focal length in pixels, its distance behind the player, its pitch, its yaw
  against the player's facing, the plate's height above the camera's pivot) fitted to every
  screen place of a creature with a truth, and the bearing error that is left, in degrees;
- fixes: each creature of an "all" run placed from its plate edges alone, its ring crossings
  alone, its plate's screen places alone (with the camera fitted above), and all together;
  scored against its own truth when it has one, else the database's spawns (the nearest and the
  second nearest are both said: a spawn list is no truth);
- precision: what saving a place in thousandths of the map (Harvest's journal) loses.
"""
import glob
import math
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

HERE = os.path.dirname(os.path.abspath(__file__))
PROBE = os.path.join(HERE, "plate_probe")
NAME = "Harvest_PlateProbe"
POLL = 0.05  # the probe's sampling, seconds


# ---------- small numerics (no numpy here) ----------

def solve(a, b):
    """x with a x = b (Gaussian elimination, partial pivoting); None when singular."""
    n = len(b)
    m = [list(a[i]) + [b[i]] for i in range(n)]
    for c in range(n):
        p = max(range(c, n), key=lambda r: abs(m[r][c]))
        if abs(m[p][c]) < 1e-12:
            return None
        m[c], m[p] = m[p], m[c]
        for r in range(n):
            if r != c:
                f = m[r][c] / m[c][c]
                for k in range(c, n + 1):
                    m[r][k] -= f * m[c][k]
    return [m[i][n] / m[i][i] for i in range(n)]


def lm(resid, x0, iters=200):
    """Levenberg-Marquardt on resid(x) -> [residual]: (x, sum of squares, residuals)."""
    x = list(x0)
    r = resid(x)
    cost = sum(v * v for v in r)
    lam = 1e-3
    for _ in range(iters):
        cols = []
        for j in range(len(x)):
            h = 1e-6 * max(1.0, abs(x[j]))
            xj = list(x)
            xj[j] += h
            rj = resid(xj)
            cols.append([(rj[i] - r[i]) / h for i in range(len(r))])
        n = len(x)
        a = [[sum(cols[i][k] * cols[j][k] for k in range(len(r))) for j in range(n)] for i in range(n)]
        g = [sum(cols[i][k] * r[k] for k in range(len(r))) for i in range(n)]
        improved = False
        while lam < 1e12:
            damped = [[a[i][j] + (lam * max(a[i][i], 1e-12) if i == j else 0) for j in range(n)] for i in range(n)]
            dx = solve(damped, [-v for v in g])
            if dx is None:
                lam *= 10
                continue
            xn = [x[i] + dx[i] for i in range(n)]
            rn = resid(xn)
            cn = sum(v * v for v in rn)
            if cn < cost:
                small = all(abs(dx[i]) < 1e-9 * max(1.0, abs(x[i])) for i in range(n))
                x, r, cost, lam, improved = xn, rn, cn, lam / 3, True
                if small:
                    return x, cost, r
                break
            lam *= 4
        if not improved:
            break
    return x, cost, r


def stats(values):
    """(n, mean, sd, min, max) of values; None when empty."""
    v = [x for x in values if x is not None]
    if not v:
        return None
    m = sum(v) / len(v)
    sd = math.sqrt(sum((x - m) ** 2 for x in v) / (len(v) - 1)) if len(v) > 1 else 0.0
    return len(v), m, sd, min(v), max(v)


def says(s, unit="yd"):
    if not s:
        return "none"
    n, m, sd, lo, hi = s
    return "%d: %.2f %s, sd %.2f, %.2f to %.2f" % (n, m, unit, sd, lo, hi)


# ---------- the save ----------

def saves():
    import game
    root = game.client() or ""
    return sorted(glob.glob(os.path.join(root, "WTF", "Account", "*", "SavedVariables", NAME + ".lua")),
                  key=os.path.getmtime)


def load(path):
    import market
    text = open(path, encoding="utf-8").read()
    at = text.find("HarvestPlateProbeDB = {")
    if at < 0:
        return {"runs": []}
    db = market.lua_table(text, text.index("{", at))
    db["runs"] = as_list(db.get("runs"))
    return db


def as_list(v):
    if isinstance(v, list):
        return v
    if isinstance(v, dict) and not v:
        return []
    if isinstance(v, dict):
        return [v[k] for k in sorted(v)]
    return []


def num(t):
    return None if t == "-" else float(t)


class Run:
    """One run's lines, parsed: the player's track, and each kind of line by GUID."""

    def __init__(self, raw, index):
        self.index = index
        self.raw = raw
        self.step = raw.get("step")
        self.who = raw.get("who")
        self.map = raw.get("map")
        self.w, self.h = raw.get("w"), raw.get("h")
        scr = raw.get("screen") or {}
        self.screen = (scr.get("w"), scr.get("h"))
        self.cvars = raw.get("cvars") or {}
        self.checks = as_list(raw.get("checks"))
        self.track = []  # (ms, east, south, z, facing)
        self.plates = []  # (ms, guid, "A"|"R", dead, sx, sy)
        self.bits = {}  # guid -> [(ms, bits)]
        self.ranges = {}  # guid -> [(ms, results)]
        self.screens = {}  # guid -> [(ms, sx, sy, behind)]
        self.spawns = {}  # guid -> [(east, south)]
        self.loading = []  # (ms, 1|0)
        self.fights = []  # (ms, 1|0)
        self.existing = set()
        self.unit = []  # (ms, ux, uy)
        self.looks = {}  # guid -> [(ms, alpha, scale, level, behind, target, soft)]
        self.scales = {}  # guid -> [(ms, the plate's effective scale, UIParent's)], not the target
        self.zooms = []  # (ms, zoom)
        self.heights = []  # (ms, z, ze) or (ms, None, why)
        self.screen_why = raw.get("screenWhy")
        self.alpha_dead = bool(raw.get("alphaDead"))
        for line in as_list(raw.get("lines")):
            p = line.split(" ")
            k = p[0]
            if k == "P":
                t = int(p[1])
                e, s, z, ux, uy, f = (num(x) for x in p[2:8])
                if e is not None:
                    self.track.append((t, e, s, z, f))
                if ux is not None and e is not None:
                    self.unit.append((e, s, ux, uy))
            elif k == "A":
                self.plates.append((int(p[1]), p[2], "A", p[6] == "1", num(p[3]), num(p[4])))
                # bits are read only while a plate is up: a change across its gap is no crossing
                self.bits.setdefault(p[2], []).append((int(p[1]), None))
                if p[3] != "-":
                    self.screens.setdefault(p[2], []).append((int(p[1]), num(p[3]), num(p[4]), p[5] == "1"))
            elif k == "R":
                self.plates.append((int(p[1]), p[2], "R", p[3] == "1", None, None))
            elif k == "E":
                self.existing.add(p[2])
            elif k == "N":
                self.bits.setdefault(p[2], []).append((int(p[1]), int(p[3])))
            elif k == "K":
                self.ranges.setdefault(p[2], []).append((int(p[1]), p[3]))
            elif k == "S":
                if p[3] != "-":
                    self.screens.setdefault(p[2], []).append((int(p[1]), num(p[3]), num(p[4]), p[5] == "1"))
            elif k == "D":
                self.spawns[p[1]] = [tuple(float(v) for v in pair.split(",")) for pair in p[3].split(";") if pair]
            elif k == "L":
                self.loading.append((int(p[1]), int(p[2])))
            elif k == "F":
                self.fights.append((int(p[1]), int(p[2])))
            elif k == "V":
                self.looks.setdefault(p[2], []).append((int(p[1]), num(p[3]), num(p[4]), int(p[5]), p[6] == "1", p[7] == "1", p[8]))
                if len(p) > 10 and p[7] != "1":
                    self.scales.setdefault(p[2], []).append((int(p[1]), num(p[9]), num(p[10])))
            elif k == "Z":
                self.zooms.append((int(p[1]), num(p[2])))
            elif k == "H":
                if p[2] == "-":
                    self.heights.append((int(p[1]), None, " ".join(p[3:])))
                else:
                    self.heights.append((int(p[1]), num(p[2]), num(p[3])))

    def at(self, t):
        """The player at ms t, linear between the samples: (east, south, z, facing), or None."""
        tr = self.track
        if not tr or t < tr[0][0] - 100:
            return None
        lo, hi = 0, len(tr) - 1
        if t <= tr[0][0]:
            return tr[0][1:]
        if t >= tr[-1][0]:
            return tr[-1][1:]  # the probe writes a sample only on a change: still since
        while hi - lo > 1:
            mid = (lo + hi) // 2
            if tr[mid][0] <= t:
                lo = mid
            else:
                hi = mid
        a, b = tr[lo], tr[hi]
        # the probe writes only changes: a gap longer than two polls was the player standing still
        if b[0] - a[0] > 2.5 * POLL * 1000:
            if t <= b[0] - POLL * 1000:
                return a[1:]
            a = (b[0] - POLL * 1000,) + a[1:]
        u = (t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 0
        z = None if a[3] is None or b[3] is None else a[3] + u * (b[3] - a[3])
        f = None
        if a[4] is not None and b[4] is not None:
            d = (b[4] - a[4] + math.pi) % (2 * math.pi) - math.pi
            f = a[4] + u * d
        return (a[1] + u * (b[1] - a[1]), a[2] + u * (b[2] - a[2]), z, f)

    def within(self, spans, t):
        on = False
        for at, v in spans:
            if at > t:
                break
            on = v == 1
        return on

    def bits_at(self, guid, t):
        """The interaction bits last read of guid by ms t; None when none since its plate came."""
        last = None
        for at, b in self.bits.get(guid, []):
            if at > t:
                break
            last = b
        return last


def crossings(run, series, test):
    """The player's places where test(value) changed in series [(ms, value)]: each taken half a
    poll before the poll that saw it (it happened between that poll and the one before)."""
    out = []
    prev = None
    for t, v in series:
        if v is None:  # a plate came again: what changed while it was away is no crossing
            prev = None
            continue
        now = test(v)
        if prev is not None and now is not None and now != prev:
            p = run.at(t - POLL * 500)
            if p:
                out.append((p[0], p[1], p[2], now))
        if now is not None:
            prev = now
    return out


# ---------- circles ----------

def kasa(pts):
    n = len(pts)
    if n < 3:
        return None
    sx = sum(p[0] for p in pts)
    sy = sum(p[1] for p in pts)
    sxx = sum(p[0] ** 2 for p in pts)
    syy = sum(p[1] ** 2 for p in pts)
    sxy = sum(p[0] * p[1] for p in pts)
    sz = sum(p[0] ** 2 + p[1] ** 2 for p in pts)
    sxz = sum(p[0] * (p[0] ** 2 + p[1] ** 2) for p in pts)
    syz = sum(p[1] * (p[0] ** 2 + p[1] ** 2) for p in pts)
    d = solve([[sxx, sxy, sx], [sxy, syy, sy], [sx, sy, n]], [-sxz, -syz, -sz])
    if not d:
        return None
    cx, cy = -d[0] / 2, -d[1] / 2
    r2 = cx * cx + cy * cy - d[2]
    return (cx, cy, math.sqrt(r2)) if r2 > 0 else None


def sides(pts, cx, cy):
    return len({int((math.atan2(p[1] - cy, p[0] - cx) + math.pi) // (math.pi / 4)) % 8 for p in pts})


def fit_circle(pts, radius=None):
    """The circle through pts [(x, y, ...)] by least squares of the distance to it: a dict with
    x, y, r, rms, n, sides; the radius held at `radius` when given. None with too few points."""
    need = 2 if radius else 3
    if len(pts) < need:
        return None
    start = kasa(pts) if len(pts) >= 3 else None
    if start is None:
        mx = sum(p[0] for p in pts) / len(pts)
        my = sum(p[1] for p in pts) / len(pts)
        start = (mx, my, radius or 1.0)
    if radius:
        x, cost, r = lm(lambda v: [math.hypot(p[0] - v[0], p[1] - v[1]) - radius for p in pts], start[:2])
        x = x + [radius]
    else:
        x, cost, r = lm(lambda v: [math.hypot(p[0] - v[0], p[1] - v[1]) - v[2] for p in pts], list(start))
    return {"x": x[0], "y": x[1], "r": x[2], "rms": math.sqrt(cost / len(pts)), "n": len(pts),
            "sides": sides(pts, x[0], x[1]), "res": r}


def fit_sphere(pts):
    """pts [(x, y, z)]: the creature's x, y, height and the reach in 3D; None when the heights
    do not differ by a yard (a flat ring says nothing of the creature's height)."""
    zs = [p[2] for p in pts if p[2] is not None]
    if len(zs) < 4 or max(zs) - min(zs) < 1:
        return None
    c = fit_circle(pts)
    if not c:
        return None
    z0 = sum(zs) / len(zs)
    use = [p for p in pts if p[2] is not None]
    x, cost, _ = lm(lambda v: [math.sqrt((p[0] - v[0]) ** 2 + (p[1] - v[1]) ** 2 + (p[2] - v[2]) ** 2) - v[3] for p in use],
                    [c["x"], c["y"], z0, c["r"]])
    return {"x": x[0], "y": x[1], "z": x[2], "r": x[3], "rms": math.sqrt(cost / len(use)), "n": len(use)}


# ---------- truth ----------

def truths(runs):
    """{guid: truth}: each creature whose interaction distance 1 switched at 3 places or more,
    all runs on one map together (a GUID names one life)."""
    pooled = {}
    for run in runs:
        for guid, series in run.bits.items():
            pts = crossings(run, series, lambda b: b % 2 == 1)
            if pts:
                pooled.setdefault((run.map, guid), []).extend(pts)
    out = {}
    for (m, guid), pts in pooled.items():
        c = fit_circle(pts)
        if c:
            c["map"], c["pts"] = m, pts
            c["sphere"] = fit_sphere(pts)
            zs = [p[2] for p in pts if p[2] is not None]
            c["z"] = c["sphere"]["z"] if c["sphere"] else (sum(zs) / len(zs) if zs else None)
            out[guid] = c
    return out


def rings(runs, truth):
    """Every other ring against the truths: interaction distances 2-4, each range check that
    answered. {name: [(guid, fit with the centre held at the truth)]}"""
    out = {}
    for run in runs:
        for guid, series in run.bits.items():
            t = truth.get(guid)
            if not t or t["map"] != run.map:
                continue
            for i, bit in ((2, 2), (3, 4), (4, 8)):
                pts = crossings(run, series, lambda b, bit=bit: b & bit != 0)
                out.setdefault("interaction %d" % i, []).extend((guid, p) for p in pts)
        for guid, series in run.ranges.items():
            t = truth.get(guid)
            if not t or t["map"] != run.map:
                continue
            for i, c in enumerate(run.checks):
                said = ""
                if c.get("max"):
                    said = " (%s yd said)" % (("%g-%g" % (c["min"], c["max"])) if c.get("min") is not None else "%g" % c["max"])
                name = "%s %s%s" % (c.get("kind"), c.get("id"), said)
                pts = crossings(run, series, lambda s, i=i: None if i >= len(s) or s[i] == "-" else s[i] == "1")
                out.setdefault(name, []).extend((guid, p) for p in pts)
    return out


def dist(t, p, three=False):
    d = math.hypot(p[0] - t["x"], p[1] - t["y"])
    if three:
        if p[2] is None or t.get("z") is None:
            return None
        return math.hypot(d, p[2] - t["z"])
    return d


def radial(run, t, ms):
    """The player's speed away from the truth at ms, yards a second (from 100 ms either side)."""
    a, b = run.at(ms - 100), run.at(ms + 100)
    if not a or not b:
        return None
    return (dist(t, b) - dist(t, a)) / 0.2


# ---------- reach ----------

def edges(runs, truth):
    """Each plate edge of a creature with a truth: dicts with run, guid, kind, ms, d2, d3, vr,
    dead, loading, fight, near (interaction bits then)."""
    out = []
    for run in runs:
        for ms, guid, kind, dead, _, _ in run.plates:
            t = truth.get(guid)
            p = run.at(ms)
            if not t or t["map"] != run.map or not p:
                continue
            out.append({"run": run, "guid": guid, "kind": kind, "ms": ms, "d2": dist(t, p), "d3": dist(t, p, True),
                        "vr": radial(run, t, ms), "dead": dead, "loading": run.within(run.loading, ms),
                        "fight": run.within(run.fights, ms), "near": near(run, guid, kind, ms)})
    return out


def near(run, guid, kind, ms):
    """The interaction bits at a plate edge: as it went, the last read; as it came, the first read
    after it (the probe reads them each poll while the plate is up)."""
    return run.bits_at(guid, ms - 1) if kind == "R" else run.bits_at(guid, ms + int(2 * POLL * 1000))


def clean(e):
    return not e["dead"] and not e["loading"] and not e["fight"] and not e["near"]


def reach_fit(es, key="d2"):
    """d = R_in [coming] + R_out [going] + latency * vr by least squares over clean edges:
    (R_in, R_out, latency, residual sd, n), None with too few."""
    use = [e for e in es if clean(e) and e[key] is not None and e["vr"] is not None]
    ins = [e for e in use if e["kind"] == "A"]
    outs = [e for e in use if e["kind"] == "R"]
    if len(ins) < 2 or len(outs) < 2 or len(use) < 4:
        return None
    rows = [(1.0 if e["kind"] == "A" else 0.0, 1.0 if e["kind"] == "R" else 0.0, e["vr"]) for e in use]
    ys = [e[key] for e in use]
    ata = [[sum(r[i] * r[j] for r in rows) for j in range(3)] for i in range(3)]
    aty = [sum(r[i] * y for r, y in zip(rows, ys)) for i in range(3)]
    x = solve(ata, aty)
    if not x:
        # every edge at one speed: no latency to tell from the reach
        x = [stats([e[key] for e in ins])[1], stats([e[key] for e in outs])[1], 0.0]
    res = [y - (r[0] * x[0] + r[1] * x[1] + r[2] * x[2]) for r, y in zip(rows, ys)]
    sd = math.sqrt(sum(v * v for v in res) / max(1, len(res) - 3))
    return {"in": x[0], "out": x[1], "latency": x[2], "sd": sd, "n": len(use)}


BURST, BURST_MS = 5, 150  # plates going together: this many within this long


def bursts(run, kind="R"):
    """The ms of each plate edge of kind that is part of a burst (BURST or more within BURST_MS)."""
    times = sorted(ms for ms, _, k, _, _, _ in run.plates if k == kind)
    out, j = set(), 0
    for i in range(len(times)):
        while times[i] - times[j] > BURST_MS:
            j += 1
        if i - j + 1 >= BURST:
            out.update(times[j:i + 1])
    return out


def causes(runs, truth, fit):
    """Why each plate went: counts by cause, and the edges nearer than the reach."""
    count, inside = {}, []
    for run in runs:
        burst = bursts(run)
        for ms, guid, kind, dead, _, _ in run.plates:
            if kind != "R":
                continue
            if ms in burst:
                why = "in a burst (%d+ within %d ms: not distance)" % (BURST, BURST_MS)
            elif dead:
                why = "dead"
            elif run.within(run.loading, ms):
                why = "a loading screen"
            elif run.within(run.fights, ms):
                why = "in a fight"
            else:
                t, p = truth.get(guid), run.at(ms)
                if t and t["map"] == run.map and p and fit:
                    d, vr = dist(t, p), radial(run, t, ms) or 0
                    expect = fit["out"] + fit["latency"] * vr
                    if abs(d - expect) <= max(2.0, 3 * fit["sd"]):
                        why = "at the reach"
                    elif d < expect:
                        why = "nearer than the reach (not distance)"
                        inside.append((run.index, ms, guid, d))
                    else:
                        why = "beyond the reach (late)"
                else:
                    b = run.bits_at(guid, ms - 1)
                    if b:
                        why = "within an interaction distance (not distance)"
                    elif b is None:
                        why = "no truth, no interaction distance read"
                    else:
                        why = "no truth, outside every interaction distance"
            count[why] = count.get(why, 0) + 1
    return count, inside


# ---------- the camera ----------

def project(cam, player, point, screen):
    """Where point (east, south, z) shows on the screen from player (east, south, z, facing) with
    cam (f, D, pitch, yaw offset, h): pixels (u right of the centre, v above it), None behind."""
    f, D, pitch, dyaw, h = cam
    pe, ps, pz, facing = player
    psi = facing + dyaw
    fwd = (-math.sin(psi), math.cos(psi), 0.0)  # east, north, up
    right = (math.cos(psi), math.sin(psi), 0.0)
    d = (math.cos(pitch) * fwd[0], math.cos(pitch) * fwd[1], -math.sin(pitch))
    up = (right[1] * d[2] - right[2] * d[1], right[2] * d[0] - right[0] * d[2], right[0] * d[1] - right[1] * d[0])
    cam_at = (pe - D * d[0], -ps - D * d[1], (pz or 0) - D * d[2])
    x = (point[0] - cam_at[0], -point[1] - cam_at[1], (point[2] or 0) + h - cam_at[2])
    depth = x[0] * d[0] + x[1] * d[1] + x[2] * d[2]
    if depth <= 0.1:
        return None
    return (f * (x[0] * right[0] + x[1] * right[1] + x[2] * right[2]) / depth,
            f * (x[0] * up[0] + x[1] * up[1] + x[2] * up[2]) / depth)


def views(runs, truth):
    """Every screen place of a creature with a truth: (player, point, observed u, v, screen)."""
    out = []
    for run in runs:
        w, h = run.screen
        if not w:
            continue
        for guid, rows in run.screens.items():
            t = truth.get(guid)
            if not t or t["map"] != run.map:
                continue
            for ms, sx, sy, behind in rows:
                p = run.at(ms)
                if not p or p[3] is None or sx is None:
                    continue
                out.append((p, (t["x"], t["y"], t.get("z") if t.get("z") is not None else p[2]), sx - w / 2, sy - h / 2, (w, h)))
    return out


def camera_fit(vs):
    """The camera that best puts each truth's plate where the screen showed it: dict with f, D,
    pitch, yaw, h, the pixel rms and the bearing rms in degrees; None with too few."""
    if len(vs) < 8:
        return None
    w = vs[0][4][0]

    def resid(c):
        out = []
        for p, x, u, v, _ in vs:
            q = project(c, p, x, None)
            if q is None:
                out += [1000.0, 1000.0]
            else:
                out += [q[0] - u, q[1] - v]
        return out

    best = None
    for pitch in (0.0, 0.3, 0.6):
        for D in (5.0, 15.0):
            x, cost, r = lm(resid, [w / 2, D, pitch, 0.0, 2.0])
            if best is None or cost < best[1]:
                best = (x, cost, r)
    x, cost, r = best
    us = r[0::2]
    bearing = [math.degrees(math.atan(abs(e) / x[0])) for e in us]
    return {"f": x[0], "D": x[1], "pitch": x[2], "yaw": x[3], "h": x[4], "px": math.sqrt(cost / len(r)),
            "bearing": math.sqrt(sum(b * b for b in bearing) / len(bearing)), "n": len(vs),
            "fov": math.degrees(2 * math.atan(w / 2 / x[0]))}


# ---------- fixes ----------

def place(resid, starts):
    """The point minimising resid from several starts: [(x, y, rms)] of the distinct minima, best first."""
    found = []
    for s in starts:
        x, cost, r = lm(resid, list(s))
        rms = math.sqrt(cost / max(1, len(r)))
        if all(math.hypot(x[0] - f[0], x[1] - f[1]) > 1.0 for f in found):
            found.append((x[0], x[1], rms))
    return sorted(found, key=lambda f: f[2])


def starts_round(pts, r):
    if not pts:
        return []
    cx = sum(p[0] for p in pts) / len(pts)
    cy = sum(p[1] for p in pts) / len(pts)
    return [(cx + r * math.cos(a * math.pi / 4), cy + r * math.sin(a * math.pi / 4)) for a in range(8)] + [(cx, cy)]


def fixes(runs, truth, fit, ring_r, cam):
    """Each creature of an "all" run (step 8) placed by each source alone and all together."""
    out = []
    for run in runs:
        if run.who != "all":
            continue
        guids = {g for _, g, *_ in run.plates} | set(run.bits) | set(run.screens)
        for guid in sorted(guids):
            row = {"run": run.index, "guid": guid, "by": {}}
            terms = {}
            # plate edges at the reach the reach fit found
            pe = []
            for ms, g, kind, dead, _, _ in run.plates:
                p = run.at(ms)
                if g != guid or dead or not p or run.within(run.loading, ms) or run.within(run.fights, ms) or near(run, g, kind, ms):
                    continue
                pe.append((p, kind, ms))
            if fit and pe:
                def edge_res(v, pe=pe):
                    out_ = []
                    for p, kind, ms in pe:
                        a, b = run.at(ms - 100), run.at(ms + 100)
                        vr = 0.0
                        if a and b:
                            vr = (math.hypot(b[0] - v[0], b[1] - v[1]) - math.hypot(a[0] - v[0], a[1] - v[1])) / 0.2
                        want = (fit["in"] if kind == "A" else fit["out"]) + fit["latency"] * vr
                        out_.append((math.hypot(p[0] - v[0], p[1] - v[1]) - want) / max(fit["sd"], 0.5))
                    return out_
                terms["edges"] = edge_res
                row["by"]["edges"] = place(edge_res, starts_round([p for p, _, _ in pe], fit["out"]))
                row["n_edges"] = len(pe)
            # ring 1 crossings at the radius the truths gave
            pr = crossings(run, run.bits.get(guid, []), lambda b: b % 2 == 1)
            if ring_r and pr:
                def ring_res(v, pr=pr):
                    return [(math.hypot(p[0] - v[0], p[1] - v[1]) - ring_r["r"]) / max(ring_r["rms"], 0.3) for p in pr]
                terms["ring"] = ring_res
                row["by"]["ring"] = place(ring_res, starts_round(pr, ring_r["r"]))
                row["n_ring"] = len(pr)
            # the plate's places on the screen through the fitted camera
            ps = []
            for ms, sx, sy, behind in run.screens.get(guid, []):
                p = run.at(ms)
                if p and p[3] is not None and run.screen[0]:
                    ps.append((p, sx - run.screen[0] / 2, sy - run.screen[1] / 2))
            if cam and len(ps) >= 2:
                c = (cam["f"], cam["D"], cam["pitch"], cam["yaw"], cam["h"])

                def view_res(v, ps=ps, c=c):
                    out_ = []
                    for p, u, _ in ps:
                        q = project(c, p, (v[0], v[1], p[2]), None)
                        out_.append(1000.0 if q is None else (q[0] - u) / max(cam["px"], 1.0))
                    return out_
                terms["bearings"] = view_res
                row["by"]["bearings"] = place(view_res, starts_round([p for p, _, _ in ps], 20.0))
                row["n_views"] = len(ps)
            if len(terms) > 1:
                fns = list(terms.values())
                seeds = [f[0][:2] for f in row["by"].values() if f]
                row["by"]["together"] = place(lambda v: [x for fn in fns for x in fn(v)], seeds)
            if not row["by"]:
                continue
            t = truth.get(guid)
            row["truth"] = (t["x"], t["y"]) if t and t["map"] == run.map else None
            row["spawns"] = run.spawns.get(guid, [])
            out.append(row)
    return out


def score(row, spot):
    if row["truth"]:
        return "%.1f yd from its truth" % math.hypot(spot[0] - row["truth"][0], spot[1] - row["truth"][1])
    if row["spawns"]:
        ds = sorted(math.hypot(spot[0] - s[0], spot[1] - s[1]) for s in row["spawns"])
        return "nearest spawn %.1f yd%s" % (ds[0], ", the next %.1f yd" % ds[1] if len(ds) > 1 else "")
    return "nothing to score against"


# ---------- precision ----------

def precision(runs):
    """Yards lost by saving a place in thousandths of the map: (n, rms, max)."""
    errs = []
    for run in runs:
        if not run.w:
            continue
        for _, e, s, _, _ in run.track:
            er = round(e / run.w * 1000) / 1000 * run.w
            sr = round(s / run.h * 1000) / 1000 * run.h
            errs.append(math.hypot(e - er, s - sr))
    if not errs:
        return None
    return len(errs), math.sqrt(sum(x * x for x in errs) / len(errs)), max(errs)


def rounded(run):
    """The run with every place cut to thousandths of the map, as Harvest saves it."""
    r = Run.__new__(Run)
    r.__dict__.update(run.__dict__)
    r.track = [(t, round(e / run.w * 1000) / 1000 * run.w, round(s / run.h * 1000) / 1000 * run.h, z, f)
               for t, e, s, z, f in run.track]
    return r


def axes(runs):
    """How UnitPosition's two values relate to yards east and south: each pairing's slope and spread."""
    pts = [u for run in runs for u in run.unit]
    if len(pts) < 10:
        return []
    out = []
    for name, i in (("east", 0), ("south", 1)):
        for uname, j in (("ux", 2), ("uy", 3)):
            xs, ys = [p[j] for p in pts], [p[i] for p in pts]
            mx, my = sum(xs) / len(xs), sum(ys) / len(ys)
            sxx = sum((x - mx) ** 2 for x in xs)
            if sxx < 1e-9:
                continue
            b = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx
            res = math.sqrt(sum((y - my - b * (x - mx)) ** 2 for x, y in zip(xs, ys)) / len(xs))
            out.append((name, uname, b, res))
    return out


# ---------- a plate's look (alpha, scale) ----------

def looks(runs, truth):
    """Each look of a creature with a truth, not the target: (run, guid, ms, d2, alpha, scale, soft)."""
    out = []
    for run in runs:
        for guid, rows in run.looks.items():
            t = truth.get(guid)
            if not t or t["map"] != run.map:
                continue
            for ms, alpha, scale, _, _, target, soft in rows:
                p = run.at(ms)
                if p and not target:
                    out.append((run, guid, ms, dist(t, p), alpha, scale, soft))
    return out


def binned(rows, value, width=5):
    """rows' value by true distance in bins of width yards: [(from, n, mean, sd)]."""
    bins = {}
    for r in rows:
        v = value(r)
        if v is not None:
            bins.setdefault(int(r[3] // width) * width, []).append(v)
    out = []
    for b in sorted(bins):
        n, mean, sd = len(bins[b]), sum(bins[b]) / len(bins[b]), 0.0
        if n > 1:
            sd = math.sqrt(sum((v - mean) ** 2 for v in bins[b]) / (n - 1))
        out.append((b, n, mean, sd))
    return out


def lag_fit(runs, truth, field):
    """Whether field (4 alpha, 5 scale) follows distance at once or eased: for each lag 0-1000 ms,
    the residual of a straight line through field against the distance lag ms before, over the
    watched creatures' looks between 10 and 40 yd. [(lag, residual sd, n)]."""
    out = []
    for lag in range(0, 1001, 100):
        xs, ys = [], []
        for run in runs:
            for guid, rows in run.looks.items():
                t = truth.get(guid)
                if not t or t["map"] != run.map or run.who == "all":
                    continue
                for row in rows:
                    p = run.at(row[0] - lag)
                    v = row[field - 3]
                    if p and v is not None and not row[5]:
                        d = dist(t, p)
                        if 10 <= d <= 40:
                            xs.append(d)
                            ys.append(v)
        if len(xs) < 10:
            continue
        mx, my = sum(xs) / len(xs), sum(ys) / len(ys)
        sxx = sum((x - mx) ** 2 for x in xs)
        b = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx if sxx else 0
        res = math.sqrt(sum((y - my - b * (x - mx)) ** 2 for x, y in zip(xs, ys)) / len(xs))
        out.append((lag, res, len(xs)))
    return out


# ---------- the report ----------

def report(runs):
    lines = []
    say = lines.append
    say("runs: " + ", ".join("%d (step %s, %s, %d samples)" % (r.index, r.step, r.who, len(r.track)) for r in runs))
    for r in runs[:1]:
        say("plate settings at the first run: " + ", ".join("%s=%s" % (k, r.cvars[k]) for k in sorted(r.cvars)))
    # what is measured comes from the watched runs only, so the "all" runs' fixes are scored
    # against what they did not make
    measured = [r for r in runs if r.who != "all"]
    truth = truths(measured)
    say("")
    say("TRUTH (interaction distance 1's ring, radius solved)")
    if not truth:
        say("  none: no creature's interaction distance 1 switched at 3 places")
    for guid, t in sorted(truth.items()):
        say("  %s: centre %.2f E %.2f S, r %.2f, rms %.2f yd, %d crossings from %d of 8 sides" % (
            guid, t["x"], t["y"], t["r"], t["rms"], t["n"], t["sides"]))
        if t["sphere"]:
            s = t["sphere"]
            say("    in 3D: centre %.2f E %.2f S, height %.2f, r %.2f, rms %.2f" % (s["x"], s["y"], s["z"], s["r"], s["rms"]))
    good = [t for t in truth.values() if t["sides"] >= 6]
    ring_r = None
    if good:
        ring_r = {"r": sum(t["r"] for t in good) / len(good), "rms": max(t["rms"] for t in good)}
    say("")
    say("OTHER RINGS against the truths (radius solved, the centre held)")
    for name, pts in sorted(rings(measured, truth).items()):
        ds = [dist(truth[g], p) for g, p in pts]
        ds3 = [dist(truth[g], p, True) for g, p in pts]
        if ds:
            say("  %s: 2D %s; 3D %s" % (name, says(stats(ds)), says(stats(ds3))))
    es = edges(measured, truth)
    say("")
    say("REACH (plate edges of creatures with a truth; clean: not dead, loading, in a fight or within an interaction distance)")
    for kind, label in (("A", "coming"), ("R", "going")):
        c = [e for e in es if e["kind"] == kind and clean(e)]
        say("  %s: 2D %s; 3D %s" % (label, says(stats([e["d2"] for e in c])), says(stats([e["d3"] for e in c]))))
    fit = None
    for key in ("d2", "d3"):
        f = reach_fit(es, key)
        if f:
            say("  fitted in %s: reach coming %.2f, going %.2f (going minus coming %.2f), latency %.3f s, residual sd %.2f yd over %d edges"
                % (key[1] + "D", f["in"], f["out"], f["out"] - f["in"], f["latency"], f["sd"], f["n"]))
            if key == "d2":
                fit = f
    by_speed = {}
    for e in es:
        if clean(e) and e["vr"] is not None and fit:
            want = fit["in"] if e["kind"] == "A" else fit["out"]
            band = "still" if abs(e["vr"]) < 1 else "walk" if abs(e["vr"]) < 4 else "run" if abs(e["vr"]) < 9 else "mounted"
            by_speed.setdefault(band, []).append(e["d2"] - want)
    for band in ("still", "walk", "run", "mounted"):
        if band in by_speed:
            say("  edge minus reach at %s: %s" % (band, says(stats(by_speed[band]))))
    say("")
    say("WHY PLATES WENT")
    count, inside = causes(runs, truth, fit)
    for why, n in sorted(count.items(), key=lambda kv: -kv[1]):
        say("  %s: %d" % (why, n))
    for idx, ms, guid, d in inside[:20]:
        say("    run %d at %.1f s: %s went at %.1f yd" % (idx, ms / 1000, guid, d))
    came_near = sum(1 for e in es if e["kind"] == "A" and e["near"])
    if came_near:
        say("  plates that came within an interaction distance (not distance): %d" % came_near)
    say("")
    say("LOOK (each plate's alpha and scale against its true distance; the target left out)")
    if any(r.alpha_dead for r in runs):
        say("  ALPHA DEAD in runs %s: the plates were hidden (alphas 0); their alpha says nothing"
            % ",".join(str(r.index) for r in runs if r.alpha_dead))
    lk = looks(runs, truth)
    if not lk:
        say("  none: no V lines of a creature with a truth (a probe before 2026-12-03 wrote none)")
    else:
        live = [r for r in lk if not r[0].alpha_dead]
        for name, value, rows in (("alpha", lambda r: r[4], live), ("scale", lambda r: r[5], lk)):
            say("  %s by true distance (5 yd bins: n, mean, sd):" % name)
            for b, n, mean, sd in binned(rows, value):
                say("    %3d-%-3d yd: %5d  %.4f  %.4f" % (b, b + 5, n, mean, sd))
            fits = lag_fit(runs, truth, 4 if name == "alpha" else 5)
            if fits:
                best = min(fits, key=lambda f: f[1])
                say("  %s eased? residual of a line against distance by lag: %s; best at %d ms"
                    % (name, ", ".join("%d ms %.4f" % (lag, res) for lag, res, _ in fits), best[0]))
        eff = []
        for run in runs:
            for guid, rows in run.scales.items():
                t = truth.get(guid)
                if not t or t["map"] != run.map:
                    continue
                for ms, es, us in rows:
                    p = run.at(ms)
                    if p and es is not None:
                        eff.append((run, guid, ms, dist(t, p), es, us))
        if eff:
            say("  effective scale by true distance (the plate's; UIParent's %s):"
                % ", ".join(sorted({"%.4f" % r[5] for r in eff if r[5] is not None})))
            for b, n, mean, sd in binned(eff, lambda r: r[4]):
                say("    %3d-%-3d yd: %5d  %.4f  %.4f" % (b, b + 5, n, mean, sd))
        soft = {}
        for r in lk:
            soft.setdefault(r[6], []).append(r[3])
        for k in sorted(soft):
            if k != "-":
                say("  soft target %s: %s" % (k, says(stats(soft[k]))))
    zs = [r for r in runs if r.zooms]
    for r in zs:
        v = [z for _, z in r.zooms]
        say("  run %d camera zoom: %d changes, %.1f to %.1f yd" % (r.index, len(v), min(v), max(v)))
    for r in runs:
        if r.screen_why:
            say("  run %d screen place: %s" % (r.index, r.screen_why))
    say("")
    say("HEIGHT (the player's, Harvest.Height)")
    any_h = False
    for r in runs:
        got = [h for h in r.heights if h[1] is not None]
        why = {}
        for h in r.heights:
            if h[1] is None:
                why[h[2]] = why.get(h[2], 0) + 1
        if got or why:
            any_h = True
            zs_ = [h[1] for h in got]
            say("  run %d: %d fixes%s%s" % (r.index, len(got),
                ", %.2f to %.2f yd, se %.3f mean" % (min(zs_), max(zs_), sum(h[2] or 0 for h in got) / len(got)) if got else "",
                "; none taken: " + ", ".join("%s %d" % kv for kv in sorted(why.items())) if why else ""))
    if not any_h:
        say("  none: no H lines (a probe before 2026-12-03, or Harvest not loaded)")
    say("")
    say("BEARINGS (the camera fitted to every screen place of a creature with a truth)")
    cam = camera_fit(views(measured, truth))
    if cam:
        say("  focal %.0f px (field of view %.1f deg), %.2f yd behind, pitch %.1f deg, yaw against facing %.2f deg, plate %.2f yd over the pivot"
            % (cam["f"], cam["fov"], cam["D"], math.degrees(cam["pitch"]), math.degrees(cam["yaw"]), cam["h"]))
        say("  residual %.1f px rms; bearing error %.2f deg rms over %d places" % (cam["px"], cam["bearing"], cam["n"]))
    else:
        say("  too few screen places of a creature with a truth (8 needed)")
    say("")
    say("FIXES (each creature of an 'all' run, by each source alone and together)")
    rows = fixes(runs, truth, fit, ring_r, cam)
    if not rows:
        say("  none: no 'all' run, or nothing to place from")
    for row in rows:
        say("  run %d %s (edges %d, ring crossings %d, screen places %d)" % (
            row["run"], row["guid"], row.get("n_edges", 0), row.get("n_ring", 0), row.get("n_views", 0)))
        for name in ("edges", "ring", "bearings", "together"):
            found = row["by"].get(name)
            if found:
                best = found[0]
                more = " (%d other minima, the next at rms %.2f)" % (len(found) - 1, found[1][2]) if len(found) > 1 else ""
                say("    %s: %.1f E %.1f S, rms %.2f, %s%s" % (name, best[0], best[1], best[2], score(row, best), more))
    say("")
    say("PRECISION")
    p = precision(runs)
    if p:
        say("  thousandths of the map lose %.2f yd rms, %.2f at most, over %d samples" % (p[1], p[2], p[0]))
        rt = truths([rounded(r) for r in measured])
        for guid, t in sorted(truth.items()):
            q = rt.get(guid)
            if q:
                say("  %s's truth from rounded places: %.2f yd off, rms %.2f (full: %.2f)" % (
                    guid, math.hypot(q["x"] - t["x"], q["y"] - t["y"]), q["rms"], t["rms"]))
    for name, uname, b, res in axes(runs):
        say("  %s against UnitPosition's %s: slope %.4f, spread %.3f yd" % (name, uname, b, res))
    return "\n".join(lines)


def main(argv):
    if argv[:1] in (["install"], ["remove"]):
        import game
        dest = os.path.join(game.need(), "Interface", "AddOns", NAME)
        if argv[0] == "install":
            os.makedirs(dest, exist_ok=True)
            for name in os.listdir(PROBE):
                shutil.copyfile(os.path.join(PROBE, name), os.path.join(dest, name))
            print("installed into %s: a new folder needs a full game restart" % dest)
        elif os.path.isdir(dest):
            shutil.rmtree(dest)
            print("removed %s" % dest)
        return 0
    path, only = None, None
    rest = [a for a in argv if a not in ("report", "runs")]
    for i, a in enumerate(rest):
        if a == "--save":
            path = rest[i + 1]
        if a == "--runs":
            only = {int(x) for x in rest[i + 1].split(",")}
    if not path:
        found = saves()
        if not found:
            print("no probe save yet: install it, restart the game, run, reload")
            return 1
        path = found[-1]
    db = load(path)
    runs = [Run(r, i + 1) for i, r in enumerate(db["runs"]) if only is None or i + 1 in only]
    if "runs" in argv:
        for r in runs:
            print("%d: step %s, who %s, map %s, %d lines, %d samples%s" % (
                r.index, r.step, r.who, r.map, len(as_list(r.raw.get("lines"))), len(r.track), " (full)" if r.raw.get("full") else ""))
        for line in as_list(db.get("discovered")):
            print("discovered: " + line)
        return 0
    print(report(runs))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
