"""Mock sheets of how the Compendium could draw where a creature stands (the developers'; never run
by the agents). The PC's copies of Harvest's journal (%LOCALAPPDATA%\\wow-companion\\harvest\\...)
are folded through the real Records.lua, Grid.lua and Places.lua, as the game folds them, and for a
few creatures of one map the sheets show, side by side:

  E  the player's pick (2026-12-04): the true region (B) with an opaque border and a translucent
     fill, its spots as dots; and the same with the heat map (C) over it, which a press toggles
     (E-<npc>.png, and 00-overview-E.png for every creature at the preview's scale)

for reference (ref-<npc>.png):
  A  the circle the Compendium draws today (Places.lua's place: G.Region's enclosing circle)
  B  the true region: every sample point (STEP yards apart) where all of one life's bounds hold,
     the union over its lives and sightings; a roamer's, each record's annulus where it was then
  C  a heat map of where the player stood when a record of it was written (the sightings' places)
  D  the true region's outline alone

at the preview's scale and the big map's. The background is the player's own path on that map
(faint dots), never invented art. The region keeps places as Places.lua does: a place holding a
smaller one of the same creature is left out. Prints each sheet's path and E's in-game draw cost:
its fill tiles of TILE pixels, its border as the raster's edge (straight runs, one line texture
each) or as a traced outline simplified to a pixel (one line texture a segment), the heat's tiles.

    python tools/render_places.py OUT_DIR NPC=label ...     (needs lupa, numpy, matplotlib)

Map: Orgrimmar, 1454, 1403 x 935 yd (C_Map.GetMapWorldSize, read 2026-12-03); main()'s
arguments take another.
"""
import glob
import math
import os
import sys

import numpy as np
from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
STEP = 1.5  # yards between the region's sample points
PREVIEW = (220, 150)
BIG = (460, 330)
TILE = {"preview": 4, "big": 6}  # pixels a fill tile would be in game
HOLD_SLACK = 0.1


def load():
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("Harvest = {}")
    lua.globals().Harvest.Model = lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
    for f in ("Records.lua", "Grid.lua", "Places.lua"):
        lua.execute(open(os.path.join(ROOT, "addon", "Harvest_Checklist", f), encoding="utf-8").read())
    return lua


def fold(lua, mapid):
    files = sorted(glob.glob(os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", "*", "*.txt")),
                   key=lambda p: (os.path.dirname(p), int(os.path.splitext(os.path.basename(p))[0])))
    if not files:
        sys.exit("no journal copies on this PC")
    texts = lua.table_from([open(p, encoding="utf-8").read() for p in files])
    run = lua.eval(r"""
function(texts, map)
	local R, T, G = HarvestChecklist.Records, HarvestChecklist.Places, HarvestChecklist.Grid
	local f = T.Facts()
	local seen, path = {}, {}
	local plates, scope, inside = G.Plates(), nil, false
	for _, text in ipairs(texts) do
		R.Read(text, function(rec, time)
			if rec.kind == "session" then
				plates = G.Plates(rec)
				if rec.start == "login" or rec.start == "reload" or not scope then scope = rec.time end
				inside = rec.instance ~= nil and rec.instance ~= "none"
			elseif rec.kind == "instance" then
				inside = rec.type ~= nil and rec.type ~= "none"
			end
			if inside then return end
			T.Add(f, rec, time, scope, plates.reach)
			if rec.map == map and rec.x and rec.y then
				local id = (rec.kind == "unit" or rec.kind == "edge" or rec.kind == "vendor" or rec.kind == "trainer") and rec.npc
					or (rec.kind == "dialog" and rec.src == "npc" and rec.id) or nil
				if id then
					seen[id] = seen[id] or {}
					table.insert(seen[id], { rec.x, rec.y })
				elseif rec.kind == "at" then
					path[#path + 1] = { rec.x, rec.y }
				end
			end
		end)
	end
	return f, seen, path
end
""")
    return run(texts, mapid)


def pts(t):
    return np.array([[p[1], p[2]] for p in t.values()], dtype=float) if t else np.zeros((0, 2))


def region_box(cons, xs, ys):
    """the points of the grid xs, ys where every bound of cons holds, as (j0, i0, ok) over the box
    of its tightest bound (no point lies outside it); None when none holds"""
    tight = min((c for c in cons if c["hi"] < math.inf), key=lambda c: c["hi"])
    i0, i1 = np.searchsorted(xs, tight["x"] - tight["hi"]), np.searchsorted(xs, tight["x"] + tight["hi"], "right")
    j0, j1 = np.searchsorted(ys, tight["y"] - tight["hi"]), np.searchsorted(ys, tight["y"] + tight["hi"], "right")
    if i0 >= i1 or j0 >= j1:
        return None
    gx, gy = np.meshgrid(xs[i0:i1], ys[j0:j1])
    ok = np.ones(gx.shape, dtype=bool)
    for c in cons:
        d = np.hypot(gx - c["x"], gy - c["y"])
        ok &= (d >= c["lo"]) & (d <= c["hi"])
        if not ok.any():
            return None
    return (j0, i0, ok)


def holds(a, b):
    """whether region a holds all of region b (both region_box's)"""
    (aj, ai, ao), (bj, bi, bo) = a, b
    h, w = max(aj + ao.shape[0], bj + bo.shape[0]), max(ai + ao.shape[1], bi + bo.shape[1])
    j, i = min(aj, bj), min(ai, bi)
    A = np.zeros((h - j, w - i), dtype=bool)
    A[aj - j: aj - j + ao.shape[0], ai - i: ai - i + ao.shape[1]] = ao
    B = np.zeros_like(A)
    B[bj - j: bj - j + bo.shape[0], bi - i: bi - i + bo.shape[1]] = bo
    # Places.lua tests circles exactly; on the raster a held place's rim may fall a sample outside
    # the holder's (HOLD_SLACK of its points at most)
    return (B & ~A).sum() <= HOLD_SLACK * B.sum()


def yards(b, m, rounded):
    e = rounded if (float(b.x) % 1 == 0 and float(b.y) % 1 == 0) else 0.0
    hi = float(b.hi) if b.hi != math.inf and float(b.hi) < 1e300 else math.inf
    return {"x": float(b.x) / 1000 * m[0], "y": float(b.y) / 1000 * m[1], "lo": max(0.0, float(b.lo) - e), "hi": hi + e}


def creature(lua, f, mapid, m, npc):
    """its places (Places.lua) and the bound lists of B: a life's whole list, or a moved life's
    records one by one (each the bounds one place of the player's set), and each sighting"""
    places = lua.globals().HarvestChecklist.Places.Places(f, mapid, lua.table_from({"w": m[0], "h": m[1]}), npc)
    rounded = math.hypot(*m) / 2000
    lists = []
    for l in (f.livesOf[npc] or {}).values():
        if l.map != mapid:
            continue
        cons = [yards(l.bounds[i], m, rounded) for i in range(1, len(l.bounds) + 1)]
        cons = [c for c in cons if c["hi"] < math.inf] + [c for c in cons if c["hi"] == math.inf]
        if not any(c["hi"] < math.inf for c in cons):
            continue
        # does the whole life share a point? if not, it moved: one list per place of the player's
        by = {}
        for c in cons:
            by.setdefault((c["x"], c["y"]), []).append(c)
        lists.append(("life", cons, list(by.values())))
    sights = f.sights[npc]
    s = sights[mapid] if sights else None
    for b in ([s[i] for i in range(1, len(s) + 1)] if s else []):
        c = yards(b, m, rounded)
        if c["hi"] < math.inf:
            lists.append(("sight", [c], [[c]]))
    return places, lists


def frame(cx, cy, span_w, aspect):
    h = span_w / aspect
    return (cx - span_w / 2, cx + span_w / 2, cy - h / 2, cy + h / 2)


def views_of(places, seen_yd):
    circles = []
    for kind in ("spots", "areas", "patches"):
        t = places[kind]
        if t:
            for i in range(1, len(t) + 1):
                p = t[i]
                circles.append((kind, float(p.x), float(p.y), float(p.r)))
    if circles:
        xmin = min(x - r for _, x, y, r in circles); xmax = max(x + r for _, x, y, r in circles)
        ymin = min(y - r for _, x, y, r in circles); ymax = max(y + r for _, x, y, r in circles)
    else:
        xmin, ymin = seen_yd.min(axis=0); xmax, ymax = seen_yd.max(axis=0)
    cx, cy = (xmin + xmax) / 2, (ymin + ymax) / 2
    span = max(xmax - xmin, (ymax - ymin) * PREVIEW[0] / PREVIEW[1], 60) * 1.3
    return circles, {"preview": (PREVIEW, frame(cx, cy, span, PREVIEW[0] / PREVIEW[1])),
                     "big": (BIG, frame(cx, cy, max(span * 1.6, 300), BIG[0] / BIG[1]))}


def raster(lists, view):
    """the true region on view's grid (a sample a half pixel, at most STEP yards apart), as
    Places.lua keeps places: each life's whole list where it shares a point and each sighting,
    a region holding a smaller one of the same creature left out (it says nothing that one does
    not); a life whose bounds share no point (it moved) is where it was at each record, each
    place of the player's annulus, all of them kept"""
    px, (x0, x1, y0, y1) = view
    res = (x1 - x0) / px[0]
    step = min(STEP, res / 2)
    xs, ys = np.arange(x0, x1, step), np.arange(y0, y1, step)
    mask = np.zeros((len(ys), len(xs)), dtype=bool)
    places, patches = [], []
    for kind, cons, parts in lists:
        r = region_box(cons, xs, ys)
        if r is not None:
            places.append(r)
            continue
        # it shares no point in view: moved, or its place lies outside the view
        t = min((c for c in cons if c["hi"] < math.inf), key=lambda c: c["hi"])
        whole = region_box(cons, np.arange(t["x"] - t["hi"], t["x"] + t["hi"] + 1, 0.5),
                           np.arange(t["y"] - t["hi"], t["y"] + t["hi"] + 1, 0.5))
        if whole is None:
            for part in parts:
                if any(c["hi"] < math.inf for c in part):
                    q = region_box(part, xs, ys)
                    if q is not None:
                        patches.append(q)
    places.sort(key=lambda r: int(r[2].sum()))
    kept = []
    for r in places:
        if not any(holds(r, k) for k in kept):
            kept.append(r)
    for j0, i0, ok in kept + patches:
        mask[j0: j0 + ok.shape[0], i0: i0 + ok.shape[1]] |= ok
    return xs, ys, step, res, mask


def runs_of(edges):
    """straight runs of True along each row of edges"""
    total = 0
    for line in edges:
        total += int(np.sum(np.diff(np.concatenate(([0], line.astype(int), [0]))) == 1))
    return total


def border_cost(mask, step, res, tpx):
    """the region as game textures at tile resolution (tpx pixels): its fill tiles; its border
    (a) as the raster's edge, the tile sides where the region meets the outside merged into
    straight runs (one line texture a run), (b) as a traced outline (marching squares) simplified
    to one pixel, one line texture a segment"""
    import matplotlib.pyplot as plt
    k = max(1, int(round(tpx * res / step)))
    h, w = mask.shape
    t = mask[: h - h % k, : w - w % k].reshape(h // k, k, w // k, k).any(axis=(1, 3))
    vertical = np.diff(np.pad(t, ((0, 0), (1, 1))).astype(int), axis=1) != 0   # rows x (cols+1)
    horizontal = np.diff(np.pad(t, ((1, 1), (0, 0))).astype(int), axis=0) != 0  # (rows+1) x cols
    runs = runs_of(vertical.T) + runs_of(horizontal)
    segs = 0
    if mask.any():
        fig = plt.figure()
        cs = plt.contour(mask.astype(float), levels=[0.5])
        tol = res / step  # one pixel, in sample units
        for path in cs.allsegs[0]:
            segs += len(simplify(np.asarray(path), tol)) - 1
        plt.close(fig)
    return int(t.sum()), runs, segs


def simplify(pts, tol):
    """Douglas-Peucker"""
    if len(pts) < 3:
        return pts
    a, b = pts[0], pts[-1]
    ab = b - a
    n = np.hypot(*ab)
    d = np.abs(ab[0] * (pts[:, 1] - a[1]) - ab[1] * (pts[:, 0] - a[0])) / n if n > 0 else np.hypot(*(pts - a).T)
    i = int(np.argmax(d))
    if d[i] > tol:
        return np.vstack((simplify(pts[: i + 1], tol)[:-1], simplify(pts[i:], tol)))
    return np.array([a, b])


BRONZE = (0.78, 0.60, 0.32)
BLUE = (0.42, 0.58, 0.80)


def axis(ax, view, pth):
    px, (x0, x1, y0, y1) = view
    ax.set_facecolor("#2a241b")
    ax.set_xlim(x0, x1); ax.set_ylim(y1, y0); ax.set_aspect("equal")
    ax.set_xticks([]); ax.set_yticks([])
    for s in ax.spines.values():
        s.set_color("#5a4a32")
    if len(pth):
        ax.scatter(pth[:, 0], pth[:, 1], s=0.4, c="#4f4533", linewidths=0)


def draw_fill(ax, xs, ys, step, mask, color, alpha):
    rgba = np.zeros(mask.shape + (4,))
    rgba[mask] = color + (alpha,)
    ax.imshow(rgba, extent=(xs[0], xs[0] + len(xs) * step, ys[0] + len(ys) * step, ys[0]), interpolation="nearest")


def draw_heat(ax, view, sp, tpx):
    px, (x0, x1, y0, y1) = view
    inv = sp[(sp[:, 0] >= x0) & (sp[:, 0] <= x1) & (sp[:, 1] >= y0) & (sp[:, 1] <= y1)] if len(sp) else sp
    if not len(inv):
        return 0
    bins = (max(4, int(px[0] / tpx)), max(4, int(px[1] / tpx)))
    h, _, _ = np.histogram2d(inv[:, 0], inv[:, 1], bins=bins, range=[[x0, x1], [y0, y1]])
    hm = np.ma.masked_equal(h.T, 0)
    ax.imshow(np.log1p(hm), extent=(x0, x1, y1, y0), cmap="YlOrBr", alpha=0.75, interpolation="nearest")
    return int((h > 0).sum())


def draw_E(ax, xs, ys, step, mask, circles):
    draw_fill(ax, xs, ys, step, mask, BRONZE, 0.28)
    if mask.any():
        ax.contour(xs + step / 2, ys + step / 2, mask.astype(float), levels=[0.5], colors=[BRONZE], linewidths=1.6)
    for kind, x, y, r in circles:
        if kind == "spots":
            ax.plot([x], [y], marker="o", ms=4.5, color="#f0d890", markeredgecolor="#3a2c18", markeredgewidth=0.8)


def label_rows(axes, views):
    for row, v in enumerate(("preview", "big")):
        px, (x0, x1, y0, y1) = views[v]
        axes[row][0].set_ylabel(f"{v} {px[0]}x{px[1]}px\n{(x1 - x0):.0f} yd across", color="#d8c8a8", fontsize=8)


def render(npc, label, places, lists, seen, path, m, out_dir):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.patches import Circle

    sp = np.array([[float(p[1]) / 1000 * m[0], float(p[2]) / 1000 * m[1]] for p in seen]) if seen else np.zeros((0, 2))
    pth = np.array([[float(p[1]) / 1000 * m[0], float(p[2]) / 1000 * m[1]] for p in path]) if path else np.zeros((0, 2))
    circles, views = views_of(places, sp)
    grids = {v: raster(lists, views[v]) for v in views}
    costs = {}

    # E, the headline: without and with the heat map
    fig, axes = plt.subplots(2, 2, figsize=(2 * 4.8, 2 * 3.6), dpi=100)
    fig.patch.set_facecolor("#14110d")
    for row, v in enumerate(("preview", "big")):
        xs, ys, step, res, mask = grids[v]
        tiles, runs, segs = border_cost(mask, step, res, TILE[v])
        for col in range(2):
            ax = axes[row][col]
            axis(ax, views[v], pth)
            heat = draw_heat(ax, views[v], sp, TILE[v]) if col == 1 else None
            draw_E(ax, xs, ys, step, mask, circles)
            if row == 0:
                ax.set_title("E  true region: border + fill" if col == 0 else "E + heat map (a press toggles it)",
                             color="#d8c8a8", fontsize=9)
            if col == 1:
                costs[v] = {"fill tiles": tiles, "border runs": runs, "outline segments": segs, "heat tiles": heat,
                            "tile px": TILE[v]}
    label_rows(axes, views)
    fig.suptitle(f"npc {npc}: {label}", color="#e8dcc0", fontsize=11)
    fig.tight_layout()
    e_path = os.path.join(out_dir, f"E-{npc}.png")
    fig.savefig(e_path, facecolor=fig.get_facecolor())
    plt.close(fig)

    # A-D, for reference
    fig, axes = plt.subplots(2, 4, figsize=(4 * 4.8, 2 * 3.6), dpi=100)
    fig.patch.set_facecolor("#14110d")
    for row, v in enumerate(("preview", "big")):
        xs, ys, step, res, mask = grids[v]
        for col, opt in enumerate("ABCD"):
            ax = axes[row][col]
            axis(ax, views[v], pth)
            if opt == "A":
                for kind, x, y, r in circles:
                    c = (1.0, 0.82, 0.0) if kind != "patches" else (0.4, 0.6, 1.0)
                    ax.add_patch(Circle((x, y), r, facecolor=c + (0.25,), edgecolor=c, lw=1))
                    if kind == "spots":
                        ax.plot([x], [y], marker="o", ms=4, color=c)
            elif opt == "B":
                draw_fill(ax, xs, ys, step, mask, BRONZE, 0.55)
            elif opt == "C":
                draw_heat(ax, views[v], sp, TILE[v])
            elif opt == "D" and mask.any():
                ax.contour(xs + step / 2, ys + step / 2, mask.astype(float), levels=[0.5], colors=[BLUE], linewidths=1.2)
            if row == 0:
                ax.set_title({"A": "A today's circle", "B": "B true region, filled", "C": "C where it was seen from",
                              "D": "D true region, outline"}[opt], color="#d8c8a8", fontsize=9)
    label_rows(axes, views)
    fig.suptitle(f"npc {npc}: {label} (reference)", color="#e8dcc0", fontsize=11)
    fig.tight_layout()
    ref_path = os.path.join(out_dir, f"ref-{npc}.png")
    fig.savefig(ref_path, facecolor=fig.get_facecolor())
    plt.close(fig)
    return e_path, ref_path, costs, (circles, views, grids, sp, pth)


def overview(items, out_dir):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    n = len(items)
    fig, axes = plt.subplots(2, n, figsize=(n * 3.6, 2 * 2.8), dpi=100)
    fig.patch.set_facecolor("#14110d")
    for i, (npc, label, (circles, views, grids, sp, pth)) in enumerate(items):
        xs, ys, step, res, mask = grids["preview"]
        for row in range(2):
            ax = axes[row][i]
            axis(ax, views["preview"], pth)
            if row == 1:
                draw_heat(ax, views["preview"], sp, TILE["preview"])
            draw_E(ax, xs, ys, step, mask, circles)
        axes[0][i].set_title(f"{npc}\n{label}", color="#d8c8a8", fontsize=8)
    axes[0][0].set_ylabel("E", color="#d8c8a8")
    axes[1][0].set_ylabel("E + heat", color="#d8c8a8")
    fig.suptitle("Overview: E at the preview's scale (220x150 px)", color="#e8dcc0", fontsize=11)
    fig.tight_layout()
    p = os.path.join(out_dir, "00-overview-E.png")
    fig.savefig(p, facecolor=fig.get_facecolor())
    plt.close(fig)
    return p


def main(picks, out_dir, mapid=1454, m=(1403.0, 935.0)):
    os.makedirs(out_dir, exist_ok=True)
    lua = load()
    f, seen, path = fold(lua, mapid)
    path_l = [path[i] for i in range(1, len(path) + 1)]
    items, report = [], []
    for npc, label in picks:
        places, lists = creature(lua, f, mapid, m, npc)
        s = seen[npc]
        s_l = [s[i] for i in range(1, len(s) + 1)] if s else []
        e_path, ref_path, costs, data = render(npc, label, places, lists, s_l, path_l, m, out_dir)
        items.append((npc, label, data))
        report.append((npc, label, e_path, ref_path, costs))
    return overview(items, out_dir), report


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    chosen = [(int(a.split("=")[0]), a.split("=", 1)[1] if "=" in a else "") for a in sys.argv[2:]]
    ov, rep = main(chosen, out)
    print(ov)
    for npc, label, e, r, costs in rep:
        print(npc, label, e, r, costs)
