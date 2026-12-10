"""Weighted median tests for addon/WowCompanion_Market/Stats.lua: python tools/guard.py tools/test_stats.py (needs lupa)."""
import os
import pathlib
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

lua = luagame.runtime()
lua.execute("WC = {}")
lua.execute((pathlib.Path(__file__).parent.parent / "addon/WowCompanion_Market/Stats.lua").read_text())
S = lua.globals().WC.Stats


def t(d):
    return lua.table_from(d)


# the lower middle of weighted values
assert S.Middle(t({3: 1, 1: 1, 2: 1}), 3) == 2
assert S.Middle(t({1: 1, 2: 1}), 2) == 1
assert S.Middle(t({5: 0, 9: 4}), 4) == 9
assert S.Middle(t({5: 0, 9: 0}), 0) == 5
assert S.Middle(t({}), 0) is None
print("stats: ok")
