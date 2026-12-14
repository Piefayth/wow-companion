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


def mock_sensors(soft_cal=None):
    sensors = SimpleNamespace(
        show=46.6,
        pooled={"A": (29.5, 0.6, 0.01, 10), "B": (9.8, 1.0, 0.04, 10),
                "rung_max": (2.4, 0.8, 0.05, 10), "rung_min": (-2.8, 0.9, 0.02, 10)},
        state_eps={(r, i): 0.001 for r in "AB" for i in (True, False)},
    )
    sensors.ring = lambda ring, npc: (29.5, 0.6, 0.01) if ring == "A" else (9.8, 1.0, 0.04)
    sensors.soft_cone = (lambda kind, arc: None if arc == 2 else soft_cal.get((kind, arc))) if soft_cal else (lambda k, a: None)
    return sensors


def soft_obs(t, facing, xy=(0.0, 0.0), soft="enemy", arc=1, reach=45.0):
    s = pf.Soft()
    s.scope, s.life, s.guid, s.npc, s.ui = 1, 1, "g", 7, 3
    s.t, s.soft, s.arc, s.reach, s.facing, s.xy = t, soft, arc, reach, facing, xy
    s.near, s.combat, s.target, s.threat, s.blur = None, 0, 0, -1, 0.0
    return s


class FusionTest(unittest.TestCase):
    def test_control_of_position_owner(self):
        stamp = "12/11/2026 08:00:00.000-6  "
        header = stamp+"COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1"
        a, b = "Creature-0-1-1-1-7-0001", "Vehicle-0-1-1-1-8-0001"
        for owner, flags, expected in ((a,"0x1101",0), (a,"0xa48",1), (b,"0xa48",0), (a,"nil",0)):
            row = stamp+f"SPELL_CAST_SUCCESS,{a},x,{flags},0,{b},x,0x1101,0,1,x,1,{owner}"+",0"*16
            self.assertEqual(len(list(pf.log_lines([header.encode(), row.encode()], {}, [0]))),expected)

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

    def test_mid_walk_path_exclusion_shrinks_open_plate_and_guards_flips(self):
        sensors = mock_sensors()
        # Open plate at near=0 (outside 29.5 yd ring A, inside 46.6 yd plate) across a walk east
        a = edge(0.0, 0, "in", xy=(0.0, 0.0))
        b = edge(4.0, 0, "out", prev=a, xy=(40.0, 0.0))
        walk_path = {1: [
            (1.0, 3, 10.0, 0.0, True),
            (2.0, 3, 20.0, 0.0, True),
            (3.0, 3, 30.0, 0.0, False),
        ]}
        expanded = pf.expand_visit_with_path([a, b], walk_path, min_sep=4.0, path_sigma=2.0)
        self.assertEqual([e.edge for e in expanded], ["in", "hold", "hold", "hold", "out"])
        self.assertEqual(expanded[1].pos_sigma, 0.0)
        self.assertEqual(expanded[3].pos_sigma, 2.0)
        pf.set_blur([a, b], 2.0, 0.0)
        _, _, p_base = pf.visit_posterior([a, b], sensors, {}, 2.0)
        pf.set_blur(expanded, 2.0, 0.0)
        _, _, p_exp = pf.visit_posterior(expanded, sensors, {}, 2.0)
        self.assertLess(pf.hpd_area(p_exp, 2.0, 0.9), pf.hpd_area(p_base, 2.0, 0.9))

        # Guard: if near flipped between a and b, do NOT insert mid-walk path points
        b_flip = edge(4.0, 9, "near", prev=a, xy=(40.0, 0.0))
        self.assertEqual(len(pf.expand_visit_with_path([a, b_flip], walk_path, min_sep=4.0)), 2)

        # Native mid-walk snapshot edges ('hold'/'stay') also shrink posterior directly
        h1 = edge(2.0, 0, "hold", prev=a, xy=(20.0, 0.0))
        b2 = edge(4.0, 0, "stay", prev=h1, xy=(40.0, 0.0))
        pf.set_blur([a, h1, b2], 2.0, 0.0)
        _, _, p_hold = pf.visit_posterior([a, h1, b2], sensors, {}, 2.0)
        self.assertLess(pf.hpd_area(p_hold, 2.0, 0.9), pf.hpd_area(p_base, 2.0, 0.9))

    def test_death_time_pairing_recovers_unique_lives_and_rejects_ambiguous(self):
        lg1 = "Creature-0-1-1-1-7-0001"
        lg2 = "Creature-0-1-1-1-7-0002"
        lg3 = "Creature-0-1-1-1-7-0003"
        tracks = {
            lg1: [(95.0, 3, 10.0, 10.0, True, 1, "SWING_DAMAGE", "dst")],
            lg2: [(195.0, 3, 20.0, 20.0, True, 1, "SWING_DAMAGE", "dst")],
            lg3: [(195.5, 3, 22.0, 22.0, True, 1, "SWING_DAMAGE", "dst")],
        }
        deaths = {lg1: [100.2], lg2: [200.1], lg3: [200.3]}
        e1 = edge(98.0, 9, "in", xy=(10.0, 10.0))
        e1.guid = "H-1"
        e1d = edge(100.0, 9, "out", prev=e1, xy=(10.0, 10.0))
        e1d.guid, e1d.dead = "H-1", 1
        e2 = edge(198.0, 9, "in", xy=(20.0, 20.0))
        e2.guid = "H-2"
        lives = {"H-1": [e1, e1d], "H-2": [e2]}
        kills = [
            (1, 100.0, 7, 3, 10.0, 10.0),  # uniquely matches lg1 -> H-1
            (1, 200.0, 7, 3, 20.0, 20.0),  # ambiguous between lg2 and lg3 -> rejected
        ]
        pairs = pf.death_pairs(kills, deaths, tracks, lives, tol=2.0)
        self.assertEqual(pairs, {"H-1": lg1})
        earlier = edge(10, 9)
        earlier.scope = 0
        lives["H-1"].insert(0, earlier)
        self.assertEqual(pf.death_pairs(kills, deaths, tracks, lives, tol=2.0), pairs)
        late = edge(100.5, 9)
        late.scope, late.guid, late.dead = 1, "future", 1
        lives["future"] = [late]
        tr, dth = pf.cut_tracks(tracks, deaths, 100.4)
        self.assertEqual(pf.death_pairs(kills[:1], dth, tr, pf.cut_lives(lives,100.4), tol=2.0), pairs)

    def test_soft_cone_optional_and_tightens_ring_into_wedge(self):
        sensors_no_soft = mock_sensors()
        a = edge(0.0, 0, "in", xy=(0.0, 0.0))
        b = edge(0.2, 9, "near", prev=a, xy=(0.0, 0.0))
        b.flips = pf.flips(b, {})
        pf.set_blur([a, b], 0.2, 0.0)
        # Baseline with soft absent works cleanly
        X0, Y0, p_base = pf.visit_posterior([a, b], sensors_no_soft, {}, 1.0, soft=None)
        area_base = pf.hpd_area(p_base, 1.0, 0.9)

        # Calibrated soft cone: facing north (facing=0 -> dx=0, dy=-29.5)
        sensors_soft = mock_sensors({("enemy", 1): (25.0, 0.08, 50)})
        s_north = soft_obs(0.2, facing=0.0, xy=(0.0, 0.0), soft="enemy", arc=1)
        X1, Y1, p_soft = pf.visit_posterior([a, b], sensors_soft, {}, 1.0, soft=[s_north])
        area_soft = pf.hpd_area(p_soft, 1.0, 0.9)
        self.assertLess(area_soft, area_base * 0.5)
        mx, my = pf.map_point(X1, Y1, p_soft)
        # Facing 0 is north (negative south/Y, near zero east/X) on the 29.5 yd ring
        self.assertAlmostEqual(mx, 0.0, delta=3.0)
        self.assertAlmostEqual(my, -29.5, delta=3.0)

        # Arc 2 ("anywhere in targeting area") is ignored
        s_arc2 = soft_obs(0.2, facing=0.0, xy=(0.0, 0.0), soft="enemy", arc=2)
        _, _, p_arc2 = pf.visit_posterior([a, b], sensors_soft, {}, 1.0, soft=[s_arc2])
        self.assertAlmostEqual(pf.hpd_area(p_arc2, 1.0, 0.9), area_base, delta=1.0)


if __name__ == "__main__":
    unittest.main()
