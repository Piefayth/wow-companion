"""Offline regressions for the combat-log Places score."""
import io
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import places_truth as pt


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
        self.assertEqual([r[7:] for r in rows], [(1, 1), (0, 1), (0, 0)])
        self.assertEqual(list(pt.prefix(io.BytesIO(b"one\ntwo\n"), 6)), [b"one\n"])


if __name__ == "__main__":
    unittest.main()
