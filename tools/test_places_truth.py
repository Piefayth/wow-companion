"""Offline regressions for the combat-log Places score."""
import csv
import io
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent))
import places_truth as pt
from places_holdout import split


class TruthTest(unittest.TestCase):
    def test_block_owner_clock_and_third_party_combat(self):
        header = "COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1"
        unit = "Creature-0-1-1-1-7-1"
        other = "Player-1-1"
        def line(ev, source, dest):
            return f'{ev},{source},"Other, Player",0x0,0,{dest},"Name",0x0,0'
        cast = line("SPELL_CAST_SUCCESS", unit, unit) + ",1,Spell,4"
        block = ",".join([unit] + ["0"]*13 + ["12", "31", "3", "0", "0"])
        miss = line("SWING_MISSED", other, unit) + ",MISS"
        def raw(event, ms):
            return f"12/9/2026 12:00:00.{ms:03d}-6  {event}\n".encode()
        data = [raw(header, 0), raw(cast + "," + block, 1), raw(miss, 1),
                raw(cast + "," + block, 2), raw(header, 2), raw(cast + "," + block, 2)]
        rows = list(pt.positions(data, {3: pt.Frame(1, 100, 90, 200, 100)}))
        self.assertEqual(rows[0][:7], (7, 3, 1796839200.001, 12, 31, 59, 88))
        self.assertEqual([r[7:] for r in rows],
                         [(1, 1, 0, 1, 1, rows[0][2]), (0, 1, 0, 1, 0, rows[0][2]),
                          (0, 0, 1, 1, 0, None)])
        died = line("UNIT_DIED", "0000000000000000", unit)
        fight = [cast + "," + block, miss, cast + "," + block, died]
        data = [raw(header, 0)] + [raw(ev, ms) for ms in (1, 2) for ev in fight]
        self.assertEqual([r[11] for r in pt.positions(data, {})], [1, 0, 1, 0])
        fall = line("ENVIRONMENTAL_DAMAGE", "0000000000000000", unit) + "," + block + ",FALLING"
        [row] = pt.positions([raw(header, 0), raw(fall, 3)], {})
        self.assertEqual(row[3:], (12, 31, None, None, 0, 0, 1, 1, 0, None))
        self.assertEqual(list(pt.prefix(io.BytesIO(b"one\ntwo\n"), 6)), [b"one\n"])

    def test_exposure_does_not_bridge_interruptions(self):
        e = pt.Exposure()
        def row(edge, ms, **fields):
            rec = dict(kind="edge", life=1, npc=7, map=3, dead=False, loading=False, edge=edge, ms=ms)
            rec.update(fields)
            e.record(SimpleNamespace(**rec), pt.BOOT+1, None, 45, 1, None)
        row("in", 0)
        row("near", 100)
        row("out", 200, loading=True)
        row("in", 300)
        row(None, 350, kind="layer")
        row("out", 400)
        e.finish()
        origin = pt.CALIBRATION[1][0]
        self.assertTrue(e.covered((7, 3), origin+.05))
        self.assertFalse(e.covered((7, 3), origin+.15))
        self.assertFalse(e.covered((7, 3), origin+.35))
        self.assertFalse(e.covered((7, 4), origin))

    def test_recall_area_and_assignment_use_different_evidence(self):
        pins = [(2, 2, 1), (0, 2, 0)]
        cells = set().union(*(pt.disc_cells(*s, 4) for s in pins))
        pts = Counter({(1, 2): 3, (0, 3): 1, (6, 2): 4, (12, 2): 2})
        scores = pt.summarize(pts, {(1, 0)}, pins, cells | {(1, 0)}, 4)
        self.assertEqual(scores, dict(lines=10, hits=7, recall=.7, occupied_cells=3,
                                     shown_cells=2, raster_hits=8, equal_coverage_cells=2, area_ratio=1))
        assigned = pt.assignments(pins, [(1, 2), (6, 2)])
        self.assertEqual(assigned, {0: (6, 2, 4), 1: (1, 2, 1)})
        self.assertEqual(len(pt.assignments(pins, [(1, 2)])), 1)
        self.assertIsNone(pt.summarize(pts, set(), [], set(), 4)["area_ratio"])

    def test_production_fold_preserves_scope_and_suppresses_instance_positions(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root/"UiMap.csv").write_text("ID,Type\n3,3\n")
            (root/"Map.csv").write_text("ID,InstanceType\n42,0\n")
            (root/"UiMapAssignment.csv").write_text(
                "UiMapID,MapID,UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_2,Region_3,Region_4,Region_5\n"
                "3,42,0,0,1,1,0,0,0,1000,1000,0\n")
            lua = pt.sim_places.luagame.runtime()
            pt.sim_places.load(lua)
            def line(dt, **r):
                return lua.globals().Harvest.Model.Line(lua.table_from(r), dt)
            def header(start, dt, instance):
                return line(0, **dict(pt.sim_places.HEADER, start=start, time=pt.BOOT+dt, instance=instance))
            def window(npc):
                return line(1, kind="dialog", src="npc", id=npc, map=3, x=500, y=250, window="gossip")
            (root/"0.txt").write_text(header("login", 0, "none") + "\n" + window(7))
            (root/"1.txt").write_text(header("chunk", 2, "party") + "\n" + window(8))
            (root/"2.txt").write_text(header("login", 4, "none") + "\n" + window(8))
            last = root/"1.txt"
            lua, c, _, zones = pt.replay(root, last)
            self.assertEqual(zones, {3})
            self.assertEqual(c.journal.liveScope, pt.BOOT)
            d = pt.display(lua, c, 7, 3)
            self.assertEqual(len(d.spots), 1)
            self.assertEqual(d.spots[0][:2], (500, 250))
            self.assertEqual(pt.display(lua, c, 8, 3).spots, [])

            truth = root/"positions.csv"
            with truth.open("w", newline="") as dest:
                w = csv.writer(dest)
                w.writerow(pt.POSITION_FIELDS)
                w.writerows([(7, 3, pt.BOOT, 750, 500, 500, 250, 0, 1, 1, 42),
                             (8, 3, pt.BOOT, 750, 500, 500, 250, 1, 0, 0, 42),
                             (8, 0, pt.BOOT, 2, 3, None, None, 1, 0, 0, 229)])
            pt.score_maps(SimpleNamespace(data=root, through_chunk=last, out=root, truth=truth))
            with (root/"distribution.csv").open() as src:
                all_rows = next(r for r in csv.DictReader(src) if r["tier"] == "full" and r["sample"] == "all")
            self.assertEqual([all_rows[k] for k in ("lines", "scored_lines", "hits", "empty_pairs", "pooled_recall")],
                             ["3", "2", "1", "1", "0.5"])

            # The final chunk header is admissible but its dialog is exactly at the cut.
            lua, c, _, _ = pt.replay(root, root/"2.txt", before=pt.BOOT+5)
            self.assertEqual(len(pt.display(lua, c, 7, 3).spots), 1)
            self.assertFalse(pt.display(lua, c, 8, 3).spots)

    def test_midnight_attack_cannot_change_the_training_map(self):
        cut = 200000
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"positions.csv"
            with path.open("w", newline="") as dest:
                w = csv.writer(dest)
                w.writerow(pt.POSITION_FIELDS)
                for t, x, fight in ((cut-1, 0, 0), (cut, 9, 1)):
                    w.writerow((7, 3, t, 0, 0, x, 0, fight, 0, 0, 1, fight, cut))
            train, test, _ = split(path, cut, 4)
            self.assertEqual(train[7, 3].calm, {(0, 0)})
            self.assertEqual(train[7, 3].all, {(0, 0)})
            self.assertEqual(train[7, 3].fights, 0)
            [samples] = test[7, 3].values()
            self.assertEqual([s.total() for s in samples], [1, 0, 1])


if __name__ == "__main__":
    unittest.main()
