"""Blizzard's snapshots as market.py's scans, on made-up snapshots and a made-up game scan
in a home of their own (a temporary LOCALAPPDATA; the client is made up too):

    python -I tools/guard.py tools/test_scans.py

The shape and band numbers, the bands narrowed by the fetch's lag (market.py's band rule
then auctions.py's own), one count for a scan and a snapshot within a minute, what is
kept, and board, dips, history, sales and journal previews run on them."""
import contextlib
import io
import os
import random
import shutil
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

HOME = tempfile.mkdtemp(prefix="wc-scans-")
os.environ["LOCALAPPDATA"] = HOME
os.environ.pop("WC_MARKET_AS_OF", None)
os.environ.pop("WOW_COMPANION_SLOT", None)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402
import game  # noqa: E402
import market  # noqa: E402
import journal  # noqa: E402
import scans  # noqa: E402
import item_availability  # noqa: E402
import crafts  # noqa: E402

game.items_every = lambda: {}  # the made-up market's items are named by none: names are not under test here

BASE = os.path.join(HOME, "wow-companion")
H = 3600
T0 = 1796000000
HORDE = 114


def made_up_client(ruleset=2):
    os.makedirs(BASE, exist_ok=True)
    with open(os.path.join(BASE, "blizzard.toml"), "w", encoding="utf-8") as f:
        f.write(f'client_id = "made-up-id"\nclient_secret = "made-up-secret"\nregion = "us"\nruleset = "{ruleset}"\n')
    with open(os.path.join(BASE, "character.txt"), "w", encoding="utf-8") as f:
        f.write("faction: Horde\n")


def fresh():
    scans.scans.cache_clear()
    scans.archive.cache_clear()
    return market.scans()


def snapshots():
    """Hourly snapshots of the Horde house, fetched 15 minutes after each change: item 100
    a commodity with a stack of 10 always there and each hour's new stack (3 + k units,
    LONG) bought within the hour; at the last, a stack of 4 at 70 (a dip under 100); item
    200 gear in two versions. [(first, before, rows)]"""
    out = []
    for k in range(20):
        first = T0 + k * H
        rows = [(1, 100, "", 10, 100, "VERY_LONG"), (1000 + k, 100, "", 3 + k, 100, "LONG"),
                (5000, 200, "1:2", 1, 900, "VERY_LONG"), (5001 + k, 200, "", 1, 800, "LONG")]
        if k == 19:
            rows.append((9000, 100, "", 4, 70, "LONG"))
        out.append((first, first - 900 if k else 0, rows))
    return out


GAME_SCAN = """WowCompanionMarketDB = {
["scans"] = {
{
["id"] = "Horde@%d",
["versions"] = 1,
["bands"] = {
1800,
7200,
43200,
[0] = 0,
},
["items"] = {
[100] = "10,1000,4;%d,%d,3",
},
["taken"] = %d,
},
},
}
"""


def check_shape():
    first, before, rows = snapshots()[1]
    sid, house, taken, bands, read = next(s for s in auctions.scans() if s[2] == first)
    assert (sid, house, taken) == (f"api:{HORDE}@{first}", "Horde", first), (sid, house, taken)
    # each band's least time left, less the 900 s the snapshot may be older than its fetch
    assert bands == {0: 0, 1: 900, 2: 6300, 3: 42300}, bands
    items, versions = read()
    assert sorted(items[100]) == [(4, 400.0, 3), (10, 1000.0, 4)], items[100]
    # gear: one entry per version; "" the version with no bonuses, as the game's scans
    assert versions == {(200, "1:2"): [(1, 900.0, 4)], (200, ""): [(1, 800.0, 3)]}, versions
    assert 100 not in {i for i, _ in versions}
    # the first snapshot of a house: its moment unbounded, so nothing proven from it
    assert next(s for s in auctions.scans() if s[2] == T0)[3] == {0: 0, 1: 0, 2: 0, 3: 0}
    # the scans' band numbers are the game's: 1 short .. 4 very long, least times 0..43200
    assert [auctions.LEAST[b] for b in sorted(auctions.BAND, key=auctions.BAND.get)] == [0, 1800, 7200, 43200]
    # until: a replay's moment; no snapshot after it
    assert {s[2] for s in auctions.scans(until=T0 + 5 * H)} == {T0 + k * H for k in range(6)}


def check_rule():
    """market.py's rule on the shifted bands is auctions.py's derive rule, for any lag and gap."""
    rnd = random.Random(int(sys.argv[1]) if len(sys.argv) > 1 else 7)
    for _ in range(3000):
        lag = rnd.choice([None, 0, 60, 900, 1800, 7000, 50000])
        a_first = T0
        b_first = a_first + rnd.choice([60, 1799, 1800, 3600, 6300, 7200, 9000, 42300, 43200, 90000])
        band = rnd.choice(list(auctions.BAND))
        bands = {auctions.BAND[b] - 1: max(0, least - lag) if lag is not None else 0
                 for b, least in auctions.LEAST.items()}
        scans_rule = bands.get(auctions.BAND[band] - 1, 0) > b_first - a_first
        span = b_first - (a_first - lag) if lag is not None else None
        derive_rule = auctions.derive([(1, 1, "", 1, 1, band)], [], span, {1})[0][0] == "early"
        assert scans_rule == derive_rule, (lag, b_first - a_first, band)


def check_once():
    # a game scan 30 s after a snapshot: counted once, the later kept; 2 minutes: both
    os.makedirs(os.path.join(BASE, "market"), exist_ok=True)
    near, far = T0 + 10 * H + 30, T0 + 12 * H + 120
    for t in (near, far):
        with open(os.path.join(BASE, "market", f"{t + 5}.lua"), "w", encoding="utf-8") as f:
            f.write(GAME_SCAN % (t, 13, 1300, t))
    got = fresh()
    assert f"Horde@{near}" in got and f"api:{HORDE}@{T0 + 10 * H}" not in got, sorted(got)
    assert f"Horde@{far}" in got and f"api:{HORDE}@{T0 + 12 * H}" in got
    # a game scan and a snapshot read as one series: rows and bands of the same shape
    g = got[f"Horde@{near}"]
    assert g["items"][100] == [(10, 1000.0, 4), (13, 1300.0, 3)] and g["bands"][2] == 7200


def check_kept():
    """Kept while within market.MED_H of the house's newest, never past KEEP_DAYS."""
    now = int(auctions.time.time())
    newest = now - 3 * 86400
    times = [newest, newest - market.MED_H * H, newest - market.MED_H * H - 1]
    for t in times:
        auctions.keep(117, t, t - 900, [(1, 100, "", 1, 1, "LONG")])
    # a house's newest itself goes at 30 days
    auctions.keep(111, now - 31 * 86400, 0, [(1, 100, "", 1, 1, "LONG")])
    auctions.prune()
    assert [t for t, _ in auctions.snaps(117)] == sorted(times[:2]), auctions.snaps(117)
    assert auctions.snaps(111) == []
    for house in ("117", "111"):
        shutil.rmtree(os.path.join(BASE, "api", "snap", house))


def quiet(fn, *args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fn(*args)
    return out.getvalue()


def check_tools():
    fresh()
    out = quiet(market.board, "Horde")
    path = out.split("one row each: ")[1].split("\n")[0]
    rows = {tuple(l.split("\t")[:2]): l.split("\t") for l in open(path, encoding="utf-8").read().splitlines()[1:]}
    cols = market.BOARD
    r = rows[("100", "")]
    assert r[cols.index("floor_copper")] == "70" and r[cols.index("median48_copper")] == "100", r
    # each hour 3 + k units bought from under a stack still listed at the same price
    assert float(r[cols.index("buyers_day")]) > market.RATE, r
    # Blizzard's departures are of the last 24 h, and these snapshots are older: empty
    assert len(r) == len(cols) and r[cols.index("filled_day"):] == [""] * 6, r
    assert ("200", "1:2") in rows and ("200", "") in rows, sorted(rows)
    out = quiet(market.dips, "Horde")
    assert "(100): floor 70c, median 1s" in out, out
    out = quiet(market.history, ["100"], "Horde")
    assert "buyers per pair:" in out and "floor 70c" in out, out
    out = quiet(market.sales, "Horde")
    assert out.startswith("Horde: scans 1.0 h apart"), out
    out = quiet(journal.show, "zz-test-scans")
    assert "Journal (" in out, out


MARKET_STANDIN = r"""
local any = setmetatable({}, { __index = function() return function() end end })
WC = { Saved = function() end, House = { Here = function() return "Horde" end, Cut = function() return 0.05 end },
	Say = function() end, Send = function() end, Stats = { Middle = function() return nil end } }
CreateFrame = function() return any end
C_AuctionHouse = any
C_Timer = { After = function() end }
Enum = { ItemClass = { Weapon = 2, Armor = 4 } }
C_Item = { GetItemInfoInstant = function(id) return id end }
UnitFactionGroup = function() return "Horde" end
WC.Provide = function() end
"""


def check_reads():
    """Every read the game lists says how many items it listed: Blizzard's hourly ones from the
    Lua the PC writes for the game (api_lua's `listed`), the game's own scans from the count its
    history keeps beside each time; a scan recorded before the history kept counts says none. Every
    hourly read the PC keeps is listed, whether or not its prices are still given to the game.
    Read through the real Market.lua (WC.Market.Reads), as the Counter tab's Scan panel reads it."""
    import luagame
    now = T0 + 19 * H + 600
    text = auctions.api_lua(auctions.settings(), now, {})
    lua = luagame.runtime(unpack_returned_tuples=False)
    lua.execute(MARKET_STANDIN)
    from wowsim.market import codec
    codec(lua)
    # the game's own history: two scans older than every snapshot, the first from before counts were kept
    lua.execute("WowCompanionMarketDB = { history = { Horde = { times = { %d, %d }, listed = { [%d] = 41 }, items = {} } } }"
                % (T0 - 9 * H, T0 - 8 * H, T0 - 8 * H))
    lua.execute(text)
    lua.execute(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "addon", "WowCompanion_Market", "Market.lua"),
                     encoding="utf-8").read())
    reads = lua.eval("""(function()
        local out = {}
        for _, r in ipairs(WC.Market.Reads("Horde")) do
            out[#out + 1] = r.taken .. ":" .. (r.hourly and "hourly" or "scan") .. ":" .. tostring(r.items)
        end
        return table.concat(out, " ")
    end)()""").split()
    hourly = [r for r in reads if ":hourly:" in r]
    # every hourly read after the first snapshot has a record, and each lists the made-up market's two items
    assert len(hourly) == 19, reads
    assert all(r.endswith(":2") for r in hourly), hourly
    assert reads[0].startswith("%d:hourly" % (T0 + 19 * H)), reads[0]
    assert reads[-2:] == ["%d:scan:41" % (T0 - 8 * H), "%d:scan:nil" % (T0 - 9 * H)], reads[-2:]
    # five days on, none of those snapshots' prices is given to the game any more (two days of
    # them are), yet every one is still a read it lists, with its size: the list leaves none out
    later = auctions.api_lua(auctions.settings(), now + 5 * 86400, {})
    assert "history = { times = {  }" in later, later[later.find("history = {"):][:80]
    kept = later[later.find("reads = {"):later.find("history = {")]
    assert kept.count("] = 2") == 19, kept
    # the counts are kept beside the records, one a record, none for a record no longer kept
    counts = auctions.hist_counts(HORDE)
    assert len(counts) == 19 and set(counts.values()) == {2}, counts


def check_packed():
    packed = auctions.pages([(100, "10,1000,4;13,1300,3"), (200, "1,800,3;1,900,4,1:2")])
    text = GAME_SCAN % (T0, 13, 1300, T0)
    data = packed.replace("pages=", '["pages"] = ').replace("directory=", '["directory"] = ')
    text = text.replace('[100] = "10,1000,4;13,1300,3",', data).replace(
        '["versions"]', '["house"] = "Horde", ["n"] = 4, ["versions"]')
    with open(os.path.join(BASE, "market", str(T0) + ".lua"), "w", encoding="utf-8") as f:
        f.write(text)
    reads = []
    original = Path.read_bytes
    with patch.object(Path, "read_bytes", lambda p: reads.append(p) or original(p)), \
            patch.object(scans, "decode", wraps=scans.decode) as decode:
        row = fresh()[f"Horde@{T0}"]
        assert not decode.called and not auctions.scans()
        assert row.get("items")[100] == [(10, 1000, 4), (13, 1300, 3)]
        assert row["versions"] == {(200, ""): [(1, 800, 3)], (200, "1:2"): [(1, 900, 4)]}
        evidence = []
        item_availability.auction_witnesses(lambda i, _, why, t: evidence.append((int(i), t, why)))
        assert {(i, t) for i, t, why in evidence if why == "Auction listing" and t == T0} == {(100, T0), (200, T0)}
        assert decode.call_count == 2
        assert sorted(reads) == sorted(Path(scans.MARKET).glob("*.lua"))
    auctions.hist_record(HORDE, T0 + H, [(1, 7, "", 5, 100, "LONG")], [], H, [])
    evidence = []
    item_availability.auction_witnesses(lambda i, _, why, t: evidence.append((int(i), t)))
    assert (7, T0) in evidence and (7, T0 + H) not in evidence


def check_rates():
    window = [dict(taken=T0 + i * H, bands={2: 7200}, items={7: [(1, p, 3) for p in prices]})
              for i, prices in enumerate(([50, 100], [100], []))]
    for series, expected in ((window, 24), (window[1:], None)):
        assert market.buyer_rate(market.buyer_pairs(series), 7) == expected
        assert journal.settle("buyers 7 > 18", T0 - 1, T0 + 2 * H, series, []) == (expected, True)


def check_replay():
    with patch.object(crafts.harvest, "read"), patch.object(crafts.harvest, "trainers"), \
            patch.object(crafts.recipes, "crafts", return_value={}), patch.object(crafts, "vendors"), \
            patch.object(auctions, "demand", return_value=({}, 0)) as demand:
        _, newest, _ = crafts.rows("Horde", T0 + H)
        assert newest["taken"] == T0 + H
        demand.assert_called_once_with(HORDE, crafts.HOURS, now=T0 + H)


def check_no_client():
    os.remove(os.path.join(BASE, "blizzard.toml"))
    assert auctions.scans() == [] and not any(k.startswith("api:") for k in fresh())


if __name__ == "__main__":
    try:
        made_up_client()
        for first, before, rows in snapshots():
            auctions.keep(HORDE, first, before, rows)
        check_shape()
        check_rule()
        check_kept()
        check_tools()
        check_reads()
        check_once()
        check_rates()
        check_replay()
        check_no_client()
        check_packed()
        print("scans: all checks pass")
    finally:
        shutil.rmtree(HOME, ignore_errors=True)
