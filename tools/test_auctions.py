"""auctions.py's rule for what left early, on made-up snapshots:
    python -I tools/test_auctions.py"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402

BANDS = list(auctions.LEAST)


def row(i, item=1, bonuses="", units=1, each=100, band="LONG"):
    return (i, item, bonuses, units, each, band)


def check():
    # gone while its band outlasts the span: early; else late; still there: nothing
    a = [row(1, band="LONG"), row(2, band="MEDIUM"), row(3, band="SHORT"), row(4, band="VERY_LONG"), row(5)]
    b = [row(5)]
    got = {r[0]: k for k, _, r in auctions.derive(a, b, 3600)}
    assert got == {1: "early", 2: "late", 3: "late", 4: "early"}, got
    # a span of exactly a band's least time left proves nothing for it
    assert auctions.derive([row(1, band="LONG")], [], 7200)[0][0] == "late"
    assert auctions.derive([row(1, band="LONG")], [], 7199)[0][0] == "early"
    # an unknown span proves nothing
    assert all(k == "late" for k, _, _ in auctions.derive(a, b, None))
    # relisted: a new auction of the same item, version, size and price, each matched once
    a = [row(1, units=5, each=10), row(2, units=5, each=10), row(3, units=5, each=11)]
    b = [row(9, units=5, each=10)]
    rel = sorted(r[0] for _, relisted, r in auctions.derive(a, b, 60) if relisted)
    assert rel == [1], rel
    # another version or size is not a relist
    b = [row(9, bonuses="12728", units=5, each=10), row(10, units=4, each=10)]
    assert not any(relisted for _, relisted, _ in auctions.derive(a, b, 60))

    # random snapshots: every auction of a missing from b is reported once, nothing else;
    # early exactly when its band's least time left exceeds the span
    rnd = random.Random(int(sys.argv[1]) if len(sys.argv) > 1 else 7)
    for _ in range(300):
        a = [row(i, rnd.randint(1, 4), rnd.choice(["", "1:2"]), rnd.randint(1, 3), rnd.randint(1, 3), rnd.choice(BANDS))
             for i in range(rnd.randint(0, 40))]
        keep = [r for r in a if rnd.random() < 0.5]
        new = [row(1000 + i, rnd.randint(1, 4), rnd.choice(["", "1:2"]), rnd.randint(1, 3), rnd.randint(1, 3), rnd.choice(BANDS))
               for i in range(rnd.randint(0, 10))]
        span = rnd.choice([None, 600, 3600, 7200, 50000])
        out = auctions.derive(a, keep + new, span)
        gone = {r[0] for r in a} - {r[0] for r in keep}
        assert sorted(r[0] for _, _, r in out) == sorted(gone)
        for kind, _, r in out:
            assert kind == ("early" if span is not None and auctions.LEAST[r[5]] > span else "late")
        assert sum(relisted for _, relisted, _ in out) <= len(new)
    print("auctions: all checks pass")


if __name__ == "__main__":
    check()
