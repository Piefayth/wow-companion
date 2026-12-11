"""Offline regressions for the Harvest-and-log fusion (tools/places_fusion.py)."""
import math
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent))
import places_fusion as pf


def edge(t, near, edge="near", prev=None, xy=(0.0, 0.0), rng=None, speed=0.0):
    e = pf.Edge()
    e.scope, e.life, e.guid, e.npc, e.ui = 1, 1, "g", 7, 3
    e.t, e.edge, e.near, e.prev, e.xy, e.range = t, edge, near, prev, xy, rng
    e.dead = e.loading = e.tap = e.combat = 0
    e.threat, e.mine, e.speed, e.runspeed, e.reach, e.rungs = -1, 0, speed, 8.0, 45.0, 1
    e.flips, e.blur = [], 0
    return e


class FusionTest(unittest.TestCase):
    def test_flips_name_the_ring_and_rung_that_changed(self):
        a = edge(0, 9, "in", rng={5: 1, 6: 1})
        b = edge(1, 0, prev=a, rng={5: 0, 6: 1})
        self.assertEqual(pf.flips(b, {1: {5: (0, 30), 6: (0, 40)}}), [("A", False), ("rung", 5, 0, 0, 30)])
        c = edge(2, 15, prev=b)
        self.assertEqual(pf.flips(c, {}), [("A", True), ("B", True)])
        self.assertEqual(pf.flips(edge(3, 0, "in"), {}), [])

    def test_inclusion_shares_the_marginal_tie(self):
        w = pf.inclusion({(0, 0): 3, (1, 0): 1, (2, 0): 1, (3, 0): 1, (4, 0): 0}, 2)
        self.assertEqual(w[(0, 0)], 1.0)
        self.assertAlmostEqual(sum(w.values()), 2.0)
        self.assertAlmostEqual(w[(1, 0)], 1/3)
        self.assertNotIn((4, 0), w)

    def test_radial_kernel_keeps_mass_and_stillness(self):
        k = pf.radial_kernel([0, 0, 0, 8], 4)
        self.assertAlmostEqual(k.sum(), 1.0)
        c = k.shape[0] // 2
        self.assertAlmostEqual(k[c, c], 0.75)

    def test_a_ring_flip_places_the_creature_on_its_circle(self):
        import numpy as np
        sensors = SimpleNamespace(show=46.6, pooled={"A": (29.5, 0.6, 0.01, 10), "rung_max": (2.4, 0.8, 0.05, 10),
                                                     "rung_min": (-2.8, 0.9, 0.02, 10)},
                                  state_eps={(r, i): 0.001 for r in "AB" for i in (True, False)})
        sensors.ring = lambda ring, npc: (29.5, 0.6, 0.01) if ring == "A" else (9.8, 1.0, 0.04)
        a = edge(0, 0, "in")
        b = edge(0.2, 9, prev=a)
        b.flips = pf.flips(b, {})
        X, Y = np.meshgrid(np.arange(-40, 41, 1.0), np.arange(-40, 41, 1.0), indexing="ij")
        ll = pf.reading_loglik(b, X, Y, sensors, {}, b.flips, 1.0)
        i, j = np.unravel_index(np.argmax(ll), ll.shape)
        self.assertAlmostEqual(math.hypot(X[i, j], Y[i, j]), 29.5, delta=1.0)

    def test_clock_interpolates_whole_seconds_between_anchors(self):
        c = pf.Clock()
        at = pf.pt.BOOT + 100
        origin = pf.pt.CALIBRATION[1][0]
        c.anchor(1, at, (at - origin + 5) * 1000)
        c.anchor(1, at + 10, (at + 10 - origin + 7) * 1000)
        c.finish()
        self.assertAlmostEqual(c(1, at + 5, None), at + 5 + 6, places=6)
        self.assertAlmostEqual(c(1, at, 1000), origin + 1, places=6)

    def test_walking_allowance_uses_the_expected_speed_when_still(self):
        v = [edge(0, 0, "in", speed=0.0), edge(4, 9, speed=0.0)]
        pf.set_blur(v, 4, 0.75)
        self.assertAlmostEqual(v[0].blur, 3.0)
        self.assertEqual(v[1].blur, 0)
        v = [edge(0, 0, "in", speed=2.5), edge(2, 9, speed=0.0)]
        pf.set_blur(v, 2, 0.75)
        self.assertAlmostEqual(v[0].blur, 5.0)

    def test_fused_log_lives_use_their_calm_lines_and_skip_placed_twins(self):
        import numpy as np
        one = np.ones((1, 1))
        g = "Creature-0-1-2-3-{}-0000{}"
        tracks = {
            g.format(7, 1): [(0, 3, 1.0, 1.0, False, 1, "", ""), (1, 3, 9.0, 9.0, True, 1, "", "")],  # home at (0, 0)
            g.format(7, 2): [(0, 3, 13.0, 1.0, True, 1, "", "")],                                      # a start at (3, 0)
            g.format(7, 3): [(0, 3, 21.0, 1.0, False, 1, "", "")],                                     # Harvest placed it
        }
        vis = [dict(life="h", npc=7, ui=3, cells={(9, 9): 1.0})]
        home, starts = pf.fused_evidence({(7, 3)}, vis, [], tracks, {"h": g.format(7, 3)}, 4)
        calm, start = pf.fused_map(home[7, 3], starts[7, 3], one, one)
        self.assertEqual(calm, {(0, 0): 1.0, (3, 0): 1.0, (9, 9): 1.0})
        self.assertEqual(start, calm)

    def test_revisits_pair_only_visits_on_one_map(self):
        v = lambda t, ui, x, r90=1.0: dict(life="h", ui=ui, t_ref=t, map_east=x, map_south=0.0, r90=r90)
        out = pf.revisits([v(0, 1, 0.0), v(5, 1, 3.0), v(9, 2, 900.0), v(12, 1, 50.0, r90=9.0)], 4)
        self.assertEqual(out, [(5, 3.0, 1.0)])


if __name__ == "__main__":
    unittest.main()
