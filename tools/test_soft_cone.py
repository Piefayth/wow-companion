"""tools/soft_cone.py's geometry: the angle between the player's facing (0 north, growing
counterclockwise) and the bearing to a spot on a map whose x grows east and y south.

    python -I tools/guard.py tools/test_soft_cone.py
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import soft_cone  # noqa: E402

CASES = [
    # facing, spot from the player (east, south yards), degrees off
    (0, (0, -10), 0),               # facing north, the spot north
    (math.pi / 2, (-10, 0), 0),     # facing west, the spot west
    (math.pi, (0, 10), 0),          # facing south, the spot south
    (0, (-10, -10), 45),            # facing north, the spot north-west: counterclockwise
    (0, (10, -10), -45),            # north-east: clockwise
    (3 * math.pi / 2, (0, -10), 90),  # facing east, the spot north
]
problems = []
for facing, (dx, dy), want in CASES:
    off, dist = soft_cone.bearing_off(facing, 0, 0, dx, dy)
    if abs(off - want) > 1e-6 or abs(dist - math.hypot(dx, dy)) > 1e-9:
        problems.append("facing %.2f spot %s: %.3f, want %s" % (facing, (dx, dy), off, want))
for p in problems:
    print(p)
print("soft cone: %d cases, %d problems" % (len(CASES), len(problems)))
sys.exit(1 if problems else 0)
