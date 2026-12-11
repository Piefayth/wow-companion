"""Build settled fused creature-map packs (Compendium_Places / Compendium_PlacesLocal).

Run with:
    python -I tools/guard.py tools/places_pack.py build \\
        --harvest <harvest_chunk_dir> \\
        --logs <WoW_Logs_dir> \\
        --data <gamedata_dir> \\
        --out <output_addon_dir> \\
        [--namespace mine|shipped] [--addon-name NAME] [--step 4]

Outputs a standalone optional WoW data addon (<AddonName>.toc + Data.lua) registering
CompendiumPlaces.<namespace> (schema 2, fixed 4-yard step) with compact quantized RLE density grids:
  - meta: lives, log lives, harvest lives, kind ("calm" | "start" | "both"), stationary (0|1), peak cell mass, omitted tail mass
  - bins: exact mean cell mass per occupied quantization bin ("1=w1,...,f=w15")
  - pins: tight settled home points (r90 <= step) for stationary NPCs in map thousandths
  - cells: quantized 4-bit (1..15, hex 1..f) RLE density levels inside the 85% HPD habitat mask (or tight home cells for proven stationary entries)
  - cutoff: server unix epoch of the last folded Harvest observation (for live merge in Fused.lua)
"""
import argparse
import math
import sys
import time
from collections import Counter, defaultdict
from datetime import date
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parent))
import harvest
import places_fusion as pf
import places_truth as pt

SCHEMA = 2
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
      - tail_mass: total density mass outside keep_cells (for 85% HPD preservation on live merge)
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


def cluster_pins(points_yd, frame, radius=4.0, with_centers=False):
    """Cluster tight home points (yards) within `radius` and return map thousandths [(x, y)].
    When `with_centers=True`, also returns yard cluster centers with weights [(cx, cy, count)]."""
    if not points_yd or not frame or frame.width <= 0 or frame.height <= 0:
        return ([], []) if with_centers else []
    pts = sorted(points_yd)
    clusters = []  # [sum_x, sum_y, count]
    for x, y in pts:
        best = None
        best_d = radius + 1e-9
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
    paired = []
    for sx, sy, n in clusters:
        cx, cy = sx / n, sy / n
        tx = max(0.0, min(1000.0, round(cx / frame.width * 1000.0, 1)))
        ty = max(0.0, min(1000.0, round(cy / frame.height * 1000.0, 1)))
        paired.append(((tx, ty), (cx, cy, n)))
    paired.sort(key=lambda item: item[0])
    out = [item[0] for item in paired]
    if with_centers:
        return out, [item[1] for item in paired]
    return out


def encode_pins(pins):
    return ";".join(f"{x:g},{y:g}" for x, y in pins)


def encode_bins(bin_means):
    return ",".join(f"{q:x}={bin_means[q]:.5g}" for q in sorted(bin_means) if bin_means[q] > 0.0)


def encode_entry(meta, stationary, peak, tail_mass, bin_means, pins_str, cells_str):
    if not cells_str:
        raise ValueError("cannot encode schema-2 entry with empty cells")
    if not (math.isfinite(peak) and peak > 0.0):
        raise ValueError(f"schema-2 entry requires positive finite peak, got {peak!r}")
    if not (math.isfinite(tail_mass) and tail_mass >= 0.0):
        raise ValueError(f"schema-2 entry requires nonnegative finite tail_mass, got {tail_mass!r}")
    bins_str = encode_bins(bin_means)
    if not bins_str:
        raise ValueError("schema-2 entry requires positive bin weights")
    stat_flag = 1 if stationary else 0
    peak_str = f"{peak:.5g}"
    tail_str = f"{tail_mass:.5g}" if tail_mass > 0.0 else "0"
    return (
        f"{meta['lives']},{meta['log']},{meta['harvest']},{meta['kind']},{stat_flag},{peak_str},{tail_str}"
        f"\t{bins_str}\t{pins_str}\t{cells_str}"
    )


def _clip_density(density, frame, step):
    if not frame:
        return density
    nx = max(1, int(math.ceil(frame.width / step)))
    ny = max(1, int(math.ceil(frame.height / step)))
    return {(i, j): w for (i, j), w in density.items() if 0 <= i < nx and 0 <= j < ny and w > 0}


def _lua_quote(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t").replace("\n", "\\n") + '"'


def write_pack(out_dir, entries, cutoff, step, built, namespace="mine", addon_name=None):
    """Write <addon_name>.toc and Data.lua (plus Data_N.lua if > PER_FILE entries)."""
    if int(step) != STEP:
        raise ValueError(f"schema {SCHEMA} requires step={STEP}, got {step!r}")
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if addon_name is None:
        addon_name = "Compendium_PlacesLocal" if namespace == "mine" else "Compendium_Places"
    items = sorted(entries.items(), key=lambda kv: (int(kv[0].split(":")[0]), int(kv[0].split(":")[1])))
    split = len(items) > PER_FILE
    data_files = ["Data.lua"]
    if split:
        n_chunks = (len(items) + PER_FILE - 1) // PER_FILE
        for idx in range(1, n_chunks + 1):
            data_files.append(f"Data_{idx}.lua")
    title = "Compendium: Fused places (Local)" if namespace == "mine" else "Compendium: Fused places"
    notes = (
        "Personal settled creature density maps built locally from Harvest and combat logs, for the Compendium."
        if namespace == "mine"
        else "Settled creature density maps (quantized 4-yard cells, stationary pins) built from Harvest and combat-log fusion, for the Compendium."
    )
    toc_lines = [
        "## Interface: 16001",
        f"## Title: {title}",
        f"## Notes: {notes}",
        "## Group: WowCompanion",
        "## Author: WoW Companion",
        "",
        *data_files,
        "",
    ]
    (out_dir / f"{addon_name}.toc").write_text("\n".join(toc_lines), encoding="utf-8")

    header_lines = [
        f"-- generated by tools/places_pack.py ({namespace}): {len(items)} creature-map entries",
        "CompendiumPlaces = CompendiumPlaces or {}",
        f"CompendiumPlaces.{namespace} = {{",
        f"\tschema = {SCHEMA},",
        f"\tcutoff = {int(cutoff)},",
        f"\tstep = {int(step)},",
        f"\tbuilt = {_lua_quote(str(built))},",
        "\tentries = {",
    ]
    if not split:
        for key, val in items:
            header_lines.append(f"\t\t[{_lua_quote(key)}] = {_lua_quote(val)},")
        header_lines.extend(["\t},", "}", ""])
        (out_dir / "Data.lua").write_text("\n".join(header_lines), encoding="utf-8")
    else:
        header_lines.extend(["\t},", "}", ""])
        (out_dir / "Data.lua").write_text("\n".join(header_lines), encoding="utf-8")
        for idx in range(n_chunks):
            chunk = items[idx * PER_FILE:(idx + 1) * PER_FILE]
            lines = [
                f"-- generated by tools/places_pack.py ({namespace} part {idx + 1})",
                f"local E = CompendiumPlaces.{namespace}.entries",
            ]
            for key, val in chunk:
                lines.append(f"E[{_lua_quote(key)}] = {_lua_quote(val)}")
            lines.append("")
            (out_dir / f"Data_{idx + 1}.lua").write_text("\n".join(lines), encoding="utf-8")
    return [out_dir / f for f in data_files]


def _archive_chunks(harvest_dir, through_chunk=None):
    if through_chunk is not None:
        return pf.chunk_files(Path(through_chunk))
    harvest_dir = Path(harvest_dir)
    return sorted((p for p in harvest_dir.glob("*.txt") if p.stem.isdigit()), key=lambda p: int(p.stem))


def extract_harvest(chunks, maps):
    """Parse Harvest chunks directly into edges (by life), rungs, kills, walk_path, soft_by_life,
    and max server epoch `cutoff`."""
    clock = pf.Clock()
    raw_recs = []
    scope, reach, rungs_id, rungs = 0, None, 0, {}
    life_guids = {}
    cutoff = 0
    scope_anchors = defaultdict(list)

    for p in chunks:
        began, schema = None, 1
        for line in p.read_text(encoding="utf-8").split("\n"):
            if not line:
                continue
            r = harvest.parse_line(line, schema)
            if r["kind"] == "session":
                began, schema = r.get("time"), r.get("schema") or 1
                if r.get("start") in ("login", "reload"):
                    scope += 1
                reach = pf.num(r.get("nameplateMaxDistance"))
                if began and began > cutoff:
                    cutoff = int(began)
                continue
            if began is None:
                continue
            at = began + r["dt"]
            if at > cutoff:
                cutoff = int(at)
            if r.get("ms") is not None:
                clock.anchor(scope, at, r["ms"])
                scope_anchors[scope].append(at - r["ms"] / 1000.0)
            kind = r["kind"]
            if kind == "life" and r.get("guid"):
                life_guids[scope, r["life"]] = r["guid"]
            elif kind == "rungs":
                rungs_id += 1
                rungs[rungs_id] = {row["spell"]: (row["min"], row["max"]) for row in r["rows"] or []}
            elif kind in ("edge", "at", "kill", "soft"):
                raw_recs.append((scope, at, reach, rungs_id, r))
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

    for sc, at, rch, rid, r in raw_recs:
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
        if xy is not None and ui is not None:
            walk_path[sc].append((epoch, ui, xy[0], xy[1], ms is not None))

    for es in lives.values():
        es.sort(key=lambda e: e.t)
        prev = None
        for e in es:
            e.prev = prev if prev is not None and e.edge != "in" and prev.ui == e.ui else None
            prev = None if e.edge == "out" or e.loading == 1 else e
    for v in walk_path.values():
        v.sort()
    for v in soft_by_life.values():
        v.sort(key=lambda s: s.t)
    return lives, rungs, kills, walk_path, soft_by_life, cutoff


def extract_logs(logs_dir, maps):
    """Extract positioned creature tracks and deaths from all WoWCombatLog-*.txt files in logs_dir."""
    tracks = defaultdict(list)
    deaths = defaultdict(list)
    seg = [0]
    max_epoch = 0.0
    files = sorted(Path(logs_dir).glob("WoWCombatLog-*.txt"))
    for path in files:
        with path.open("rb") as src:
            for kind, row in pf.log_lines(src, maps, seg):
                if kind == "track":
                    guid, _, seg_id, t, ui, east, south, fight, role, event = row
                    if east is not None:
                        tracks[guid].append((t, ui, east, south, bool(fight), seg_id, event, role))
                        if t > max_epoch:
                            max_epoch = t
                elif kind == "death":
                    guid, _, t = row
                    deaths[guid].append(t)
                    if t > max_epoch:
                        max_epoch = t
    for v in tracks.values():
        v.sort()
    for v in deaths.values():
        v.sort()
    return tracks, deaths, max_epoch, len(files)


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
    if int(step) != STEP:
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
    harvest_lives_by_pair = defaultdict(set)
    for r in vis:
        pair = (r["npc"], r["ui"])
        if r["ui"] in maps:
            vis_by_pair[pair].append(r)
            harvest_lives_by_pair[pair].add(r["life"])

    pins_by_pair = defaultdict(list)
    for p in pins_list:
        pair = (p["npc"], p["ui"])
        if p["ui"] in maps:
            pins_by_pair[pair].append(p)
            harvest_lives_by_pair[pair].add(p["harvest_guid"])

    tracks_by_pair = defaultdict(list)
    log_lives_by_pair = defaultdict(set)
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
            log_lives_by_pair[npc, ui].add(g)

    all_pairs = set(vis_by_pair) | set(pins_by_pair) | set(tracks_by_pair)
    seen_homes, seen_starts = pf.fused_evidence(all_pairs, vis, pins_list, tracks, pairs, step)

    pinned_h = {p["harvest_guid"] for p in pins_list}
    placed_h = pinned_h | {r["life"] for r in vis}
    paired_l = {pairs[h] for h in placed_h if h in pairs}

    entries = {}
    pair_details = {}
    for pair in sorted(all_pairs):
        npc, ui = pair
        frame = maps.get(ui)
        h = seen_homes.get(pair, Counter())
        s = seen_starts.get(pair, Counter())
        if not h and not s:
            continue
        p_vis = vis_by_pair.get(pair, ())
        p_pins = pins_by_pair.get(pair, ())
        p_tracks = tracks_by_pair.get(pair, ())
        still = _pair_stationary(npc, ui, stations, p_vis, p_pins, p_tracks, step)
        calm_d, start_d = pf.fused_map(h, s, delta if still else K, C)
        if h and s:
            kind = "both"
            density = calm_d
        elif h:
            kind = "calm"
            density = calm_d
        else:
            kind = "start"
            density = start_d
        density = _clip_density(density, frame, step)
        if not density:
            continue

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
        pins_th, pin_centers = cluster_pins(pin_pts, frame, radius=float(step), with_centers=True) if pin_pts else ([], [])

        # Proven stationary NPCs with settled home pins emit only the tight home cells
        # around those pins (preserving full life mass without wide unflipped-visit halos).
        if still and pin_centers:
            total_mass = sum(density.values())
            total_w = sum(n for _, _, n in pin_centers)
            pin_density = Counter()
            for cx, cy, n in pin_centers:
                pin_density[pt.cell(cx, cy, step)] += total_mass * (n / total_w)
            tight_density = _clip_density(pin_density, frame, step)
            if tight_density:
                density = tight_density
                keep_set = set(density)
            else:
                keep_set = hpd_cells(density, 0.85)
        else:
            keep_set = hpd_cells(density, 0.85)

        peak, qcells, bin_means, tail_mass = quantize_density(density, keep_set, Q_MAX)
        if not qcells:
            continue
        cells_str = encode_quantized_rle(qcells)
        n_runs = sum(part.count(",") + 1 for part in cells_str.split(";")) if cells_str else 0

        h_set = harvest_lives_by_pair.get(pair, set())
        l_set = log_lives_by_pair.get(pair, set())
        unpaired_l = l_set - paired_l
        meta = dict(lives=len(h_set) + len(unpaired_l), log=len(l_set), harvest=len(h_set), kind=kind)

        key = f"{npc}:{ui}"
        entries[key] = encode_entry(meta, still, peak, tail_mass, bin_means, encode_pins(pins_th), cells_str)
        pair_details[pair] = dict(
            meta=meta, still=still, peak=peak, tail_mass=tail_mass, bin_means=bin_means,
            cells=len(qcells), runs=n_runs, pins=pins_th,
        )

    stats = dict(
        entries=len(entries),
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
    if int(args.step) != STEP:
        raise ValueError(f"schema {SCHEMA} requires --step {STEP}, got {args.step!r}")
    t0 = time.perf_counter()
    maps = pt.frames(args.data)
    lives, rungs, kills, walk_path, soft_by_life, h_cutoff = {}, {}, [], {}, {}, 0
    n_chunks = 0
    if args.harvest or args.through_chunk:
        chunks = _archive_chunks(args.harvest, args.through_chunk)
        n_chunks = len(chunks)
        lives, rungs, kills, walk_path, soft_by_life, h_cutoff = extract_harvest(chunks, maps)
        print(f"harvest: {n_chunks} chunks, {len(lives)} lives, {len(kills)} kills, "
              f"{sum(len(v) for v in soft_by_life.values())} soft, cutoff={h_cutoff}", flush=True)

    tracks, deaths, log_max, n_logs = {}, {}, 0.0, 0
    if args.logs:
        tracks, deaths, log_max, n_logs = extract_logs(args.logs, maps)
        print(f"logs: {n_logs} files, {len(tracks)} creature tracks, {len(deaths)} death GUIDs", flush=True)

    cutoff = h_cutoff if h_cutoff > 0 else int(log_max)
    entries, stats = build_entries(lives, rungs, kills, walk_path, soft_by_life, tracks, deaths, maps,
                                   step=args.step, verbose=True)
    built = date.today().isoformat()
    files = write_pack(args.out, entries, cutoff, args.step, built,
                       namespace=args.namespace, addon_name=args.addon_name)
    total_bytes = sum(f.stat().st_size for f in files)
    dt = time.perf_counter() - t0
    print(f"wrote {len(entries)} entries to {args.out} ({total_bytes:,} bytes, {dt:.1f}s) | "
          f"pairs={stats['total_pairs']} (plate={stats['plate_pairs']}, death=+{stats['death_recovered_pairs']}), "
          f"visits={stats['visits_solved']}, soft_cal={stats['soft_samples']}, path_sigma={stats['path_sigma']} yd",
          flush=True)


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(required=True)
    b = sub.add_parser("build", help="build a Compendium_Places or Compendium_PlacesLocal addon pack")
    b.add_argument("--harvest", type=Path, help="directory of numbered Harvest .txt chunks")
    b.add_argument("--through-chunk", type=Path, help="optional last numbered .txt chunk to include")
    b.add_argument("--logs", type=Path, help="directory of WoWCombatLog-*.txt files")
    b.add_argument("--data", type=Path, required=True, help="gamedata directory holding UiMapAssignment.csv")
    b.add_argument("--out", type=Path, required=True, help="output addon directory")
    b.add_argument("--namespace", choices=("mine", "shipped"), default="mine")
    b.add_argument("--addon-name", type=str, default=None)
    b.add_argument("--step", type=int, default=4)
    b.set_defaults(run=build_cmd)
    args = cli.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
