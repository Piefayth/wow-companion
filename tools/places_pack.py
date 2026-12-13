"""Build settled fused creature-map packs (Compendium_Places / Compendium_PlacesLocal).

Run with:
    python -I tools/guard.py tools/places_pack.py build \\
        --harvest <harvest_chunk_dir> \\
        --logs <WoW_Logs_dir> \\
        --data <gamedata_dir> \\
        --out <output_addon_dir> \\
        [--namespace mine|shipped] [--addon-name NAME] [--step 4]

Schema 4 stores independent location outlines, stationary pins and effort-normalized
heat. The optional metadata suffix records origin, support, grid precision, motion
and incompatible revisits. Only synchronous samples and explicitly identified historical paths enter heat.
"""
import argparse
import base64
import json
import zlib
import math
import sys
import time
from collections import Counter, defaultdict
from datetime import date
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parent))
import harvest
from pack_publish import literal, publish_pack
import combatlog
import places_fusion as pf
import places_truth as pt

SCHEMA = 4
STEP = 4
Q_MAX = 15
PER_FILE = 12000  # entries per Lua file (2 constants each -> 24,000 << Lua 5.1's 262,143 limit)

# Forever calibration (fusion-report.md). Fixed for pass heat and used as
# a fallback when log pairs cannot calibrate the independent location solve.
CALIBRATION = dict(
    A=(29.54, 0.64, 0.017, 0),
    B=(9.82, 0.97, 0.040, 0),
    rung_max=(2.38, 0.79, 0.050, 0),
    rung_min=(2.76, 0.90, 0.030, 0),
    show=46.6,
    state_eps={("A", True): 0.005, ("A", False): 0.005, ("B", True): 0.010, ("B", False): 0.010},
    calm_speed=0.78,
)


class FallbackSensors:
    """Measured Forever sensor calibration when no combat logs are present to re-calibrate."""

    def __init__(self):
        self.pooled = {k: CALIBRATION[k] for k in ("A", "B", "rung_max", "rung_min")}
        self.show = CALIBRATION["show"]
        self.state_eps = dict(CALIBRATION["state_eps"])
        self.soft = {}
        self.soft_arc = {}

    def ring(self, ring, npc):
        mu, s, eps, _ = self.pooled[ring]
        return mu, s, eps

    def soft_cone(self, kind, arc):
        return None


def hpd_cells(density, mass):
    """Cells in the highest-density region holding at least `mass` (0..1) of total density."""
    if not density:
        return set()
    items = [(w, j, i) for (i, j), w in density.items() if w > 0]
    if not items:
        return set()
    items.sort(key=lambda t: (-t[0], t[1], t[2]))
    # Match the Lua heap's cached row totals and their addition order.
    rows = defaultdict(float)
    for w, j, i in items:
        rows[j] += w
    total = 0.
    for j in sorted(rows):
        total += rows[j]
    target = mass * total
    out = set()
    acc = 0.0
    for w, j, i in items:
        out.add((i, j))
        acc += w
        if acc >= target:
            break
    return out


# Store integer units so replacing an open winner subtracts exactly its contribution.
UNIT = 1 << 32
BETA = 10
POOL = [(i, j) for j in range(-2, 3) for i in range(-2, 3) if i*i + j*j <= 4]
# One identity, even concentrated in a single cell, contributes at most
# 1/(13*10+1). At .008 that rounds below gold, including at map edges.
RATE_FLOOR = 0.008


def posterior(d, near, spells):
    """Steady-state likelihood in places_fusion.reading_loglik, conditioned on visibility.
    Freeze Forever calibration across builds so live and historical weights are comparable."""
    import numpy as np
    from scipy.special import ndtr
    w = np.ones_like(d)

    def inside(sensor, distance):
        mean, sigma, _, _ = CALIBRATION[sensor]
        return ndtr((mean - distance) / math.sqrt(sigma*sigma + STEP*STEP/6))

    if near is not None:
        for ring, bit in (("A", 1), ("B", 2)):
            hit = bool(near & bit)
            eps = CALIBRATION["state_eps"][ring, hit]
            p = inside(ring, d)
            w *= eps + (1-eps) * (p if hit else 1-p)
    for lo, hi, hit in spells:
        p = inside("rung_max", d-hi)
        if lo > 0:
            p *= inside("rung_min", lo-d)
        eps = CALIBRATION["rung_max"][2]
        w *= eps + (1-eps) * (p if hit else 1-p)
    return np.floor(w * (UNIT / w.sum()) + 0.5).astype("int64")


def dimensions(frame):
    return math.ceil(frame.width / STEP), math.ceil(frame.height / STEP)


def pass_counts(samples, frame):
    """Credit each cell on entry. A strictly closer sample replaces only its numerator."""
    import numpy as np
    nx, ny = dimensions(frame)
    dy, dx = np.mgrid[-11:12, -11:12]
    E, Y = Counter(), defaultdict(Counter)
    previous, opened = None, {}
    for stretch, _, _, x, y, rows in samples:
        if stretch != previous:
            opened = {}
        previous = stretch
        i, j = dx + int(x//STEP), dy + int(y//STEP)
        d2 = (i*STEP+2-x)**2 + (j*STEP+2-y)**2
        valid = (d2 <= 45**2) & (i >= 0) & (i < nx) & (j >= 0) & (j < ny)
        d2 = d2[valid]
        cells = zip(i[valid].tolist(), j[valid].tolist())
        weights = {}
        if rows:
            d = np.sqrt(d2)
            for npc, near, spells in rows:
                weights[npc] = weights.get(npc, 0) + posterior(d, near, spells)
        current = {}
        for k, (cell, distance) in enumerate(zip(cells, d2.tolist())):
            prior = opened.get(cell)
            if prior is None:
                E[cell] += 1
            elif distance >= prior[0]:
                current[cell] = prior
                continue
            else:
                for npc, value in prior[1]:
                    Y[npc][cell] -= value
            values = [(npc, int(w[k])) for npc, w in weights.items() if w[k]]
            for npc, value in values:
                Y[npc][cell] += value
            current[cell] = distance, values
        opened = current
    return E, Y, opened


def display(E, Y):
    sums = Counter()
    for (i, j), w in Y.items():
        if w:
            for a, b in POOL:
                if (i+a, j+b) in E:
                    sums[i+a, j+b] += w
    rates = {}
    for (i, j), n in sums.items():
        exposure = sum(E.get((i+a, j+b), 0) for a, b in POOL)
        rates[i, j] = n / (UNIT * (exposure + len(POOL)*BETA))
    peak = max(rates.values(), default=0.)
    levels = {}
    for cell in hpd_cells(rates, 0.85):
        q = max(1, math.floor(Q_MAX * rates[cell] / max(peak, RATE_FLOOR) + 0.5))
        cov = math.ceil(4 * E[cell] / (E[cell] + 5))
        levels[cell] = 16*cov + q
    return peak, levels


def packed(data):
    # Bound each non-yielding client decode to one DEFLATE window.
    window = 1 << 15
    return ".".join(base64.b64encode(zlib.compress(data[i:i+window])).decode("ascii")
                    for i in range(0, len(data), window))


def counts(values, nx):
    out = bytearray()
    prev = 0
    for key, n in sorted((j*nx+i, n) for (i, j), n in values.items() if n):
        for value in (key-prev, n):
            while value >= 128:
                out.append(128 | (value & 127))
                value >>= 7
            out.append(value)
        prev = key
    return packed(out)


def spans(cells):
    return packed(encode_quantized_rle(cells).encode("ascii"))


def encode_quantized_rle(qcells):
    """Inclusive horizontal runs with a hex value per run."""
    if not qcells:
        return ""
    by_row = defaultdict(list)
    for (i, j), q in qcells.items():
        if q > 0:
            by_row[int(j)].append((int(i), int(q)))
    parts = []
    for j in sorted(by_row):
        cols = sorted(by_row[j])
        runs = []
        a, b, cur_q = cols[0][0], cols[0][0], cols[0][1]
        for c, q in cols[1:]:
            if c == b + 1 and q == cur_q:
                b = c
            else:
                runs.append(f"{a}={cur_q:x}" if a == b else f"{a}-{b}={cur_q:x}")
                a, b, cur_q = c, c, q
        runs.append(f"{a}={cur_q:x}" if a == b else f"{a}-{b}={cur_q:x}")
        parts.append(f"{j}:{','.join(runs)}")
    return ";".join(parts)


def cluster_pins(points_yd, frame, radius):
    """Each serialized home point and the number of observations it represents."""
    pts = sorted((x, y) for x, y in points_yd if 0 <= x < frame.width and 0 <= y < frame.height)
    clusters = []  # [sum_x, sum_y, count]
    for x, y in pts:
        best = None
        best_d = radius
        for cl in clusters:
            cx, cy = cl[0] / cl[2], cl[1] / cl[2]
            d = math.dist((x, y), (cx, cy))
            if d <= best_d:
                best, best_d = cl, d
        if best is not None:
            best[0] += x
            best[1] += y
            best[2] += 1
        else:
            clusters.append([x, y, 1])
    pins = Counter()
    for sx, sy, n in clusters:
        cx, cy = sx / n, sy / n
        tx = max(0.0, min(1000.0, round(cx / frame.width * 1000.0, 1)))
        ty = max(0.0, min(1000.0, round(cy / frame.height * 1000.0, 1)))
        # At an exclusive map edge, use the last representable interior thousandth.
        if tx == 1000 and frame.width % STEP == 0:
            tx = 999.9
        if ty == 1000 and frame.height % STEP == 0:
            ty = 999.9
        pins[tx, ty] += n
    return pins


def encode_pins(pins):
    return ";".join(f"{x:g},{y:g}" for x, y in pins)


def write_pack(out_dir, entries, journal, step, built, maps, namespace="mine", addon_name=None):
    """Publish a single generation of the place index and all of its entries."""
    if step != STEP:
        raise ValueError(f"schema {SCHEMA} requires step={STEP}, got {step!r}")
    if namespace not in ("mine", "shipped"):
        raise ValueError("unknown places namespace")
    if addon_name is None:
        addon_name = "Compendium_PlacesLocal" if namespace == "mine" else "Compendium_Places"
    items = sorted(entries.items(), key=lambda kv: (int(kv[0].split(":")[0]), int(kv[0].split(":")[1])))
    split = len(items) > PER_FILE
    title = "Fused places (Local)" if namespace == "mine" else "Fused places"
    notes = "Creature locations and pass-normalized heat from Harvest and combat logs."
    header_lines = [
        f"-- generated by tools/places_pack.py ({namespace}): {len(items)} creature-map entries",
        "CompendiumPlaces = CompendiumPlaces or {}",
        f"CompendiumPlaces.{namespace} = {{",
        f"\tschema = {SCHEMA}, formatVersion = {SCHEMA},",
        f'\tprovenance = "Harvest and combat logs ({namespace})",',
    ]
    if namespace == "mine":
        prefix = ", ".join(f"[{literal(k)}] = {n}" for k, n in sorted(journal.items()))
        header_lines.append(f"\tjournal = {{{prefix}}},")
    header_lines += [
        f"\tstep = {STEP},",
        f"\tbuilt = {literal(str(built))},",
        f"\tmaps = {literal(maps)},",
        "\tentries = {",
    ]
    def chunks():
        if not split:
            header_lines.extend(f"\t\t[{literal(key)}] = {literal(val)}," for key, val in items)
        yield "Init", "\n".join([*header_lines, "\t},", "}", ""])
        if split:
            for start in range(0, len(items), PER_FILE):
                rows = (f"E[{literal(k)}] = {literal(v)}\n" for k, v in items[start:start + PER_FILE])
                yield "Entries", f"local E = CompendiumPlaces.{namespace}.entries\n" + "".join(rows)

    return publish_pack(out_dir, addon_name, title, notes, chunks(), personal=namespace == "mine")


def _archive_chunks(harvest_dir, through_chunk=None):
    if through_chunk is not None:
        return pf.chunk_files(Path(through_chunk))
    harvest_dir = Path(harvest_dir)
    return sorted((p for p in harvest_dir.glob("*.txt") if p.stem.isdigit()), key=lambda p: int(p.stem))


def calm_row(r, rungs):
    if (r.get("dead") is False and r.get("tap") is False and r.get("combat") is False
            and r.get("threat") == -1 and r.get("npc") and r.get("life")):
        spells = tuple(sorted((*rungs[k], v) for k, v in (r.get("range") or {}).items() if k in rungs))
        return r["npc"], r.get("near"), spells


class Census:
    """Historical edges can precede a delayed at with an earlier client clock."""
    def __init__(self):
        self.samples = defaultdict(list)
        self.active = {}
        self.pending = []
        self.stretch = 0
        self.last = None

    def reset(self):
        self.active.clear()
        self.pending.clear()
        self.last = None

    def edge(self, r, rungs):
        reading = None
        if r.get("loading") is False and None not in (r.get("x"), r.get("y")):
            reading = calm_row(r, rungs)
        self.pending.append((r.get("ms"), r["life"], r["edge"], r["map"], reading))

    def sample(self, r, frame, schema, addon, reach, rungs):
        ms = r.get("ms")
        n = len(self.pending)
        while n and ms is not None and self.pending[n-1][0] is not None and self.pending[n-1][0] > ms:
            n -= 1
        for _, life, edge, ui, reading in self.pending[:n]:
            if edge == "out":
                self.active.pop(life, None)
            elif edge == "in" or life in self.active:
                self.active[life] = ui, reading
        del self.pending[:n]
        ui, art, rows = r.get("map"), r.get("art"), r.get("rows")
        # Addon 1 blocked the entire list even outside combat. Never downgrade
        # unknown samples from the fixed recorder to historical observations.
        historical = schema < 29 or (schema <= 31 and addon == 1 and r.get("restricted") is True
                                     and rows is None and r.get("missing") is None)
        valid = (frame and schema >= 19 and not r.get("as") and not r.get("loading")
                 and None not in (r.get("x"), r.get("y")) and 0 <= r["x"] <= 1000 and 0 <= r["y"] <= 1000
                 and (r["x"] or r["y"]))
        if schema >= 29:
            settings = dict(r, eligible=True) if historical else r
            valid = (valid and art is not None and r.get("sample") is not None
                     and pf.plate_reach(settings) == 45)
        if historical:
            valid = valid and reach is not None
            protocol = "historical"
        else:
            valid = (valid and r.get("complete") is True and r.get("restricted") is False
                     and r.get("missing") == 0 and rows is not None)
            protocol = "synchronous"
        if not valid:
            self.last = None
            return
        if historical:
            calm = [v for m, v in self.active.values() if m == ui and v]
        else:
            identities = {}
            for row in rows:
                reading = calm_row(row, rungs)
                if reading:
                    identities.setdefault(row["life"], reading)
            calm = list(identities.values())
        if self.last != (ui, art, protocol):
            self.stretch += 1
        self.last = ui, art, protocol
        self.samples[ui].append((self.stretch, art, protocol, r["x"]*frame.width/1000,
                                 r["y"]*frame.height/1000, calm))


def extract_harvest(chunks, maps, *, personal=True):
    """Read the location solve and ordered census from the same journal prefix.
    Only historical paths feed location interpolation. Passes never interpolate."""
    census = Census()
    clock = pf.Clock()
    raw_recs = []
    stretch = 0
    last_map = None
    scope, reach, rungs_id, rungs = 0, None, 0, {}
    life_guids = {}
    journal = {}
    scope_anchors = defaultdict(list)

    for seq, p in chunks:
        began, schema = None, 1
        lines = (p.read_text(encoding="utf-8") if isinstance(p, Path) else p).splitlines()
        if personal:
            head = harvest.parse_line(lines[0]) if lines else {}
            if seq == 0 and head.get("kind") == "session" and head.get("start") == "carried":
                continue
            install = head.get("install")
            if (head.get("kind") != "session" or head.get("time") is None or not install
                    or seq != journal.get(install, 0) + 1
                    or harvest.parse_line(lines[-1])["kind"] != "count"):
                raise ValueError(f"expected a contiguous, closed personal journal at chunk {seq}")
            journal[install] = seq
        for line in lines:
            if not line:
                continue
            r = harvest.parse_line(line, schema)
            if r["kind"] == "session":
                began, schema = r.get("time"), r.get("schema") or 1
                if r.get("start") in ("login", "reload") or not scope:
                    scope = began
                if r.get("start") != "chunk":
                    stretch += 1
                    last_map = None
                    census.reset()
                addon = r.get("addon")
                reach = pf.plate_reach(r)
                continue
            if began is None:
                continue
            at = began + r["dt"]
            if r.get("ms") is not None:
                clock.anchor(scope, at, r["ms"])
                scope_anchors[scope].append(at - r["ms"] / 1000.0)
            kind = r["kind"]
            if kind == "at":
                census.sample(r, maps.get(r.get("map")), schema, addon, reach, rungs.get(rungs_id, {}))
            elif kind == "edge" and reach is not None:
                census.edge(r, rungs.get(rungs_id, {}))
            if kind == "life" and r.get("guid"):
                life_guids[scope, r["life"]] = r["guid"]
            elif kind == "rungs":
                rungs_id += 1
                rungs[rungs_id] = {row["spell"]: (row["min"], row["max"]) for row in r["rows"] or []}
            elif kind in ("layer", "instance"):
                census.reset()
                stretch += 1
            elif schema >= 29 and kind == "at":
                place = r["map"], r["art"]
                distance = pf.plate_reach(r)
                if (last_map is not None and last_map != place) or distance is None:
                    stretch += 1
                last_map = place
                if distance is None:
                    continue
                for row in r.get("rows") or ():
                    if any(row.get(k) is None for k in ("life", "npc", "tap", "dead", "combat", "threat", "mine")):
                        continue
                    reading = dict(row, edge="sample", kind="edge", loading=r["loading"],
                                   map=r["map"], x=r["x"], y=r["y"], ms=r["ms"])
                    raw_recs.append((scope, at, distance, rungs_id, reading, stretch))
            elif kind == "edge" and reach is None:
                continue
            elif kind in ("edge", "at", "kill", "soft"):
                raw_recs.append((scope, at, reach, rungs_id, r, stretch if schema >= 29 else None))
    clock.finish()

    # Check whether Dec calibration applies to each scope; if a scope is from another PC uptime
    # (|calibrated - at| > 120s), fall back to that scope's median(at - ms/1000) offset.
    scope_fallback = {}
    for sc, offs in scope_anchors.items():
        if not offs:
            continue
        ts, cal_offs = clock.curves.get(sc, ([], []))
        if cal_offs and abs(median(cal_offs)) > 120.0:
            scope_fallback[sc] = median(offs)

    def to_epoch(sc, at, ms):
        if sc in scope_fallback:
            return scope_fallback[sc] + ms / 1000.0 if ms is not None else float(at)
        return clock(sc, at, ms)

    lives = defaultdict(list)
    walk_path = defaultdict(list)
    kills = []
    soft_by_life = defaultdict(list)

    stretches = {}
    for sc, at, rch, rid, r, segment in raw_recs:
        ui = r.get("map")
        frame = maps.get(ui)
        xy = None
        if frame and r.get("x") is not None and r.get("y") is not None:
            xy = (round(r["x"] * frame.width / 1000.0, 3), round(r["y"] * frame.height / 1000.0, 3))
        ms = r.get("ms")
        epoch = round(to_epoch(sc, at, ms), 3)
        kind = r["kind"]
        if kind == "at":
            if xy is not None:
                walk_path[sc].append((epoch, ui, xy[0], xy[1], False))
            continue
        if kind == "kill":
            if not r.get("late") and r.get("npc") is not None and ui is not None:
                kills.append((sc, epoch, int(r["npc"]), int(ui), xy[0] if xy else None, xy[1] if xy else None))
            continue
        if kind == "soft":
            if r.get("src") == "npc" and r.get("facing") is not None and xy is not None and ui is not None:
                s = pf.Soft()
                s.scope, s.life = sc, r.get("life")
                s.guid = life_guids.get((sc, s.life), "")
                s.npc, s.ui, s.t = int(r["id"]), int(ui), epoch
                s.soft, s.arc, s.reach = r.get("soft"), r.get("arc"), r.get("reach")
                s.facing, s.xy = float(r["facing"]), xy
                s.near = r.get("near")
                s.combat = None if r.get("combat") is None else int(r["combat"])
                s.target = None if r.get("target") is None else int(r["target"])
                s.threat = r.get("threat")
                s.blur = 0.0
                key = s.guid or ((sc, s.life) if s.life is not None else None)
                if key is not None:
                    soft_by_life[key].append(s)
            continue
        # edge
        e = pf.Edge()
        e.scope, e.life = sc, r.get("life")
        e.guid = life_guids.get((sc, e.life), "")
        e.npc, e.ui, e.t = int(r["npc"]), ui, epoch
        e.edge, e.near = r.get("edge"), r.get("near")
        e.dead = None if r.get("dead") is None else int(r["dead"])
        e.loading = None if r.get("loading") is None else int(r["loading"])
        e.tap = None if r.get("tap") is None else int(r["tap"])
        e.combat = None if r.get("combat") is None else int(r["combat"])
        e.threat = r.get("threat")
        e.mine = None if r.get("mine") is None else int(r["mine"])
        e.speed, e.runspeed, e.reach = r.get("speed"), r.get("runspeed"), rch
        e.xy = xy
        e.range = r.get("range")
        e.rungs = rid
        e.pos_sigma = 0.0
        key = e.guid or (e.scope, e.life)
        lives[key].append(e)
        if segment is not None:
            stretches[e] = segment
        elif xy is not None and ui is not None:
            walk_path[sc].append((epoch, ui, xy[0], xy[1], ms is not None))

    for es in lives.values():
        es.sort(key=lambda e: e.t)
        prev = None
        for e in es:
            e.prev = (prev if prev is not None and e.edge != "in" and prev.ui == e.ui
                      and stretches.get(prev) == stretches.get(e) else None)
            prev = None if e.edge == "out" or e.loading == 1 else e
    for v in walk_path.values():
        v.sort()
    for v in soft_by_life.values():
        v.sort(key=lambda s: s.t)
    return lives, rungs, kills, walk_path, soft_by_life, census, journal


def extract_logs(logs_dir, maps, offsets=None):
    """Extract positioned creature tracks and deaths from all WoWCombatLog-*.txt files in logs_dir."""
    tracks = defaultdict(list)
    deaths = defaultdict(list)
    seg = [0]
    if offsets is None:
        files = sorted(Path(logs_dir).glob("WoWCombatLog-*.txt"))
    else:
        if any(Path(name).name != name or not name.startswith("WoWCombatLog") or not name.endswith(".txt") for name in offsets):
            raise ValueError("invalid combat-log filename in index")
        files = [Path(logs_dir) / name for name in sorted(offsets)]
    for path in files:
        with path.open("rb") as src:
            if offsets is None:
                lines = src
            else:
                entry = offsets[path.name]
                if combatlog.prefix_hash(src, entry["offset"]).hexdigest() != entry["sha256"]:
                    raise ValueError(f"{path.name}: indexed prefix changed")
                src.seek(0)
                lines = pt.prefix(src, entry["offset"])
            for kind, row in pf.log_lines(lines, maps, seg):
                if kind == "track":
                    guid, _, seg_id, t, ui, east, south, fight, role, event = row
                    if east is not None:
                        tracks[guid].append((t, ui, east, south, bool(fight), seg_id, event, role))
                elif kind == "death":
                    guid, _, t = row
                    deaths[guid].append(t)
    for v in tracks.values():
        v.sort()
    for v in deaths.values():
        v.sort()
    return tracks, deaths, len(files)


def _joint_home(visits, step):
    """Posterior for one home, allowing each calm visit to fall within one grid step."""
    if len(visits) < 2:
        return

    def neighbors(i, j):
        return (i, j), (i-1, j), (i+1, j), (i, j-1), (i, j+1)

    first = min(visits, key=lambda v: len(v["cells"]))
    joint = {q: 1.0 for p in first["cells"] for q in neighbors(*p)}
    for visit in visits:
        cells = visit["cells"]
        joint = {p: w * sum(cells.get(q, 0) for q in neighbors(*p)) for p, w in joint.items()}
        # Normalize every product. Hundreds of visits can share one home.
        total = sum(joint.values())
        if not total:
            return
        joint = {p: w / total for p, w in joint.items() if w}
    # Measure actual spread about the mean. Two distant peaks can have tiny HPD area.
    x, y = (sum(p[k] * w for p, w in joint.items()) for k in (0, 1))
    if sum(w for p, w in joint.items() if math.dist(p, (x, y)) <= 1) >= 0.9:
        return (x + 0.5) * step, (y + 0.5) * step


def _pair_stationary(pair, stations, visits, pins, logs, lives, pairs, step):
    """Resolve supported homes and measured motion on the same set of lives."""
    speeds = defaultdict(set)
    for key in {v["life"] for v in visits} | {p["harvest_guid"] for p in pins}:
        for e in lives[key]:
            if (e.npc, e.ui) == pair and e.calm() and (e.speed or 0) > 0:
                speeds[key].add(e.t)
    movers = [(min(ts), max(ts)) for ts in speeds.values() if len(ts) > 1]
    motion = "speed" if movers else "tick" if speeds else "none"
    homes = {}
    displaced = set()
    log_conflict = False
    for guid, tr in logs.items():
        calm = tr[:next((i for i, p in enumerate(tr) if p[4]), len(tr))]
        if not calm:
            continue
        center = median(p[2] for p in calm), median(p[3] for p in calm)
        # No single bad sample can witness both displacements. Each interval
        # must exclude a common home even allowing one grid step at each end.
        start = None
        moved = 0
        for sample in calm:
            if start is None:
                start = sample
            elif sample[0] > start[0] and math.dist(start[2:4], sample[2:4]) > 2 * step:
                moved += 1
                start = None
        if moved >= 2:
            displaced.add(guid)
            movers.append((calm[0][0], calm[-1][0]))
            if motion != "speed":
                motion = "displacement"
        elif pf.quantiles([math.dist(center, p[2:4]) for p in calm], (0.9,))[0] > step:
            log_conflict = True
        else:
            homes[guid] = center, calm
    if not movers and pair in stations:
        return [stations[pair]], "station", len(logs), motion, False

    def eligible(key, start, end):
        return key not in speeds and pairs.get(key, key) not in displaced and (not movers or any(start <= b and a <= end for a, b in movers))

    calm = [v for v in visits if eligible(v["life"], v["t0"], v["t1"])]
    support = len(calm)
    conflict = any(d > step for _, d, _ in pf.revisits(calm, step))
    tight = [r for r in calm if r["r90"] <= step]
    home = _joint_home(calm, step)
    # Individual visit peaks can jump between modes. A shared 90% region
    # at the joint home resolves that ambiguity, disjoint revisits do not.
    if conflict and (not home or not all(pt.cell(*home, step) in hpd_cells(r["cells"], .9) for r in tight)):
        return [], "habitat", support, motion, True
    points = [home] if home else [(r["map_east"], r["map_south"]) for r in tight]
    points.extend((p["map_east"], p["map_south"]) for p in pins
                  if p["r90"] <= step and eligible(p["harvest_guid"], p["t_calm"], p["t_calm"]))
    excluded = {pairs.get(k, k) for k in speeds}
    for guid, (center, tr) in homes.items():
        if len(tr) >= 2 and guid not in excluded and eligible(guid, tr[0][0], tr[-1][0]):
            support += 1
            points.append(center)
    if points:
        return points, "solve", support, motion, conflict or log_conflict
    return [], "habitat", support, motion, conflict or log_conflict


def build_entries(lives, rungs, kills, walk_path, soft_by_life, tracks, deaths, maps, step=STEP, verbose=False, census=None):
    """Run the fused solver and export compact Lua entries for every seen (npc, uiMapID) pair."""
    if step != STEP:
        raise ValueError(f"schema {SCHEMA} requires step={STEP}, got {step!r}")
    import numpy as np
    t0 = time.perf_counter()

    plate_p = pf.plate_pairs(lives, tracks, maps) if (lives and tracks) else {}
    pairs = pf.death_pairs(kills, deaths, tracks, lives, maps=maps, existing=plate_p) if (lives and tracks) else {}
    if verbose:
        print(f"  paired ({time.perf_counter()-t0:.1f}s): plate={len(plate_p)}, death=+{len(pairs)-len(plate_p)}", flush=True)
    paired = pf.paired_readings(lives, tracks, deaths, pairs, rungs) if pairs else []
    usable = [r for r in paired if r["gap"] <= 10]
    stations, station_rows = pf.station_readings(lives, tracks, rungs) if tracks else ({}, [])
    cal_rows = usable + station_rows
    soft_samples = pf.paired_soft_readings(soft_by_life, tracks, deaths, pairs, stations) if soft_by_life else []

    if (cal_rows
            and any(f[0] == "A" for r in cal_rows for f in r["flips"])
            and any(f[0] == "B" for r in cal_rows for f in r["flips"])
            and any(r["e"].edge == "in" and r["e"].mine != 1 for r in cal_rows)):
        sensors = pf.Sensors(cal_rows, soft_readings=soft_samples)
        for k in ("rung_max", "rung_min"):
            if not sensors.pooled.get(k):
                sensors.pooled[k] = CALIBRATION[k]
    else:
        sensors = FallbackSensors()
        if soft_samples:
            tmp = pf.Sensors.__new__(pf.Sensors)
            tmp.fit_soft(soft_samples)
            sensors.soft, sensors.soft_arc = tmp.soft, tmp.soft_arc
            sensors.soft_cone = tmp.soft_cone

    calm_speeds = [e.speed for es in lives.values() for e in es if e.calm() and e.speed is not None]
    expected = sum(calm_speeds) / len(calm_speeds) if calm_speeds else CALIBRATION["calm_speed"]
    path_sigma = pf.measure_path_sigma(walk_path) if walk_path else 0.0
    if verbose:
        print(f"  calibrated ({time.perf_counter()-t0:.1f}s): stations={len(stations)}, soft={len(soft_samples)}, path_sigma={path_sigma:.2f}", flush=True)

    pin_grid, vis_grid = 1., 2.
    pins_list = []
    if pairs and any(e.runspeed for es in lives.values() for e in es):
        pins_list = [p for p in pf.pin_lives(lives, tracks, deaths, pairs, sensors, rungs, expected,
                                             grid=pin_grid, walk_path=walk_path, path_sigma=path_sigma,
                                             soft_by_life=soft_by_life, need_at_hit=False) if p["p"] is not None]
        for p in pins_list:
            p["r90"] = math.sqrt(p["area90"] / math.pi)
            n = p["p"].shape[0]
            ax = np.arange(n) * pin_grid
            X, Y = np.meshgrid(p["X0"] + ax, p["Y0"] + ax, indexing="ij")
            p["cells"] = pf.cell_mass(X, Y, p["p"], step)
            p["p"] = None
    if verbose:
        print(f"  pinned ({time.perf_counter()-t0:.1f}s): {len(pins_list)} pins", flush=True)

    vis = pf.visit_posteriors(lives, sensors, rungs, expected, step, grid=vis_grid, want=None,
                              walk_path=walk_path, path_sigma=path_sigma, soft_by_life=soft_by_life) if lives else []
    if verbose:
        print(f"  visits ({time.perf_counter()-t0:.1f}s): {len(vis)} visits", flush=True)

    # Index per-pair evidence for metadata, stationarity, and tight pins
    vis_by_pair = defaultdict(list)
    for r in vis:
        pair = (r["npc"], r["ui"])
        if r["ui"] in maps:
            vis_by_pair[pair].append(r)

    pins_by_pair = defaultdict(list)
    for p in pins_list:
        pair = (p["npc"], p["ui"])
        if p["ui"] in maps:
            pins_by_pair[pair].append(p)

    tracks_by_pair = defaultdict(dict)
    for g, tr in tracks.items():
        parts = g.split("-")
        if len(parts) < 6 or not parts[5].isdigit():
            continue
        npc = int(parts[5])
        by_ui = defaultdict(list)
        for pt_row in tr:
            if pt_row[1] in maps:
                by_ui[pt_row[1]].append(pt_row)
        for ui, pts in by_ui.items():
            tracks_by_pair[npc, ui][g] = pts

    all_pairs = set(vis_by_pair) | set(pins_by_pair) | set(tracks_by_pair)

    census = census or Census()
    entries, pair_details, map_data = {}, {}, {}
    for ui in sorted(set(census.samples) | {u for _, u in all_pairs}):
        frame = maps[ui]
        nx, ny = dimensions(frame)
        samples = census.samples[ui]
        E, numerators, opened = pass_counts(samples, frame)
        protocols = {row[2] for row in samples}
        protocol = "mixed" if len(protocols) > 1 else next(iter(protocols), "none")
        index = map_data[ui] = dict(nx=nx, ny=ny, protocol=protocol, exposure=counts(E, nx))
        if verbose:
            print(f"  map {ui}: {protocol}, {len(samples)} samples, {len(E)} cells, {sum(E.values())} passes", flush=True)
        frontier = defaultdict(dict)
        if census.last and census.last[0] == ui and census.last[2] == "synchronous":
            index["art"] = census.last[1]
            index["open"] = ";".join(f"{j*nx+i}={d!r}" for (i,j), (d, _) in opened.items())
            for cell, (_, values) in opened.items():
                for npc, w in values:
                    frontier[npc][cell] = w
        for npc in sorted({n for n,u in all_pairs if u == ui} | set(numerators)):
            pair = npc, ui
            p_vis = vis_by_pair.get(pair, ())
            p_pins = pins_by_pair.get(pair, ())
            logs = tracks_by_pair[pair]
            p_tracks = logs.values()
            pin_pts, origin, support, motion, conflict = _pair_stationary(
                pair, stations, p_vis, p_pins, logs, lives, pairs, step)
            pins_th = sorted(cluster_pins(pin_pts, frame, step))
            still = bool(pins_th)

            # Each visit gets its own location region. A rare observation must
            # survive even when other lives dominate the species-wide rate.
            outline = {pt.cell(x*(frame.width/1000), y*(frame.height/1000), step) for x, y in pins_th}
            pin_cells = set(outline)
            for v in (*p_vis, *p_pins):
                if not any(v["cells"].get(pin) for pin in pin_cells):
                    outline.update(hpd_cells(v["cells"], 0.85))
            for track in p_tracks:
                for _, _, x, y, fight, *_ in track:
                    outline.add(pt.cell(x, y, step))
                    if fight:
                        break
            outline = {cell: 1 for cell in outline if 0 <= cell[0] < nx and 0 <= cell[1] < ny}
            Y = +numerators[npc]
            peak, levels = display(E, Y)
            if not outline and not levels:
                continue
            identities = {r["life"] for r in p_vis} | {r["harvest_guid"] for r in p_pins}
            log_only = logs.keys() - {pairs.get(life, life) for life in identities}
            starts = sum(logs[g][0][4] for g in log_only)
            lives_n = len(identities) + len(log_only)
            kind = "start" if starts and starts == lives_n else "both" if starts else "calm"
            meta = dict(lives=lives_n, log=len(logs), harvest=len(identities), kind=kind,
                        origin=origin, support=support, radius=step, motion=motion, conflict=conflict)
            fill = encode_quantized_rle(levels)
            entries[f"{npc}:{ui}"] = "\t".join((
                f"{meta['lives']},{meta['log']},{meta['harvest']},{meta['kind']},{int(still)},{peak!r},"
                f"{origin},{support},{step},{motion},{int(conflict)}",
                encode_pins(pins_th), counts(Y, nx), counts(frontier[npc], nx), spans(outline), packed(fill.encode("ascii"))))
            pair_details[pair] = dict(meta=meta, still=still, peak=peak, cells=len(levels),
                                      outline=len(outline), runs=fill.count("="), numerator=len(Y), pins=pins_th)

    stats = dict(
        entries=len(entries), maps=map_data,
        plate_pairs=len(plate_p),
        death_recovered_pairs=len(pairs) - len(plate_p),
        total_pairs=len(pairs),
        pins_solved=len(pins_list),
        visits_solved=len(vis),
        stations=len(stations),
        soft_samples=len(soft_samples),
        path_sigma=round(path_sigma, 3),
        calm_speed=round(expected, 3),
        pair_details=pair_details,
    )
    return entries, stats


def build_cmd(args):
    if args.step != STEP:
        raise ValueError(f"schema {SCHEMA} requires --step {STEP}, got {args.step!r}")
    t0 = time.perf_counter()
    maps = pt.frames(args.data)
    lives, rungs, kills, walk_path, soft_by_life, census, journal = {}, {}, [], {}, {}, None, {}
    n_chunks = 0
    if args.saved or args.harvest or args.through_chunk:
        if args.saved:
            db, saved = harvest.numbered_journal()
            if not db:
                raise ValueError("Harvest SavedVariables not found")
            chunks = sorted(saved.items())
        else:
            chunks = [(int(p.stem), p) for p in _archive_chunks(args.harvest, args.through_chunk)]
        n_chunks = len(chunks)
        lives, rungs, kills, walk_path, soft_by_life, census, journal = extract_harvest(chunks, maps, personal=args.namespace == "mine")
        print(f"harvest: {n_chunks} chunks, {len(lives)} lives, {len(kills)} kills, "
              f"{sum(len(v) for v in soft_by_life.values())} soft, journal={journal}", flush=True)

    tracks, deaths = {}, {}
    if args.logs:
        offsets = None
        if args.log_index:
            index = json.loads(args.log_index.read_bytes())
            offsets = index["files"]
        tracks, deaths, n_logs = extract_logs(args.logs, maps, offsets)
        print(f"logs: {n_logs} files, {len(tracks)} creature tracks, {len(deaths)} death GUIDs", flush=True)

    entries, stats = build_entries(lives, rungs, kills, walk_path, soft_by_life, tracks, deaths, maps,
                                   step=args.step, verbose=True, census=census)
    built = date.today().isoformat()
    files = write_pack(args.out, entries, journal, args.step, built, stats["maps"],
                       namespace=args.namespace, addon_name=args.addon_name)
    total_bytes = sum(f.stat().st_size for f in files) + next(args.out.glob("*.toc")).stat().st_size
    details = stats["pair_details"].values()
    print(f"numerator cells={sum(v['numerator'] for v in details):,}, "
          f"display cells={sum(v['cells'] for v in details):,}, display runs={sum(v['runs'] for v in details):,}, "
          f"pins={sum(len(v['pins']) for v in details)}, stationary={sum(v['still'] for v in details)}")
    dt = time.perf_counter() - t0
    print(f"wrote {len(entries)} entries to {args.out} ({total_bytes:,} bytes, {dt:.1f}s) | "
          f"pairs={stats['total_pairs']} (plate={stats['plate_pairs']}, death=+{stats['death_recovered_pairs']}), "
          f"visits={stats['visits_solved']}, soft_cal={stats['soft_samples']}, path_sigma={stats['path_sigma']} yd",
          flush=True)


def read_pack(path):
    """Load the published TOC through the same Lua 5.1 readers as the game."""
    import luagame
    lua = luagame.runtime()
    lua.execute(luagame.ENCODING)
    addon = Path(__file__).resolve().parents[1] / "addon" / "Harvest_Checklist"
    for filename in ("Game.lua", "Grid.lua", "Sources.lua", "Places.lua", "Fused.lua", "MapArt.lua"):
        lua.execute((addon / filename).read_bytes())
    toc, = path.glob("*.toc")
    files = [(path / name).read_bytes() for name in toc.read_text().splitlines() if name.endswith(".lua")]
    start = time.perf_counter_ns()
    for data in files:
        lua.execute(data)
    return lua, (time.perf_counter_ns() - start) / 1e6, sum(map(len, files)), toc.stat().st_size


def grid(rows):
    return {(i,j): w for j,row in rows.items() for i,w in row.items()}


def runs(rows, stride):
    for j, row in rows.items():
        for k in range(1, len(row)+1, stride):
            yield (j, *(row[k+l] for l in range(stride)))


def verify_cmd(args):
    """Re-encode every Lua-decoded stream, then independently recompute both displays."""
    frames = pt.frames(args.data)
    lua, ms, size, toc = read_pack(args.pack)
    src = lua.globals().CompendiumPlaces
    pack = src.mine or src.shipped
    F = lua.globals().HarvestChecklist.Fused
    if pack.schema != SCHEMA or pack.step != STEP:
        raise ValueError("wrong schema or grid step")
    totals = Counter()
    exposures = {}
    for ui, m in pack.maps.items():
        shared = F.Exposure(m)
        E = grid(shared)
        exposures[ui] = shared, E
        if ((m.nx, m.ny) != dimensions(frames[ui]) or counts(E, m.nx) != m.exposure
                or any(j >= m.ny or not n for (_,j), n in E.items())
                or m.protocol not in ("none", "historical", "synchronous", "mixed")):
            raise ValueError(f"bad exposure on map {ui}")
        totals["exposure"] += len(E)
    for key, raw in pack.entries.items():
        npc, ui = map(int, key.split(":"))
        e = F.Get(npc, ui)
        if not e:
            raise ValueError(f"{key}: rejected entry")
        m, Y = pack.maps[ui], grid(e.Y)
        shared, E = exposures[ui]
        if not lua.globals().rawequal(shared, e.E):
            raise ValueError(f"{key}: duplicated map exposure")
        meta, pins, y, winner, outline, fill = raw.split("\t")
        if counts(Y, m.nx) != y or not Y.keys() <= E.keys() or any(w <= 0 for w in Y.values()):
            raise ValueError(f"{key}: invalid numerator")
        open_y = {}
        previous = -1
        for k in range(1, len(e.open)+1) if e.open is not None else ():
            c = e.open[k]
            cell = c.key % m.nx, c.key // m.nx
            if c.key <= previous or cell not in E or not 0 <= c.d <= 45**2 or c.w > Y.get(cell, 0):
                raise ValueError(f"{key}: invalid open winner")
            previous = c.key
            open_y[cell] = c.w
        if counts(open_y, m.nx) != winner:
            raise ValueError(f"{key}: invalid open pass")
        region = {(i,j): 1 for j,a,b in runs(e.outline.rows, 2) for i in range(a,b+1)} if e.outline else {}
        if (spans(region) != outline or any(i >= m.nx or j >= m.ny for i,j in region)
                or (e.outline and len(region) != e.outline.n)):
            raise ValueError(f"{key}: invalid location region")
        points = [(p.x,p.y) for p in e.pins.values()]
        frame = frames[ui]
        if encode_pins(points) != pins or any(pt.cell(x*(frame.width/1000), y*(frame.height/1000), STEP)
                                              not in region for x,y in points):
            raise ValueError(f"{key}: invalid pin")
        peak, levels = display(E, Y)
        cached = sorted(runs(e.rows, 4))
        expanded = {(i,j): 16*cov+q for j,a,b,q,cov in cached for i in range(a,b+1)}
        if (peak != e.peak or levels != expanded or spans(levels) != fill
                or (e.shape.n if e.shape else 0) != len(levels)):
            raise ValueError(f"{key}: Python display disagrees with cached spans")
        F.Rebuild(e)
        if sorted(runs(e.rows, 4)) != cached or peak != e.peak:
            raise ValueError(f"{key}: live Lua display disagrees with Python")
        totals.update(entries=1, numerator=len(Y), outline=len(region), pins=len(points),
                      display=len(levels), runs=len(cached), outline_only=int(not levels))
    print(dict(totals), "all Lua and Python grids, spans and pins agree")
    print(f"Lua {size:,} bytes; addon {size+toc:,} bytes; Lua load {ms:.3f} ms")


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(required=True)
    b = sub.add_parser("build", help="build a Compendium_Places or Compendium_PlacesLocal addon pack")
    b.add_argument("--saved", action="store_true", help="use Harvest SavedVariables and its numbered archive")
    b.add_argument("--log-index", type=Path, help="read only the file prefixes recorded in combatlog/read.json")
    b.add_argument("--harvest", type=Path, help="directory of numbered Harvest .txt chunks")
    b.add_argument("--through-chunk", type=Path, help="optional last numbered .txt chunk to include")
    b.add_argument("--logs", type=Path, help="directory of WoWCombatLog-*.txt files")
    b.add_argument("--data", type=Path, required=True, help="gamedata directory holding UiMapAssignment.csv")
    b.add_argument("--out", type=Path, required=True, help="output addon directory")
    b.add_argument("--namespace", choices=("mine", "shipped"), default="mine")
    b.add_argument("--addon-name", type=str, default=None)
    b.add_argument("--step", type=int, default=4)
    b.set_defaults(run=build_cmd)
    v = sub.add_parser("verify", help="independently audit all written fields and time their Lua load")
    v.add_argument("--pack", type=Path, required=True)
    v.add_argument("--data", type=Path, required=True)
    v.set_defaults(run=verify_cmd)
    args = cli.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
