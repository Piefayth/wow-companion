"""The arrow followed: the real Arrow.lua, Travel, Plan and Walk on the shipped walking maps (plan_replay's runtime), a
simulated player who turns toward the needle at a stated rate and runs where they face, every frame recorded.

    python tools/guard.py tools/arrow_follow.py [trip ...] [--speed 7] [--turn 180] [--fps 60] [--csv out.csv]
                                                [--busy] [--fight seconds] [--cut]

--turn is degrees a second (the game's keyboard turn, 180; 0: turned at once, the ideal follower). --busy runs a job of
the Compendium's kind beside the arrow (every frame's slice, reading other ground, which pushes the arrow's out), and
--fps under 60 shrinks the slice as long frames do (Background's headroom): the starved slice. --fight puts the player
in a fight for that many seconds, then out as long, in turn, from the aim on. Each frame
records the player's point and facing, the needle's corner (its point and yards), the world bearing to it, the
bearing the needle shows, what the arrow shows (route, held, rest: the needle hidden, and whether the socket is
shown), and whether the needle's point is back: behind the player along the way (its nearest place on the path before
theirs) and more than 90 degrees from the way ahead (the path's segment the player is on), and how far behind: within
the follower's turning circle (speed over turn rate) a needle back is the corner they are turning round (ridden past it,
into a wall), further it is a corner passed (on floors over each other the path's two dimensions cannot tell ahead from
behind: Orgrimmar's tower and streets). --cut has the player ride at the
path's point after the one the line leads on from, cutting its corners off the corridor; the route drawn (the pins
capability's last) is measured against the way too: how far behind the player its furthest-back point is, how far from
the player it begins, and whether its points past its head (the needle's corners) are the way's own. Printed: each swing (the corner's bearing turning more than SWING degrees within WINDOW seconds) with
the yards to the corner when it began, the corner's own bend on the path, and whether a straight line from the
player to the corner after it lies on the mesh (T.Raycast) - a corner the straight line would have avoided.
The player is not stopped by walls (the sim has none): frames off the mesh are counted.
"""
import argparse
import csv
import math
import os
from pathlib import Path
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)
import plan_replay  # noqa: E402

# name: (start c, x, y, z, aim c, x, y): walks only (no master known, no jump)
TRIPS = {
    # the auction house's floor to the flight master's tower foot, through Orgrimmar's streets
    "streets": (1, 1670.70, -4436.90, 18.5, 1, 1676.0, -4316.0),
    # by the flight master, out by the gate, onto Durotar's coast
    "gate": plan_replay.ORGRIMMAR + (1, 330.0, -4700.0),
    # Silithus to Cenarion Hold (test_walk's 14)
    "silithus": (1, -7740.01, 1495.98, None, 1, -6811.39, 836.74),
    # 70 yd north of Orgrimmar's flight master to it
    "tower": (1, 1747.59, -4315.71, 30.9, 1, 1677.59, -4315.71),
    # Silithus's south to Gadgetzan: a walk to Cenarion Hold's master and a flight on (the player's masters known; the
    # minimap's triangle, 2026-12-10)
    "gadgetzan": (1, -7619.8, 1392.2, None, 1, -7126.2, -3799.8, True),
    # the player's live trip of 2026-12-10 (detour shots 1 to 3): from Silithus's west to Gadgetzan, a walk to Cenarion
    # Hold's master first
    "silithus-live": (1, -7325.9, 964.4, None, 1, -7126.2, -3799.8, True),
    # Razor Hill along Durotar's coast to Sen'jin
    "coast": (1, 300.0, -4700.0, None, 1, -800.0, -4900.0),
    # the Crossroads down the Barrens' road to Camp Taurajo: a long ride over many ADTs
    "barrens": (1, -450.0, -2650.0, None, 1, -2350.0, -1950.0),
}
SWING, WINDOW = 30.0, 0.5  # degrees within seconds: what the report calls a swing (a report's threshold, not the arrow's)

FOLLOW = (Path(__file__).resolve().parents[1] / "crates/wowsim-core/tests/addons/arrow/follow.lua").read_text(encoding="utf8")

planned_in_fight = False  # the last run's first way was planned in a fight
ended = None  # the last run with a track: where it ended, the arrow's corners and yards there, and a fresh walk's
COLUMNS = ["t", "north", "west", "facing", "tx", "ty", "dist", "raw", "shown", "mode", "kind", "socket", "poly", "why",
           "left", "first", "plans", "k", "replan", "blocked", "back", "behind", "fight", "drawnBehind", "drawnFirst",
           "stale", "on", "challenges", "swaps", "arrowMs", "jobsMs"]


def run(name, speed, turn, fps, seconds, walk=None, busy=False, fight=None, cut=False, track=None, stand=5.0):
    lua = plan_replay.runtime(fps, walk)
    g = lua.globals()
    lua.execute(FOLLOW, g.debugprofilestop)
    c, x, y, z, tc, tx, ty = TRIPS[name][:7]
    r = plan_replay.request((c, x, y, z, tc, tx, ty))
    known = plan_replay.KNOWN if TRIPS[name][7:] else []
    req = lua.table_from({**r, "to": lua.table_from(r["to"]), "known": lua.table_from(known), "jumps": lua.table_from([])})
    rows = g.follow(req, speed, math.radians(turn), seconds, busy, fight, cut,
                    lua.table_from([lua.table_from(q) for q in track]) if track else None, stand)
    global ended
    e = g.ENDED
    ended = e and {"x": e.x, "y": e.y, "yards": e.yards, "freshYards": e.freshYards,
                   "corners": [tuple(c.values()) for c in e.corners.values()],
                   "fresh": [tuple(c.values()) for c in e.fresh.values()]}
    global planned_in_fight
    planned_in_fight = bool(g.PLANNED_IN_FIGHT)
    if os.environ.get("FOLLOW_PATH"):
        C = g.CORRIDOR
        fixed = {k: item for item, k in C.at.items()}
        for i, q in g.PATH.items():
            item = fixed.get(i)
            it = C["items"][item] if item else None
            print("  path %d: %.3f, %.3f, %s%s%s" % (i, q.x, q.y, q.z, " drop" if q.drop else "",
                                                    ", item %s %s" % (item, it[1]) if it else ""))
    out = []
    for row in rows.values():
        vals = list(row.values())
        out.append({k: (None if v is False else (v.decode() if isinstance(v, bytes) else v)) for k, v in zip(COLUMNS, vals)})
    return out


def circle(speed, turn):
    """the follower's turning circle's radius (yards): speed (yards a second) over turn (degrees a second)"""
    return speed / math.radians(turn) if turn > 0 else 0.0


def wrap(a):
    return math.remainder(a, 2 * math.pi)


def report(name, rows, fps, circle):
    n = len(rows)
    rest = sum(1 for r in rows if r["shown"] is None)
    sock = sum(1 for r in rows if r["socket"])
    held = sum(1 for r in rows if r["kind"] == "held")
    offmesh = sum(1 for r in rows if r["poly"] is None)
    walled = rows[-1]["blocked"] if rows else 0
    replans = rows[-1]["plans"] if rows else 0
    print("%s: %d frames (%.1f s), needle hidden %d (socket %d), held %d, off the mesh %d, plans while following %d "
          "(challenges %d, ways swapped %d), steps into a wall %d, left %s" % (
              name, n, n / fps, rest, sock, held, offmesh, replans, rows[-1]["challenges"] if rows else 0,
              rows[-1]["swaps"] if rows else 0, walled, rows[-1]["left"] if rows else None))
    if rows:
        ams = sorted(r["arrowMs"] for r in rows)
        jms = sorted(r["arrowMs"] + r["jobsMs"] for r in rows)
        print("  CPU a frame: the arrow's frame mean %.3f, 99%% %.3f, max %.3f ms; with its jobs mean %.3f, 99%% %.3f, "
              "max %.3f ms" % (sum(ams) / n, ams[int(n * 0.99)], ams[-1], sum(jms) / n, jms[int(n * 0.99)], jms[-1]))
    back = [r for r in rows if r["back"]]
    passed = [r for r in back if r["behind"] > circle or r["kind"] == "held"]
    print("  needle back (behind along the way, over 90 deg from the way ahead): %d frames, %d of them past the turning "
          "circle (%.1f yd)%s (on the corridor's own cells %d, beside or off it %d); its point behind the player along "
          "the way: %d frames, at most %.1f yd; in a fight %d frames" % (
              len(back), len(passed), circle, " (first at t %.2f, %s)" % (passed[0]["t"], passed[0]["kind"]) if passed else "",
              sum(1 for r in back if r["on"]), sum(1 for r in back if not r["on"]),
              sum(1 for r in rows if r["behind"]), max([r["behind"] or 0 for r in rows] + [0]),
              sum(1 for r in rows if r["fight"])))
    drawn = [r for r in rows if r["drawnBehind"] is not None]
    print("  route drawn: %d frames; behind the player along the way %d frames (> 1 yd; %d past the turning circle), "
          "at most %.1f yd; begins away from the player %d frames, at most %.1f yd; not the way's own from its head on %d "
          "frames" % (len(drawn), sum(1 for r in drawn if r["drawnBehind"] > 1),
                      sum(1 for r in drawn if r["drawnBehind"] > circle),
                      max([r["drawnBehind"] for r in drawn] + [0]),
                      sum(1 for r in drawn if r["drawnFirst"] > 0), max([r["drawnFirst"] for r in drawn] + [0]),
                      sum(1 for r in drawn if r["stale"])))
    # demanded turn: the shown bearing against the facing
    dem = [abs(math.degrees(wrap(r["shown"] - r["facing"]))) for r in rows if r["shown"] is not None]
    if dem:
        dem_sorted = sorted(dem)
        print("  needle off the facing: median %.1f, 95%% %.1f, max %.1f deg; frames over 45: %d" % (
            dem_sorted[len(dem) // 2], dem_sorted[int(len(dem) * 0.95)], dem_sorted[-1], sum(1 for d in dem if d > 45)))
    # swings: the raw bearing's change over WINDOW
    w = max(1, int(WINDOW * fps))
    i, swings = 0, []
    while i + w < n:
        a, b = rows[i], rows[i + w]
        if a["raw"] is not None and b["raw"] is not None:
            turned = abs(math.degrees(wrap(b["raw"] - a["raw"])))
            if turned > SWING:
                # the swing's frames: from i, to where it stops turning
                j = i + w
                swings.append((i, j, turned))
                i = j
                continue
        i += 1
    print("  swings (> %g deg in %g s): %d" % (SWING, WINDOW, len(swings)))
    for i, j, turned in swings:
        a, b = rows[i], rows[j]
        print("    t %.2f-%.2f: %.0f deg, corner %.1f yd away (%s) -> %.1f yd, corners %s -> %s, at %.1f, %.1f" % (
            a["t"], b["t"], turned, a["dist"] or -1, a["kind"], b["dist"] or -1,
            "(%.1f,%.1f)" % (a["tx"], a["ty"]) if a["tx"] else "-", "(%.1f,%.1f)" % (b["tx"], b["ty"]) if b["tx"] else "-",
            a["north"], a["west"]))
    return swings


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("trips", nargs="*")
    ap.add_argument("--speed", type=float, default=7.0)
    ap.add_argument("--turn", type=float, default=180.0)
    ap.add_argument("--fps", type=float, default=60.0)
    ap.add_argument("--seconds", type=float, default=400.0)
    ap.add_argument("--csv")
    ap.add_argument("--busy", action="store_true", help="a Compendium's kind of job beside it: every frame's slice, "
                    "reading other ground (pushing the arrow's out)")
    ap.add_argument("--fight", type=float, help="seconds in a fight, then as many out, in turn")
    ap.add_argument("--cut", action="store_true", help="the player rides at the path's point after the one the needle "
                    "leads on from, cutting its corners (as the needle says the frame after a wall held them)")
    ap.add_argument("--walk", help="another version's Walk.lua (it must define T.Sight, the walls' test)")
    a = ap.parse_args()
    for name in a.trips or list(TRIPS):
        rows = run(name, a.speed, a.turn, a.fps, a.seconds, a.walk, a.busy, a.fight, a.cut)
        report(name, rows, a.fps, circle(a.speed, a.turn))
        if a.csv:
            path = a.csv.replace(".csv", "-%s.csv" % name)
            with open(path, "w", newline="") as f:
                wr = csv.DictWriter(f, COLUMNS)
                wr.writeheader()
                wr.writerows(rows)
    return 0


if __name__ == "__main__":
    sys.exit(main())
