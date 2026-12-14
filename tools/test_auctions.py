"""auctions.py's rules for what left early and what the house's rules prove of it, on
made-up snapshots:
    python -I tools/guard.py tools/test_auctions.py"""
import os
import random
import shutil
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402

BANDS = list(auctions.LEAST)


def row(i, item=1, bonuses="", units=1, each=100, band="LONG"):
    return (i, item, bonuses, units, each, band)


def check():
    # gone while its band outlasts the span: early; else late; still there: nothing
    a = [row(1, band="LONG"), row(2, band="MEDIUM"), row(3, band="SHORT"), row(4, band="VERY_LONG"), row(5)]
    b = [row(5)]
    got = {r[0]: k for k, _, _, _, r in auctions.derive(a, b, 3600, set())}
    assert got == {1: "early", 2: "late", 3: "late", 4: "early"}, got
    # a span of exactly a band's least time left proves nothing for it
    assert auctions.derive([row(1, band="LONG")], [], 7200, set())[0][0] == "late"
    assert auctions.derive([row(1, band="LONG")], [], 7199, set())[0][0] == "early"
    # an unknown span proves nothing
    assert all(k == "late" for k, *_ in auctions.derive(a, b, None, set()) if k != "filled")
    # relisted: a new auction of the same item, version, size and price, each matched once
    a = [row(1, units=5, each=10), row(2, units=5, each=10), row(3, units=5, each=11)]
    b = [row(9, units=5, each=10)]
    rel = sorted(r[0] for _, relisted, _, _, r in auctions.derive(a, b, 60, set()) if relisted)
    assert rel == [1], rel
    # another version or size is not a relist
    b = [row(9, bonuses="12728", units=5, each=10), row(10, units=4, each=10)]
    assert not any(relisted for _, relisted, *_ in auctions.derive(a, b, 60, set()))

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
        # some that stayed lost units (filled)
        keep = [r[:3] + (rnd.randint(1, r[3]),) + r[4:] for r in keep]
        commodities = {1, 2}
        out = auctions.derive(a, keep + new, span, commodities)
        gone = {r[0] for r in a} - {r[0] for r in keep}
        assert sorted(r[0] for k, _, _, _, r in out if k != "filled") == sorted(gone)
        stayed = {r[0]: r[3] for r in keep}
        filled = sorted((r[0], r[3]) for k, _, _, _, r in out if k == "filled")
        assert filled == sorted((r[0], r[3] - stayed[r[0]]) for r in a if r[0] in stayed and stayed[r[0]] < r[3])
        for kind, relisted, low, commodity, r in out:
            if kind != "filled":
                assert kind == ("early" if span is not None and auctions.LEAST[r[5]] > span else "late")
            assert commodity == (r[1] in commodities)
            assert low == min((s[4] for s in a if s[1] == r[1] and s[0] in stayed), default=None)
            got = auctions.side(kind, low, r)
            # gone early: cheap at or under the cheapest that stayed, dear above it, alone without
            if kind == "early":
                assert got == ("alone" if low is None else "cheap" if r[4] <= low else "dear")
            else:
                assert got == ("filled" if kind == "filled" else None)
        assert sum(relisted for _, relisted, *_ in out) <= len(new)
    check_demand()
    print("auctions: all checks pass")


def check_fetch():
    from unittest.mock import patch
    now = 1800000000
    a, b = row(1, units=5), row(1, units=3)
    assert auctions.digest([a, row(2)], {1}) == auctions.digest([row(2), a], {1})
    for changed in (b, row(1, units=5, band="SHORT"), row(1, units=5, bonuses="12:34"),
                    row(1, units=5, each=99), row(1, item=2, units=5)):
        assert auctions.digest([a], {1}) != auctions.digest([changed], {1})
    with tempfile.TemporaryDirectory() as home, patch.object(auctions, "DIR", home), \
            patch.object(auctions.time, "time", return_value=now) as clock, \
            patch.object(auctions, "snapshot", side_effect=[([a], {1}), ([b], {1}), ([b], {1})]):
        for delta in (-3600, 0, 900):
            clock.return_value = now + delta
            auctions.fetch_house({}, 1)
        assert len(auctions.snaps(1)) == 2
        assert [(k, r[3]) for _, _, _, k, _, r, *_ in auctions.departures(1, 0)] == [("filled", 2)]
        clock.return_value = now + auctions.KEEP_DAYS * 86400
        auctions.prune()
        assert [t for t, _, _ in auctions.fetched(1)] == [now, now + 900]


def check_demand():
    """Recorded, read back and counted: the sides of one pair; a line from before the split
    (no cheapest, no commodity mark) and a pair spanning LONG's least time count nowhere."""
    home = tempfile.mkdtemp(prefix="wc-auctions-")
    auctions.DIR = home
    try:
        a = [row(1, item=7, units=5, each=100, band="VERY_LONG"),  # stays, 2 bought from it
             row(2, item=7, units=4, each=90, band="VERY_LONG"),  # under the cheapest stayed
             row(3, item=7, units=6, each=150, band="VERY_LONG"),  # above it: dear
             row(4, item=8, units=1, each=500, band="VERY_LONG"),  # an item, above: dear
             row(5, item=8, units=1, each=400, band="VERY_LONG"),  # stays
             row(6, item=9, units=2, each=10, band="VERY_LONG")]  # none stayed: alone
        b = [row(1, item=7, units=3, each=100, band="VERY_LONG"), row(5, item=8, units=1, each=400, band="VERY_LONG")]
        now = int(time.time())
        auctions.record(1, now - 3600, now - 60, 3600, auctions.derive(a, b, 3600, {7, 9}))
        auctions.record(1, now - 20000, now - 10000, 9000, auctions.derive(a, b, 9000, {7, 9}))
        with open(os.path.join(home, "left", "1", time.strftime("%Y-%m-%d", time.localtime(now - 60)) + ".tsv"),
                  "a", encoding="utf-8", newline="\n") as f:
            f.write("\t".join(str(x) for x in (now - 3600, now - 60, 3600, "early", 0, 11, 7, "", 3, 80, "VERY_LONG")) + "\n")
        got, covered = auctions.demand(1, 24, now)
        assert got[7] == {"filled": 2, "cheap": 4, "dear": 6, "alone": 0, "clearing_copper": 100, "bc_mean_copper": 93, "bc_median_copper": 90}, got[7]
        assert (got[8]["dear"], got[8]["bc_mean_copper"], got[9]["alone"]) == (1, None, 2), got
        assert got[8]["clearing_copper"] is None and got[9]["clearing_copper"] is None
        row7 = auctions.demand_row(got[7], covered)
        assert row7["filled_day"] == round(2 / covered * 24, 1) and row7["bc_median_copper"] == 90, row7
        assert abs(covered - (3600 - 60) / 3600) < 0.01, covered
    finally:
        shutil.rmtree(home, ignore_errors=True)


def check_clearing():
    """The sales export separates known purchases from possible cancellations."""
    from unittest.mock import patch
    import luagame

    now = 1800000000
    with tempfile.TemporaryDirectory() as home, patch.object(auctions, "DIR", home):
        def fill(at, units, price, span=3600):
            auctions.record(114, at - span, at, span, [("filled", False, price, True, row(1, 8170, units=units, each=price))])
        fill(now - 86401, 500, 1)
        fill(now - 10000, 200, 1405, 9000)
        fill(now - 4000, 1, 713)
        fill(now, 1, 713)
        fill(now + 1, 500, 1)
        auctions.record(114, now - 3600, now, 3600, [("early", False, 1000, True, row(2, 8170, units=500, each=1))])
        summary, n = auctions.demand_lua({"ruleset": 2}, now)
        lua = luagame.runtime()
        lua.execute(summary)
        data = lua.globals().WowCompanionMarketDemand
        assert n == 1 and data.at == now and data.Alliance[8170] is None
        cell = data.Horde[8170]
        assert cell.clearing == (200 * 1405 + 2 * 713) / 202
        assert cell.units == 502 and cell.median == 1


def check_prune():
    """A snapshot past keeping that another process has open (Windows refuses its removal) is
    left, never fatal to the tick, and removed by the next prune once it is closed
    (crash.log 2026-12-04: the tick died in prune on WinError 32)."""
    home = tempfile.mkdtemp(prefix="wc-auctions-")
    auctions.DIR = home
    try:
        d = os.path.join(home, "snap", "1")
        os.makedirs(d)
        old = int(time.time()) - (auctions.KEEP_DAYS + 1) * 86400
        paths = [os.path.join(d, f"{old + i}.tsv.gz") for i in range(2)] + [os.path.join(d, f"{int(time.time())}.tsv.gz")]
        for path in paths:
            with open(path, "wb") as f:
                f.write(b"x")
        reader = open(paths[0], "rb")
        try:
            held = auctions.prune()
        finally:
            reader.close()
        assert os.path.exists(paths[2]), "the newest snapshot pruned"
        assert not os.path.exists(paths[1]), "an expired snapshot nobody holds kept"
        if os.name == "nt":
            assert held == 1 and os.path.exists(paths[0]), (held, os.path.exists(paths[0]))
        assert auctions.prune() == 0 and not os.path.exists(paths[0]), "the held snapshot never removed"
    finally:
        shutil.rmtree(home, ignore_errors=True)


def check_catalogue_seed():
    """Catalogue seed binds its reducer contract digest and warms Market.Evidence cache identically."""
    import base64
    import zlib
    from pathlib import Path
    import auction_catalogue
    import luagame

    addon = Path(__file__).resolve().parents[1] / "addon"
    api = """WowCompanionMarketAPI = { houses = { Horde = {
        scan = { house = 'Horde', taken = 100000, items = { [4234] = '5,1000,3;2,1200,3' } },
        history = { times = { 10000, 100000 }, items = { [4234] = '10000,200,0,5,5,;100000,200,2,5,5,200:2' } }
    } } }"""
    out = auction_catalogue.catalogue(api, None, addon)
    assert "format=" in out and "version=1" not in out

    L = luagame.runtime()
    L.execute("""
    local function noop() end
    WC = { House = { Cut = function() return 0.05 end, Pays = function(t) return math.floor(t * 0.95) end },
        Saved = noop, Press = function(_,f,...) return f(...) end, Pressing = function() return true end }
    function CreateFrame() return { RegisterEvent = noop, SetScript = noop } end
    WowCompanionMarketDB = {}
    Enum = { CompressionMethod = { Zlib = 1 } }
    """)
    L.globals().DECODE = lambda s, _m=None: zlib.decompress(base64.b64decode(s)).decode("ascii")
    L.execute("C_EncodingUtil = { DecodeBase64 = function(s) return s end, DecompressString = DECODE }")
    L.execute(api)
    L.execute(out)
    L.execute((addon / "WowCompanion_Market/Stats.lua").read_text(encoding="utf-8-sig"))
    L.execute((addon / "WowCompanion_Market/Market.lua").read_text(encoding="utf-8-sig"))
    L.execute("""
    local scan = WowCompanionMarketAPI.houses.Horde.scan
    local seed = assert(WC.Market.CatalogueSeed('Horde', scan), 'valid seed rejected')
    local rows = WC.Market.CatalogueBlock('Horde', seed.blocks[1])
    assert(#rows == 1 and rows[1].id == 4234 and rows[1].verified == true)
    local view = WC.Market.CatalogueView('Horde')
    local warmed = view.evidence[4234]
    assert(type(warmed) == 'table', 'evidence cache stayed cold')
    assert(WC.Market.Evidence('Horde', 4234) == warmed, 'Market.Evidence did not reuse warmed cache')
    view.evidence[4234] = nil
    local fresh = WC.Market.Evidence('Horde', 4234)
    for _, k in ipairs({'days', 'normal', 'sold', 'gone', 'perDay'}) do
        assert(warmed[k] == fresh[k], k .. ': ' .. tostring(warmed[k]) .. ' ~= ' .. tostring(fresh[k]))
    end
    seed.format = 'stale'
    assert(WC.Market.CatalogueSeed('Horde', scan) == nil, 'stale format accepted')
    """)


if __name__ == "__main__":
    check()
    check_fetch()
    check_clearing()
    check_prune()
    check_catalogue_seed()
    print("prune: ok")
