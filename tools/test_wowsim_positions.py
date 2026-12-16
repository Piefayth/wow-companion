"""The row selected during loading should stay under the cursor when results arrive."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import BookInputs


class LoadingList(BookInputs):
    def setUp(self):
        super().setUp()
        self.book()
        self.settled()
        self.lua('WC.Companion.Open("compendium", ' + self.place + ')')
        for _ in range(self.steps):
            self.tap("Down")
        self.assertTrue(self.lua("return loading()"))
        self.before = self.lua("return selection()")
        self.assertEqual(self.before[1], self.key)
        self.settled()
        self.after = self.lua("return selection()")
        self.assertEqual(self.after[:2], self.before[:2])


class Nearby(LoadingList):
    place, steps, key = 'P.list("nearby",nil,"Nearby")', 1, "object:180451"

    @unittest.expectedFailure
    def test_nearby_sort_moves_the_selected_row(self):
        self.assertEqual(self.after, self.before)


class Zone(LoadingList):
    place, steps, key = 'P.list("zone",1451,"Silithus")', 2, "npc:15178"

    @unittest.expectedFailure
    def test_zone_heading_moves_the_selected_row(self):
        self.assertEqual(self.after, self.before)


class Recording(LoadingList):
    place, steps, key = 'P.list("recording",nil,"Recording")', 2, "npc:15178:visit"

    @unittest.expectedFailure
    def test_recording_sort_moves_the_selected_row(self):
        self.assertEqual(self.after, self.before)


if __name__ == "__main__":
    unittest.main()
