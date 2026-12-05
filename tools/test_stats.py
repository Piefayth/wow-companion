"""The Prices tab's tests (addon/WowCompanion_Market/Stats.lua) against scipy-free
reference values: python tools/test_stats.py (needs lupa)."""
import math
import os
import pathlib
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

lua = luagame.runtime()
lua.execute("WC = {}")
lua.execute((pathlib.Path(__file__).parent.parent / "addon/WowCompanion_Market/Stats.lua").read_text())
S = lua.globals().WC.Stats


def near(a, b, tol, what):
    assert abs(a - b) <= tol, f"{what}: {a} != {b}"


def binom_tail(k, n, p):
    return sum(math.comb(n, i) * p**i * (1 - p) ** (n - i) for i in range(k, n + 1))


near(S.Upper(0), 0.5, 1e-7, "upper 0")
near(S.Upper(1.959964), 0.025, 1e-6, "upper 1.96")
near(S.Upper(-1.644854), 0.95, 1e-6, "upper -1.64")
for k, n, p in [(2, 3, 0.5), (0, 5, 0.3), (9, 9, 0.5), (30, 50, 0.4), (132, 200, 0.6), (1, 1, 0.99)]:
    near(S.BinomialTail(k, n, p), binom_tail(k, n, p), 1e-9, f"tail {k},{n},{p}")
# big n, no underflow
assert 0 < S.BinomialTail(700, 1000, 0.6) < 1e-9
# the player's example: one yesterday, two today, equal spans
near(S.Rate(2, 1, 1, 1), 0.5, 1e-12, "1 then 2")
assert S.Rate(40, 1, 5, 1) < 1e-6
assert S.Rate(0, 1, 5, 1) == 1


def t(d):
    return lua.table_from(d)


# Mann-Whitney: all now above all before, 5 and 5: exact p = 1/252
p = S.Shift(t({10: 1, 11: 1, 12: 1, 13: 1, 14: 1}), t({1: 1, 2: 1, 3: 1, 4: 1, 5: 1}))
assert 0.002 < p < 0.01, p
# the same values: nothing
assert S.Shift(t({5: 3}), t({5: 4})) >= 0.5
# one sale each: no evidence
assert S.Shift(t({100: 1}), t({1: 1})) > 0.15
# reversed asks the other way
assert S.Shift(t({1: 1, 2: 1, 3: 1, 4: 1, 5: 1}), t({10: 1, 11: 1, 12: 1, 13: 1, 14: 1})) > 0.99

# Benjamini-Hochberg
ps = [0.001, 0.008, 0.039, 0.041, 0.042, 0.06, 0.074, 0.205, 0.212, 0.216]
kept = S.Discoveries(lua.table_from([lua.table_from({"p": x}) for x in ps]), 10, 0.05)
assert len(kept) == 2, len(kept)
assert [e.p for e in kept.values()] == [0.001, 0.008]
# entries over q are never kept, whatever their order
shuffled = [0.9, 0.041, 0.001, 0.5, 0.008, 0.212, 0.039, 0.06, 0.205, 0.042, 0.074, 0.216]
kept = S.Discoveries(lua.table_from([lua.table_from({"p": x}) for x in shuffled]), 12, 0.05)
assert [e.p for e in kept.values()] == [0.001, 0.008]

# the lower middle of weighted values
assert S.Middle(t({3: 1, 1: 1, 2: 1}), 3) == 2
assert S.Middle(t({1: 1, 2: 1}), 2) == 1
assert S.Middle(t({5: 0, 9: 4}), 4) == 9
assert S.Middle(t({5: 0, 9: 0}), 0) == 5
assert S.Middle(t({}), 0) is None
print("stats: ok")
