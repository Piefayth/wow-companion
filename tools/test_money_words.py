"""Every money value the agents read says its coins: run on a made-up market twice, every
price the second time a multiple of the first's, the tools' words must be the same once each
coin-named value is set aside. A number that moved with the prices is money said bare,
which an agent read 100 times too high (310 copper as "3g10s", 2026-12-05).

    python -I tools/test_money_words.py

Also: tools/game.py's money and Ledger.lua's Coins (the game's text: the record, the ledger,
a Look) say the same words for the same copper, and game.copper reads them back. A file's
column that moves with the prices must say copper in its name (`_copper`, `copper_day`)."""
import contextlib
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

# a coin-named value (3s10c, 6g20s46c, -75c), set aside before two runs' words are compared
COINS = re.compile(r"-?\b(?=\d+[gsc]\b|\d+[gs]\d)(?:\d+g)?(?:\d+s)?(?:\d+c)?\b")
HORDE = 114
H = 3600
SCALE = 37  # the second run's prices: 37 times the first's, past a coin's boundary both ways


def world(k, t0):
    """Made-up snapshots of the Horde house from t0, each price times k: item 100 a
    commodity, a stack of 10 always there and each hour's new stack bought within the
    hour, a dip at the last; item 200 gear in two versions."""
    out = []
    for n in range(20):
        first = t0 + n * H
        rows = [(1, 100, "", 10, 137 * k, "VERY_LONG"), (1000 + n, 100, "", 3 + n, 137 * k, "LONG"),
                (5000, 200, "1:2", 1, 9013 * k, "VERY_LONG"), (5001 + n, 200, "", 1, 8011 * k, "LONG")]
        if n == 19:
            rows.append((9000, 100, "", 4, 97 * k, "LONG"))
        out.append((first, first - 900 if n else 0, rows))
    return out


def quiet(fn, *args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        fn(*args)
    return out.getvalue()


def run(k, t0):
    """The tools' words on the market of scale k from t0, as {what: text}."""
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
    # a made-up game folder (farm.py, which crafts.py reads, wants one), holding nothing
    addons = os.path.join(home, "_forever_", "Interface", "AddOns").replace("\\", "/")
    os.makedirs(addons)
    with open(os.path.join(base, "settings.toml"), "w", encoding="utf-8") as f:
        f.write(f'addons = "{addons}"\n')
    try:
        import auctions
        import crafts
        import items
        import journal
        import market
        items.every = lambda: {}  # names are no money: the made-up market's items are named by none
        snaps = world(k, t0)
        for first, before, rows in snaps:
            auctions.keep(HORDE, first, before, rows)
        # the departures of each pair, as a fetch records them: each hour's new stack and gear gone early
        for (a, _, a_rows), (b, _, b_rows) in zip(snaps, snaps[1:]):
            auctions.record(HORDE, a, b, H, auctions.derive(a_rows, b_rows, H, {100}))
        out = {}
        out["sales"] = quiet(market.sales, "Horde")
        out["dips"] = quiet(market.dips, "Horde")
        out["history"] = quiet(market.history, ["100", "200"], "Horde")
        said = quiet(market.board, "Horde")
        out["board"] = said
        out["board file"] = open(said.split("one row each: ")[1].split("\n")[0], encoding="utf-8").read()
        out["gone"] = quiet(auctions.gone, ["100", "200"], "Horde")
        # the ledger as the game writes it (Ledger.lua through lupa)
        record = [
            {"ev": "plan", "at": t0 + H, "pos": 1, "id": 100, "units": 20, "limit": 140 * k, "target": 171 * k,
             "giveUp": 120 * k, "sellBy": t0 + 40 * H, "expect": "e", "why": "w"},
            {"ev": "bought", "at": t0 + 2 * H, "id": 100, "units": 20, "total": 2743 * k, "commodity": True},
            {"ev": "posted", "at": t0 + 3 * H, "auction": 7, "id": 100, "name": "Thing", "units": 20,
             "each": 167 * k, "length": 2, "deposit": 41 * k},
            {"ev": "revise", "at": t0 + 4 * H, "pos": 1, "target": 163 * k, "why": "w"},
            {"ev": "collected", "at": t0 + 5 * H, "kind": "seller", "name": "Thing", "count": 20, "money": 3173 * k},
        ]
        out["ledger"] = market.ledger_text(record, 51173 * k, t0 + 19 * H)
        # a journal's floor prediction, scored and shown
        jdir = os.path.join(home, "journal")
        os.makedirs(jdir)
        journal.path = lambda of: os.path.join(jdir, f"journal-{of}.json")
        j = {"beliefs": {"B1": {"about": "a", "alternatives": [{"text": "x", "p": 1}], "evidence": [], "history": [],
                                "at": t0}},
             "questions": {}, "brief": None, "next": {"B": 2, "Q": 1, "P": 3},
             "predictions": {
                 "P1": {"belief": "B1", "claim": f"floor 100 <= {__import__('game').money(120 * k)}", "p": 0.6,
                        "made": t0 + H, "by": t0 + 18 * H},
                 "P2": {"belief": "B1", "claim": "listed 100 >= 5", "p": 0.6, "made": t0 + H, "by": t0 + 18 * H}}}
        with open(journal.path("zz-money"), "w", encoding="utf-8") as f:
            json.dump(j, f)
        out["journal"] = quiet(journal.show, "zz-money")
        # a craft's row, priced on a book
        craft = {"spell": "1", "name": "Make", "skill": "Cooking", "learn": 1, "yellow": 5, "grey": 10, "taught": [],
                 "acquire": "1", "used": None, "cooldown": 86400000, "shared": None,
                 "reagents": [("100", 2)], "makes": [("200", 1)]}
        book = {100: [(137 * k, 30)], 200: [(8011 * k, 1)]}
        dem = {200: {"filled": 4, "cheap": 2, "dear": 1, "alone": 0, "bc_mean_copper": 8100 * k, "bc_median_copper": 8011 * k}}
        row = crafts.row_of(craft, book, dem, 24.0, {}, {}, 0.05)
        out["craft"] = crafts.line(row)
        out["craft file"] = "\t".join(crafts.COLUMNS) + "\n" + "\t".join(
            "" if row.get(c) is None else str(row[c]) for c in crafts.COLUMNS)
        return out
    finally:
        shutil.rmtree(home, ignore_errors=True)


def words(text):
    """The text with every coin-named value set aside, and the run's own folder."""
    return COINS.sub("<coins>", re.sub(r"wc-money-[^\\/]+", "<home>", text))


def check_files(name, one, other, failures):
    """A tab-separated file: each column whose values moved with the prices says copper."""
    a, b = one.splitlines(), other.splitlines()
    head = a[0].split("\t")
    for ra, rb in zip(a[1:], b[1:]):
        for col, x, y in zip(head, ra.split("\t"), rb.split("\t")):
            if words(x) != words(y) and "copper" not in col:
                failures.append(f"{name}: column {col} moved with the prices ({x} -> {y}) and does not say copper")


def check_formatters(failures):
    import game
    from lupa import luajit21
    lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("WC = {} date = os.date")
    lua.execute(open(os.path.join(os.path.dirname(TOOLS), "addon", "WowCompanion_Market", "Ledger.lua"),
                     encoding="utf-8").read())
    coins = lua.eval("WC.TradeLedger.Coins")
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
    # each scale in a process of its own (the tools keep what they read for the run), on one
    # made-up clock: snapshots each hour up to an hour ago
    t0 = int(time.time()) // H * H - 20 * H
    got = []
    for k in (1, SCALE):
        child = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), "--run", str(k), str(t0)],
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
    if any("<coins>" not in words(got[0][name]) for name in ("dips", "ledger", "gone", "history", "journal", "craft")):
        failures.append("the made-up market said no money at all: the test tests nothing")
    if failures:
        print("\n".join(failures))
        sys.exit(1)
    print("money words: every money value says its coins")
