"""The row selected during loading should stay under the cursor when results arrive."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import BookInputs


class LoadingLists(BookInputs):
    def check_loading_selection(self, place, steps, key):
        self.book()
        self.settled()
        self.lua('WC.Companion.Open("compendium", ' + place + ')')
        for _ in range(steps):
            self.tap("Down")
        self.assertTrue(self.lua("return loading()"))
        before = self.lua("return selection()")
        self.assertEqual(before[1], key)
        self.settled()
        after = self.lua("return selection()")
        self.assertEqual(after[:2], before[:2])
        self.assertEqual(after, before)

    @unittest.expectedFailure
    def test_nearby_sort_moves_the_selected_row(self):
        self.check_loading_selection('P.list("nearby",nil,"Nearby")', 1, "object:180451")

    @unittest.expectedFailure
    def test_zone_heading_moves_the_selected_row(self):
        self.check_loading_selection('P.list("zone",1451,"Silithus")', 2, "npc:15178")

    @unittest.expectedFailure
    def test_recording_sort_moves_the_selected_row(self):
        self.check_loading_selection('P.list("recording",nil,"Recording")', 2, "npc:15178:visit")


if __name__ == "__main__":
    unittest.main()
