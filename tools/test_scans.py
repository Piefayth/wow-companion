"""Blizzard's snapshots and archived game scans read through scans.py, journal.py, and the
Rust `wow-companion market` CLI, on a made-up home (temporary LOCALAPPDATA):

    python -I tools/guard.py tools/test_scans.py"""
import base64
import contextlib
import gzip
import io
import os
import shutil
import sys
import tempfile
import zlib
from pathlib import Path
from unittest.mock import patch

HOME = tempfile.mkdtemp(prefix="wc-scans-")
os.environ["LOCALAPPDATA"] = HOME
os.environ.pop("WC_MARKET_AS_OF", None)
os.environ.pop("WOW_COMPANION_SLOT", None)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import journal  # noqa: E402
import scan_math  # noqa: E402
import scans  # noqa: E402

game.items_every = lambda: {}

BASE = os.path.join(HOME, "wow-companion")
H = 3600
T0 = 1796000000
HORDE = 114


def fetched_houses():
    """The houses a fetch records (src/auctions.rs writes api/houses.json from the client's ruleset)."""
    os.makedirs(os.path.join(BASE, "api"), exist_ok=True)
    with open(os.path.join(BASE, "api", "houses.json"), "w", encoding="utf-8") as f:
        f.write('{"Alliance":111,"Horde":114,"Neutral":117}')
    with open(os.path.join(BASE, "character.txt"), "w", encoding="utf-8") as f:
        f.write("faction: Horde\n")


def write_snap(house, first, before, rows):
    d = os.path.join(BASE, "api", "snap", str(house))
    os.makedirs(d, exist_ok=True)
    with gzip.open(os.path.join(d, f"{first}.tsv.gz"), "wt", encoding="utf-8", newline="\n") as f:
        f.write(f"before\t{before}\n")
        for r in rows:
            f.write("\t".join(map(str, r)) + "\n")


def fresh():
    scans.research_scans.cache_clear()
    return scans.research_scans()


def snapshots():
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
    sid, house, taken, bands, read = next(s for s in scans.api_scans() if s[2] == first)
    assert (sid, house, taken) == (f"api:{HORDE}@{first}", "Horde", first), (sid, house, taken)
    assert bands == {0: 0, 1: 900, 2: 6300, 3: 42300}, bands
    items, versions = read()
    assert sorted(items[100]) == [(4, 400.0, 3), (10, 1000.0, 4)], items[100]
    assert versions == {(200, "1:2"): [(1, 900.0, 4)], (200, ""): [(1, 800.0, 3)]}, versions
    assert 100 not in {i for i, _ in versions}
    assert next(s for s in scans.api_scans() if s[2] == T0)[3] == {0: 0, 1: 0, 2: 0, 3: 0}
    assert [scans.LEAST[b] for b in sorted(scans.BAND, key=scans.BAND.get)] == [0, 1800, 7200, 43200]
    assert {s[2] for s in scans.api_scans(until=T0 + 5 * H)} == {T0 + k * H for k in range(6)}


def check_once():
    os.makedirs(os.path.join(BASE, "market"), exist_ok=True)
    near, far = T0 + 10 * H + 30, T0 + 12 * H + 120
    for t in (near, far):
        with open(os.path.join(BASE, "market", f"{t + 5}.lua"), "w", encoding="utf-8") as f:
            f.write((GAME_SCAN % (t, 13, 1300, t)).replace('[100] =', '[300] = "1,0,3", [100] ='))
    got = fresh()
    assert f"Horde@{near}" in got and f"api:{HORDE}@{T0 + 10 * H}" not in got, sorted(got)
    assert f"Horde@{far}" in got and f"api:{HORDE}@{T0 + 12 * H}" in got
    g = got[f"Horde@{near}"]
    assert g["items"][100] == [(10, 1000.0, 4), (13, 1300.0, 3)] and g["bands"][2] == 7200


def check_journal():
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        journal.show("zz-test-scans")
    assert "Journal (" in buf.getvalue(), buf.getvalue()


def _pack_pages(entries):
    def enc(text):
        return base64.b64encode(zlib.compress(text.encode())).decode()
    rows = "\n".join(f"{k}\t{v}" for k, v in entries)
    keys = ",".join(str(k) for k, _ in entries)
    return f'["pages"] = {{"{enc(rows)}"}}, ["directory"] = {{"{enc(keys)}"}}'


def check_packed():
    data = _pack_pages([(100, "10,1000,4;13,1300,3"), (200, "1,800,3;1,900,4,1:2")])
    text = GAME_SCAN % (T0, 13, 1300, T0)
    text = text.replace('[100] = "10,1000,4;13,1300,3",', data).replace(
        '["versions"]', '["house"] = "Horde", ["n"] = 4, ["versions"]')
    with open(os.path.join(BASE, "market", str(T0) + ".lua"), "w", encoding="utf-8") as f:
        f.write(text)
    reads = []
    original = Path.read_bytes
    with patch.object(Path, "read_bytes", lambda p: reads.append(p) or original(p)), \
            patch.object(scans, "decode", wraps=scans.decode) as decode:
        row = fresh()[f"Horde@{T0}"]
        assert not decode.called and not scans.api_scans()
        assert row.get("items")[100] == [(10, 1000, 4), (13, 1300, 3)]
        assert row["versions"] == {(200, ""): [(1, 800, 3)], (200, "1:2"): [(1, 900, 4)]}
        assert decode.call_count == 2
        assert sorted(reads) == sorted(Path(scans.MARKET).glob("*.lua"))


def check_rates():
    window = [dict(taken=T0 + i * H, bands={2: 7200}, items={7: [(1, p, 3) for p in prices]})
              for i, prices in enumerate(([50, 100], [100], []))]
    for series, expected in ((window, 24), (window[1:], None)):
        assert scan_math.buyer_rate(scan_math.buyer_pairs(series), 7) == expected
        assert journal.settle("buyers 7 > 18", T0 - 1, T0 + 2 * H, series, []) == (expected, True)


def check_no_fetch():
    os.remove(os.path.join(BASE, "api", "houses.json"))
    assert scans.api_scans() == [] and not any(k.startswith("api:") for k in fresh())


if __name__ == "__main__":
    try:
        fetched_houses()
        for first, before, rows in snapshots():
            write_snap(HORDE, first, before, rows)
        check_shape()
        check_journal()
        check_once()
        check_rates()
        check_no_fetch()
        check_packed()
        print("scans: all checks pass")
    finally:
        shutil.rmtree(HOME, ignore_errors=True)
