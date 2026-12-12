"""Build settled fused creature-map packs (Compendium_Places / Compendium_PlacesLocal).

Run with:
    python -I tools/guard.py tools/places_pack.py build \\
        --harvest <harvest_chunk_dir> \\
        --logs <WoW_Logs_dir> \\
        --data <gamedata_dir> \\
        --out <output_addon_dir> \\
        [--namespace mine|shipped] [--addon-name NAME] [--step 4]

Schema 3 holds four-yard HPD display spans, stationary pins and a complete binary32 mass
field. Personal identities retain the centered distributions and shared displacement kernels
that contributed to the field. --saved includes the Harvest save and its numbered archive;
--log-index bounds reads to the byte offsets in combatlog/read.json. verify reloads the
written addon in Lua 5.1 and audits its mass, HPD spans and pins against the map dimensions.
"""
import argparse
import base64
import json
import zlib
import math
import struct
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

SCHEMA = 3
STEP = 4
Q_MAX = 15
PER_FILE = 12000  # entries per Lua file (2 constants each -> 24,000 << Lua 5.1's 262,143 limit)

# Fallback sensor calibration measured on Forever (fusion-report.md), used ONLY when a build
# has zero combat logs (Harvest-only) so paired/station calibration cannot run from local logs.
_FALLBACK_CALIBRATION = dict(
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
        self.pooled = {k: _FALLBACK_CALIBRATION[k] for k in ("A", "B", "rung_max", "rung_min")}
        self.show = _FALLBACK_CALIBRATION["show"]
        self.state_eps = dict(_FALLBACK_CALIBRATION["state_eps"])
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
    total = sum(t[0] for t in items)
    target = mass * total
    out = set()
    acc = 0.0
    for w, j, i in items:
        out.add((i, j))
        acc += w
        if acc >= target:
            break
    return out


def quantize_density(density, keep_cells, q_max=Q_MAX):
    """Quantize kept density cells to 1..q_max relative to peak cell mass.

    Returns (peak, qcells, bin_means, tail_mass) where:
      - qcells: {(i, j): q} with q in 1..q_max for shading
      - bin_means: {q: mean_cell_mass} for exact numerical mass reconstruction
      - tail_mass: total density mass outside keep_cells (for auditing the display bins against total mass)
    """
    if not density or not keep_cells:
        return 0.0, {}, {}, 0.0
    total_mass = sum(w for w in density.values() if w > 0.0)
    peak = max((density[c] for c in keep_cells if density.get(c, 0.0) > 0.0), default=0.0)
    if peak <= 0.0 or total_mass <= 0.0:
        return 0.0, {}, {}, 0.0
    qcells = {}
    bin_sum = defaultdict(float)
    bin_cnt = defaultdict(int)
    for c in keep_cells:
        w = density.get(c, 0.0)
        if w > 0.0:
            q = int(round(w / peak * q_max))
            q = max(1, min(q_max, q))
            qcells[c] = q
            bin_sum[q] += w
            bin_cnt[q] += 1
    if not qcells:
        return 0.0, {}, {}, 0.0
    bin_means = {q: bin_sum[q] / bin_cnt[q] for q in sorted(bin_sum)}
    kept_mass = sum(bin_sum.values())
    tail_mass = max(0.0, total_mass - kept_mass)
    return peak, qcells, bin_means, tail_mass


def encode_quantized_rle(qcells):
    """Encode quantized 4-yard cells {(i, j): q} (q in 1..15) into compact RLE string:
    'j:a1-b1=q,a2=q;j2:a-b=q' with hex level q in 1..f (i = east column, j = south row)."""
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


def encode_bins(bin_means):
    return ",".join(f"{q:x}={bin_means[q]:.5g}" for q in sorted(bin_means) if bin_means[q] > 0.0)


def encode_entry(meta, stationary, peak, tail_mass, bin_means, pins_str, cells_str, model):
    if not cells_str:
        raise ValueError("cannot encode entry with empty cells")
    if not (math.isfinite(peak) and peak > 0.0):
        raise ValueError(f"entry requires positive finite peak, got {peak!r}")
    if not (math.isfinite(tail_mass) and tail_mass >= 0.0):
        raise ValueError(f"entry requires nonnegative finite tail_mass, got {tail_mass!r}")
    bins_str = encode_bins(bin_means)
    if not bins_str:
        raise ValueError("entry requires positive bin weights")
    stat_flag = 1 if stationary else 0
    peak_str = f"{peak:.5g}"
    tail_str = f"{tail_mass:.5g}" if tail_mass > 0.0 else "0"
    return (
        f"{meta['lives']},{meta['log']},{meta['harvest']},{meta['kind']},{stat_flag},{peak_str},{tail_str}"
        f"\t{bins_str}\t{pins_str}\t{model}\t{cells_str}"
    )


def packed(text):
    return base64.b64encode(zlib.compress(text.encode("ascii"))).decode("ascii")


def pack_mass(density):
    """Binary32 by contiguous row span. Shuffle the four byte planes for deflate (nearby
    weights share exponents). Each decoded cell has at most 2**-24 relative rounding error."""
    import numpy as np
    cells = sorted((j, i) for i, j in density)
    header = bytearray()
    start = 0
    for end in range(1, len(cells) + 1):
        j, i = cells[end-1]
        if end == len(cells) or cells[end] != (j, i+1):
            header.extend(struct.pack("<III", j, cells[start][1], end-start))
            start = end
    words = np.array([density[i,j] for j,i in cells], dtype="<f4")
    if not math.isclose(float(words.sum(dtype=np.float64)), math.fsum(density.values()), rel_tol=2**-24):
        raise ValueError("binary32 field mass exceeds its rounding bound")
    if np.any(words <= 0):
        raise ValueError("cell mass is outside binary32 range")
    data = struct.pack("<I", len(header)) + header + words.view("u1").reshape(-1, 4).T.tobytes()
    return base64.b64encode(zlib.compress(data)).decode("ascii")


def kernel_grid(kernel):
    """Consecutive equal horizontal displacements share a run, including the zero-displacement kernel."""
    import numpy as np
    values, indices = np.unique(kernel, return_inverse=True)
    indices = indices.reshape(kernel.shape)
    x, y = np.nonzero(kernel)
    origin = kernel.shape[0] // 2
    levels = {(int(i)-origin, int(j)-origin): int(indices[i, j])+1 for i, j in zip(x, y)}
    weights = ",".join(f"{i+1:x}={v!r}" for i, v in enumerate(values.tolist()) if v > 0)
    return weights + "\t" + encode_quantized_rle(levels)


def bake_field(fields, frame, step):
    """Store the full field factored by life and displacement. The integral of each clipped
    translated kernel gives its map mass without expanding a kernel for every life."""
    import numpy as np
    from scipy.signal import fftconvolve
    nx, ny = math.ceil(frame.width / step), math.ceil(frame.height / step)
    lines, density = [], Counter()
    nlog = nharvest = count = 0
    kinds = set()
    for kernel_name, kernel, group in fields:
        if not group:
            continue
        kernel_mass = float(kernel.sum())
        side = kernel.shape[0]
        mid = side // 2
        sources = Counter()
        lines.append("K\t" + kernel_name)
        for life, guid, kind, nvis, cells in group:
            # Keep the whole source posterior. Each display level stores its measured mean weight.
            _, levels, means, _ = quantize_density(cells, cells)
            weights = {q: float(f"{v:.5g}") for q, v in means.items()}
            terms = Counter()
            for (i, j), level in levels.items():
                a, b = max(0, mid-i), min(side, nx+mid-i)
                c, d = max(0, mid-j), min(side, ny+mid-j)
                if a >= b or c >= d:
                    continue
                inside = kernel_mass if (a, b, c, d) == (0, side, 0, side) else float(kernel[a:b, c:d].sum())
                if inside > 0:
                    terms[i,j] = weights[level] * inside
            scale = math.fsum(terms.values())
            if not scale:
                continue
            # Round-trip doubles for the normalizer: the packed model and the display are the same sum.
            for cell in terms:
                sources[cell] += weights[levels[cell]] / scale
            identity = f"{life[0]}:{life[1]}" if isinstance(life, tuple) else life
            aliases = ",".join(dict.fromkeys(str(x) for x in (identity, guid) if x is not None))
            lines.append(f"{aliases}\t{nvis}\t{scale!r}\t{encode_bins(weights)}\t{encode_quantized_rle({c: levels[c] for c in terms})}")
            count += 1
            nlog += guid is not None
            nharvest += life is not None
            kinds.add(kind)
        if not sources:
            continue
        xs, ys = zip(*sources)
        x0, y0 = min(xs), min(ys)
        src = np.zeros((max(xs)-x0+1, max(ys)-y0+1))
        for (i, j), w in sources.items():
            src[i-x0,j-y0] = w
        result = fftconvolve(src, kernel)
        # Integer support convolution distinguishes actual tail cells from FFT roundoff.
        support = fftconvolve((src > 0).astype(float), (kernel > 0).astype(float)).round() > 0
        x0 -= mid
        y0 -= mid
        for i, j in zip(*np.nonzero(support)):
            x, y = int(i)+x0, int(j)+y0
            if 0 <= x < nx and 0 <= y < ny and result[i,j] > 0:
                density[x,y] += float(result[i,j])
    # The serialized field's binary32 relative error bound also bounds the pre-encoding sum.
    if not math.isclose(math.fsum(density.values()), count, rel_tol=2**-24):
        raise ValueError(f"clipped field mass {sum(density.values())} for {count} lives")
    meta = dict(lives=count, log=nlog, harvest=nharvest, kind="both" if len(kinds)>1 else next(iter(kinds), "calm"))
    if not density:
        return {}, meta, ""
    field = pack_mass(density)
    # Rank exactly the weights the Lua reader will see, including ties introduced by binary32.
    density = dict(zip(density, np.asarray(list(density.values()), dtype=np.float32).tolist()))
    return density, meta, field + "\t" + packed("\n".join(lines))


def write_pack(out_dir, entries, journal, step, built, kernels, namespace="mine", addon_name=None):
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
    notes = (
        "Personal settled creature density maps built locally from Harvest and combat logs, for the Compendium."
        if namespace == "mine"
        else "Settled creature density maps (quantized 4-yard cells, stationary pins) built from Harvest and combat-log fusion, for the Compendium."
    )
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
        "\tkernels = {",
        *(f"\t\t[{literal(k)}] = {literal(v)}," for k, v in kernels.items()),
        "\t},",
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


def extract_harvest(chunks, maps, *, personal=True):
    """Parse Harvest chunks directly into edges (by life), rungs, kills, walk_path, soft_by_life,
    and the closed prefix of each personal journal. Only historical paths feed the solver's interpolation.
    Schema 29 has an observed list at every sample, including unknown and empty scans."""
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
                reach = pf.plate_reach(r)
                continue
            if began is None:
                continue
            at = began + r["dt"]
            if r.get("ms") is not None:
                clock.anchor(scope, at, r["ms"])
                scope_anchors[scope].append(at - r["ms"] / 1000.0)
            kind = r["kind"]
            if kind == "life" and r.get("guid"):
                life_guids[scope, r["life"]] = r["guid"]
            elif kind == "rungs":
                rungs_id += 1
                rungs[rungs_id] = {row["spell"]: (row["min"], row["max"]) for row in r["rows"] or []}
            elif kind in ("layer", "instance"):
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
    return lives, rungs, kills, walk_path, soft_by_life, journal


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


def _pair_stationary(npc, ui, stations, pair_vis, pair_pins, pair_tracks, step):
    """Determine directly from observed evidence whether (npc, ui) is stationary on this map."""
    if (npc, ui) in stations:
        return True
    # Check Harvest calm movement fraction and same-life revisits
    if pair_vis:
        moving_frac = sum(1 for r in pair_vis if r["moving"] > 0) / len(pair_vis)
        if moving_frac > 0.05:
            return False
    revs = pf.revisits(pair_vis, step)
    if revs:
        p90_rev = pf.quantiles([d for _, d, _ in revs], (0.9,))[0]
        if p90_rev is not None and p90_rev > step:
            return False
    # Check calm combat-log steps: tolerate rare ceremony/jitter steps (<=5% moving) while
    # requiring 95% of calm steps to stay within 0.5 yd and median stretch spread <= step.
    calm_log_pts = 0
    log_steps = []
    stretch_spreads = []
    for tr in pair_tracks:
        fi = next((i for i, p in enumerate(tr) if p[4]), len(tr))
        calm = tr[:fi]
        calm_log_pts += len(calm)
        if len(calm) >= 2:
            mx = median(p[2] for p in calm)
            my = median(p[3] for p in calm)
            stretch_spreads.append(pf.quantiles([math.dist((mx, my), p[2:4]) for p in calm], (0.9,))[0])
            for a, b in zip(calm, calm[1:]):
                log_steps.append(math.dist(a[2:4], b[2:4]))
    if log_steps:
        moving_steps = sum(1 for d in log_steps if d >= 0.5)
        if moving_steps / len(log_steps) > 0.05:
            return False
        if stretch_spreads and median(stretch_spreads) > step:
            return False
    # Stationary if we have tight settled home evidence or repeated calm log lines
    has_tight = any(r["r90"] <= step for r in pair_vis) or any(p["r90"] <= step for p in pair_pins)
    return has_tight or calm_log_pts >= 2


def build_entries(lives, rungs, kills, walk_path, soft_by_life, tracks, deaths, maps, step=STEP, verbose=False):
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
                sensors.pooled[k] = _FALLBACK_CALIBRATION[k]
    else:
        sensors = FallbackSensors()
        if soft_samples:
            tmp = pf.Sensors.__new__(pf.Sensors)
            tmp.fit_soft(soft_samples)
            sensors.soft, sensors.soft_arc = tmp.soft, tmp.soft_arc
            sensors.soft_cone = tmp.soft_cone

    calm_speeds = [e.speed for es in lives.values() for e in es if e.calm() and e.speed is not None]
    expected = sum(calm_speeds) / len(calm_speeds) if calm_speeds else _FALLBACK_CALIBRATION["calm_speed"]
    path_sigma = pf.measure_path_sigma(walk_path) if walk_path else 0.0
    if verbose:
        print(f"  calibrated ({time.perf_counter()-t0:.1f}s): stations={len(stations)}, soft={len(soft_samples)}, path_sigma={path_sigma:.2f}", flush=True)

    pin_grid = max(1.0, step / 4.0)
    vis_grid = max(2.0, step / 2.0)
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

    disp = [(d, w) for _, d, w in pf.revisits(vis, step)]
    K = pf.radial_kernel([d for d, _ in disp], step, [w for _, w in disp]) if disp else np.ones((1, 1))
    C = pf.radial_kernel([p["pin_to_first_log"] for p in pins_list], step) if pins_list else np.ones((1, 1))
    delta = np.ones((1, 1))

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

    tracks_by_pair = defaultdict(list)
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
            tracks_by_pair[npc, ui].append(pts)

    all_pairs = set(vis_by_pair) | set(pins_by_pair) | set(tracks_by_pair)
    evidence = defaultdict(list)
    for pair, life, guid, kind, nvis, cells in pf.life_fields(all_pairs, vis, pins_list, tracks, pairs, step):
        evidence[pair].append((life, guid, kind, nvis, cells))

    from scipy.signal import convolve2d
    pulled = convolve2d(K, C)
    shared = {}
    entries = {}
    pair_details = {}
    for pair in sorted(all_pairs):
        npc, ui = pair
        frame = maps.get(ui)
        p_vis = vis_by_pair.get(pair, ())
        p_pins = pins_by_pair.get(pair, ())
        p_tracks = tracks_by_pair.get(pair, ())
        still = _pair_stationary(npc, ui, stations, p_vis, p_pins, p_tracks, step)
        # Tight settled home points (r90 <= step) for stationary NPCs
        pin_pts = []
        if still:
            if pair in stations:
                pin_pts.append(stations[pair])
            for p in p_pins:
                if p["r90"] <= step:
                    pin_pts.append((p["map_east"], p["map_south"]))
            for r in p_vis:
                if r["r90"] <= step:
                    pin_pts.append((r["map_east"], r["map_south"]))
            for pts in p_tracks:
                fi = next((i for i, q in enumerate(pts) if q[4]), len(pts))
                if fi > 0:
                    xs = [q[2] for q in pts[:fi]]
                    ys = [q[3] for q in pts[:fi]]
                    pin_pts.append((median(xs), median(ys)))
        pin_counts = cluster_pins(pin_pts, frame, step)
        pins_th = sorted(pin_counts)

        records = evidence[pair]
        if not records:
            continue
        groups = [[], []]
        kernel = delta if still else K
        # Fight-start evidence carries back through the measured pull only beside observed homes.
        has_home = any(rec[2] == "calm" for rec in records)
        start_kernel = (C if still else pulled) if has_home else kernel
        if pin_counts:
            pins = Counter()
            for (tx, ty), n in pin_counts.items():
                pins[pt.cell(tx * (frame.width / 1000), ty * (frame.height / 1000), step)] += n
            nx, ny = math.ceil(frame.width/step), math.ceil(frame.height/step)
            for life, guid, kind, nvis, cells in records:
                if any(0 <= i < nx and 0 <= j < ny for i, j in cells):
                    # Condition this life's location on the measured stationary home cells.
                    # A start outside their support supplies no preference among the measured homes.
                    homes = {c: cells[c] * frequency for c, frequency in pins.items() if cells.get(c)}
                    groups[0].append((life, guid, kind, nvis, homes or pins))
        else:
            for rec in records:
                groups[int(rec[2] == "start" and start_kernel is not kernel)].append(rec)
        field_groups = []
        for group_kernel, group in zip((kernel, start_kernel), groups):
            if group:
                name = "home" if group_kernel is delta else "walk" if group_kernel is K else "pull" if group_kernel is C else "pulledWalk"
                if name not in shared:
                    shared[name] = packed(kernel_grid(group_kernel))
                field_groups.append((name, group_kernel, group))
        density, meta, model = bake_field(field_groups, frame, step)
        if not density:
            continue
        keep_set = set(density) if pin_counts else hpd_cells(density, 0.85)
        peak, qcells, bin_means, tail_mass = quantize_density(density, keep_set, Q_MAX)
        if not qcells:
            continue
        # Five significant decimal digits have at most 0.5e-4 relative rounding error.
        rendered_mass = math.fsum(float(f"{bin_means[q]:.5g}") * n for q,n in Counter(qcells.values()).items())
        if not math.isclose(rendered_mass + float(f"{tail_mass:.5g}"), meta["lives"], rel_tol=0.5e-4):
            raise ValueError(f"{pair}: encoded field mass disagrees with life count")
        if any(pt.cell(x*(frame.width/1000), y*(frame.height/1000), step) not in qcells for x,y in pins_th):
            raise ValueError(f"{pair}: encoded pin outside tight shape")
        cells_str = encode_quantized_rle(qcells)
        n_runs = sum(part.count(",") + 1 for part in cells_str.split(";")) if cells_str else 0

        key = f"{npc}:{ui}"
        entries[key] = encode_entry(meta, still, peak, tail_mass, bin_means, encode_pins(pins_th), cells_str, model)
        pair_details[pair] = dict(
            meta=meta, still=still, peak=peak, tail_mass=tail_mass, bin_means=bin_means,
            cells=len(qcells), runs=n_runs, field_cells=len(density), pins=pins_th,
        )

    stats = dict(
        entries=len(entries), kernels=shared,
        plate_pairs=len(plate_p),
        death_recovered_pairs=len(pairs) - len(plate_p),
        total_pairs=len(pairs),
        pins_solved=len(pins_list),
        visits_solved=len(vis),
        stations=len(stations),
        soft_samples=len(soft_samples),
        path_sigma=round(path_sigma, 3),
        calm_speed=round(expected, 3),
        K_cells=int(K.shape[0]),
        C_cells=int(C.shape[0]),
        pair_details=pair_details,
    )
    return entries, stats


def build_cmd(args):
    if args.step != STEP:
        raise ValueError(f"schema {SCHEMA} requires --step {STEP}, got {args.step!r}")
    t0 = time.perf_counter()
    maps = pt.frames(args.data)
    lives, rungs, kills, walk_path, soft_by_life, journal = {}, {}, [], {}, {}, {}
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
        lives, rungs, kills, walk_path, soft_by_life, journal = extract_harvest(chunks, maps, personal=args.namespace == "mine")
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
                                   step=args.step, verbose=True)
    built = date.today().isoformat()
    files = write_pack(args.out, entries, journal, args.step, built, stats["kernels"],
                       namespace=args.namespace, addon_name=args.addon_name)
    total_bytes = sum(f.stat().st_size for f in files)
    details = stats["pair_details"].values()
    print(f"field cells={sum(v['field_cells'] for v in details):,}, "
          f"display cells={sum(v['cells'] for v in details):,}, display runs={sum(v['runs'] for v in details):,}, "
          f"pins={sum(len(v['pins']) for v in details)}, stationary={sum(v['still'] for v in details)}")
    dt = time.perf_counter() - t0
    print(f"wrote {len(entries)} entries to {args.out} ({total_bytes:,} bytes, {dt:.1f}s) | "
          f"pairs={stats['total_pairs']} (plate={stats['plate_pairs']}, death=+{stats['death_recovered_pairs']}), "
          f"visits={stats['visits_solved']}, soft_cal={stats['soft_samples']}, path_sigma={stats['path_sigma']} yd",
          flush=True)


def verify_cmd(args):
    """Read the written addon in Lua 5.1 and check every numerical cell, display span and pin."""
    import luagame
    maps = pt.frames(args.data)
    lua = luagame.runtime()
    lua.execute(luagame.ENCODING)
    addon = Path(__file__).resolve().parents[1] / "addon" / "Harvest_Checklist"
    for filename in ("Game.lua", "Grid.lua", "Sources.lua", "Fused.lua"):
        lua.execute((addon / filename).read_bytes())
    toc, = args.pack.glob("*.toc")
    files = [(args.pack / name).read_bytes() for name in toc.read_text().splitlines() if name.endswith(".lua")]
    start = time.perf_counter_ns()
    for data in files:
        lua.execute(data)
    load_ms = (time.perf_counter_ns() - start) / 1e6
    check = lua.eval("""function(npc,map,w,h)
        local C = HarvestChecklist
        local F, G = C.Fused, C.Grid
        local e = assert(F.Get(npc,map))
        local runs, cells, spans, mass, kept, weakest, strongest = 0,0,0,0,0,math.huge,0
        local lastJ, lastI, k
        F.EachMass(e,function(i,j,v)
            assert(i>=0 and i*e.step<w and j>=0 and j*e.step<h and v>0)
            if lastJ~=j then k=1 end
            if lastJ~=j or lastI+1~=i then spans=spans+1 end
            lastI,lastJ=i,j
            cells,mass=cells+1,mass+v
            local row=e.rows[j]
            while row and row[k] and row[k+1]<i do k=k+3 end
            if row and row[k] and row[k]<=i then
                kept,weakest=kept+v,math.min(weakest,v)
            else strongest=math.max(strongest,v) end
        end)
        for _,row in pairs(e.rows) do runs=runs+#row/3 end
        local display=F.TotalMass(e)
        local function relative(x) return math.abs(x/e.meta.lives-1) end
        assert(relative(mass)<=2^-24 and relative(display)<=0.5e-4,"mass mismatch")
        -- All serialized weights are binary32. Sum-order error for n double additions is
        -- bounded by n * machine epsilon times the total.
        local eps=cells*2^-52*mass
        if not (e.stationary and #e.pins>0) then
            assert(weakest>=strongest and kept+eps>=F.HPD_MASS*mass and kept-weakest-eps<F.HPD_MASS*mass,"HPD")
        end
        for _,p in ipairs(F.PinsInYards(e,{w=w,h=h})) do assert(G.InShape(e.shape,p.x,p.y),"pin outside") end
        return cells,spans,e.shape.n,runs,#e.pins,e.stationary and 1 or 0,relative(mass),relative(display)
    end""")
    pack = lua.globals().CompendiumPlaces
    entries = (pack.mine or pack.shipped).entries
    totals = [0] * 6
    errors = [0., 0.]
    keys = list(entries.keys())
    for key in keys:
        npc, ui = map(int, key.split(":"))
        try:
            result = check(npc, ui, maps[ui].width, maps[ui].height)
        except Exception as exc:
            raise ValueError(f"{key}: {exc}") from exc
        totals = [a+b for a,b in zip(totals, result)]
        errors = [max(a,b) for a,b in zip(errors,result[6:])]
    data_bytes = sum(map(len,files))
    print(f"{len(keys)} entries; full cells/spans {totals[0]:,}/{totals[1]:,}; "
          f"display cells/runs {totals[2]:,}/{totals[3]:,}; {totals[4]} pins, {totals[5]} stationary")
    print(f"Maximum relative mass errors: field {errors[0]:.9g}, display {errors[1]:.9g}; "
          "0 mismatches >=1%, 0 pins outside, all HPD masks verified")
    print(f"Lua {data_bytes:,} bytes; addon {data_bytes+toc.stat().st_size:,} bytes; Lua load {load_ms:.3f} ms")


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
