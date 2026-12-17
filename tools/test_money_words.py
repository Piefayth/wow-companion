"""Every money value the agents read says its coins: run on a made-up market twice, every
price the second time a multiple of the first's, the tools' words must be the same once each
coin-named value is set aside. A number that moved with the prices is money said bare,
which an agent read 100 times too high (310 copper as "3g10s", 2026-12-05).

    python -I tools/guard.py tools/test_money_words.py

Also: tools/game.py's money and Coins.lua's T.Coins (the game's text: the record,
a Look) say the same words for the same copper, and game.copper reads them back. A file's
column that moves with the prices must say copper in its name (`_copper`, `copper_day`)."""
import contextlib
import gzip
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

TOOLS = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TOOLS)
import guard

COINS = re.compile(r"-?\b(?=\d+[gsc]\b|\d+[gs]\d)(?:\d+g)?(?:\d+s)?(?:\d+c)?\b")
HORDE = 114
H = 3600
SCALE = 37


def world(k, t0):
    out = []
    for n in range(20):
        first = t0 + n * H
        rows = [(1, 100, "", 10, 137 * k, "VERY_LONG"), (1000 + n, 100, "", 3 + n, 137 * k, "LONG"),
                (5000, 200, "1:2", 1, 9013 * k, "VERY_LONG"), (5001 + n, 200, "", 1, 8011 * k, "LONG")]
        if n == 19:
            rows.append((9000, 100, "", 4, 97 * k, "LONG"))
        out.append((first, first - 900 if n else 0, rows))
    return out


def write_snap(base, house, first, before, rows):
    d = os.path.join(base, "api", "snap", str(house))
    os.makedirs(d, exist_ok=True)
    with gzip.open(os.path.join(d, f"{first}.tsv.gz"), "wt", encoding="utf-8", newline="\n") as f:
        f.write(f"before\t{before}\n")
        for r in rows:
            f.write("\t".join(map(str, r)) + "\n")


def write_left(base, house, a_first, b_first, span, a_rows, b_rows, commodities):
    b_ids = {r[0] for r in b_rows}
    cheapest = {}
    for r in a_rows:
        if r[0] in b_ids and r[4] > 0:
            cheapest[r[1]] = min(cheapest.get(r[1], r[4]), r[4])
    day = time.strftime("%Y-%m-%d", time.localtime(b_first))
    d = os.path.join(base, "api", "left", str(house))
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, f"{day}.tsv"), "a", encoding="utf-8", newline="\n") as f:
        for r in a_rows:
            if r[0] in b_ids:
                continue
            low = cheapest.get(r[1])
            low_s = "" if low is None else str(low)
            comm = 1 if r[1] in commodities else 0
            f.write(f"{a_first}\t{b_first}\t{span}\tearly\t0\t{r[0]}\t{r[1]}\t{r[2]}\t{r[3]}\t{r[4]}\t{r[5]}\t{low_s}\t{comm}\n")


def quiet(fn, *args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fn(*args)
    return out.getvalue()


def run(k, t0):
    home = tempfile.mkdtemp(prefix="wc-money-")
    os.environ["LOCALAPPDATA"] = home
    os.environ.pop("WC_MARKET_AS_OF", None)
    os.environ["WOW_COMPANION_SLOT"] = "zz-money"
    base = os.path.join(home, "wow-companion")
    os.makedirs(base)
    with open(os.path.join(base, "blizzard.toml"), "w", encoding="utf-8") as f:
        f.write('client_id = "made-up-id"\nclient_secret = "made-up-secret"\nregion = "us"\nruleset = "2"\n')
    with open(os.path.join(base, "character.txt"), "w", encoding="utf-8") as f:
        f.write("faction: Horde\n")
    addons = os.path.join(home, "_forever_", "Interface", "AddOns").replace("\\", "/")
    os.makedirs(addons)
    with open(os.path.join(base, "settings.toml"), "w", encoding="utf-8") as f:
        f.write(f'addons = "{addons}"\n')
    try:
        import game
        import journal
        game.items_every = lambda: {}
        snaps = world(k, t0)
        for first, before, rows in snaps:
            write_snap(base, HORDE, first, before, rows)
        for (a, _, a_rows), (b, _, b_rows) in zip(snaps, snaps[1:]):
            write_left(base, HORDE, a, b, H, a_rows, b_rows, {100})
        out = {}
        jdir = os.path.join(home, "journal")
        os.makedirs(jdir)
        journal.path = lambda of: os.path.join(jdir, f"journal-{of}.json")
        j = {"beliefs": {"B1": {"about": "a", "alternatives": [{"text": "x", "p": 1}], "evidence": [], "history": [],
                                "at": t0}},
             "questions": {}, "brief": None, "next": {"B": 2, "Q": 1, "P": 3},
             "predictions": {
                 "P1": {"belief": "B1", "claim": f"floor 100 <= {game.money(120 * k)}", "p": 0.6,
                        "made": t0 + H, "by": t0 + 18 * H},
                 "P2": {"belief": "B1", "claim": "listed 100 >= 5", "p": 0.6, "made": t0 + H, "by": t0 + 18 * H}}}
        with open(journal.path("zz-money"), "w", encoding="utf-8") as f:
            json.dump(j, f)
        out["journal"] = quiet(journal.show, "zz-money")
        return out
    finally:
        shutil.rmtree(home, ignore_errors=True)


def words(text):
    return COINS.sub("<coins>", re.sub(r"wc-money-[^\\/]+", "<home>", text))


def check_files(name, one, other, failures):
    a, b = one.splitlines(), other.splitlines()
    head = a[0].split("\t")
    for ra, rb in zip(a[1:], b[1:]):
        for col, x, y in zip(head, ra.split("\t"), rb.split("\t")):
            if words(x) != words(y) and "copper" not in col:
                failures.append(f"{name}: column {col} moved with the prices ({x} -> {y}) and does not say copper")


def check_formatters(failures):
    import game
    import luagame
    lua = luagame.runtime()
    lua.execute("WC = {} date = os.date")
    lua.execute(open(os.path.join(os.path.dirname(TOOLS), "addon", "WowCompanion_Market", "Coins.lua"),
                     encoding="utf-8").read())
    coins = lua.eval("WC.Trade.Coins")
    for c in [0, 1, 99, 100, 101, 310, 9999, 10000, 10001, 31046, 62046, 1000000, 123456789, -310, -1, 2.5, 99.5,
              -2.5, 0.4, 13759.5]:
        py, lu = game.money(c), coins(c)
        if py != lu:
            failures.append(f"money({c}): tools say {py}, the game {lu}")
        if game.copper(py) != int(__import__("math").floor(c + 0.5)):
            failures.append(f"copper({py!r}) is {game.copper(py)}, not {c}")
    for bare in ("300", "3 10", "3g10", "", "g"):
        if game.copper(bare) is not None:
            failures.append(f"copper({bare!r}) read a bare number as money")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--run"]:
        print(json.dumps(run(int(sys.argv[2]), int(sys.argv[3]))))
        sys.exit(0)
    failures = []
    check_formatters(failures)
    t0 = int(time.time()) // H * H - 20 * H
    got = []
    for k in (1, SCALE):
        child = subprocess.run(guard.child() + [os.path.abspath(__file__), "--run", str(k), str(t0)],
                               capture_output=True, text=True, encoding="utf-8")
        if child.returncode:
            sys.exit(f"the tools failed on the made-up market at {k} times its prices:\n{child.stderr}")
        got.append(json.loads(child.stdout))
    for name in got[0]:
        one, other = got[0][name], got[1][name]
        if name.endswith("file"):
            check_files(name, one, other, failures)
            continue
        a, b = words(one).splitlines(), words(other).splitlines()
        if len(a) != len(b):
            failures.append(f"{name}: {len(a)} lines, then {len(b)} at {SCALE} times the prices")
        for x, y in zip(a, b):
            if x != y:
                failures.append(f"{name}: money said bare:\n    {x}\n    {y}")
    if "<coins>" not in words(got[0]["journal"]):
        failures.append("the made-up market said no money at all: the test tests nothing")
    if failures:
        print("\n".join(failures))
        sys.exit(1)
    print("money words: every money value says its coins")
