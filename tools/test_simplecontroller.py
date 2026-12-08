"""Tests for Simple Controller: Bars' rules (addon/SimpleController_Bars/Model.lua) and the
core's chord rules (addon/SimpleController/Keys.lua), under Lua 5.1 as the game's.

    python -I tools/test_simplecontroller.py [random runs] [seed]   (needs `pip install lupa`)

  1. picking: for random bars (each a chord of shoulders, triggers and paddles in "any",
     "only" or "together" order) and random presses and releases, read one at a time or
     several at once with every press heard (mode "a"), Keys.lua's Pressed picks the first
     bar whose buttons are exactly those held and whose order the presses kept, as an
     independent model of the rules says; none when none fits.
  2. setting a chord: the bar's own buttons, Back and Menu, a stick pushed, a shoulder or
     trigger alone and more than three buttons are refused; so is another bar's chord
     where the two could not be told apart (same buttons, either in any order, the same
     order, or both together); an order Compact or no prompts cannot tell is refused in
     that mode, as Untold says.
  3. the layout never gives two rows the same slots and never moves a row's spells: random
     saved states and random bars holding spells. A row keeps a valid slot it was given;
     a row without one takes the least bad free source and is named paged exactly when it
     got a controller page; laying out again changes nothing. No source overlaps another,
     the main bar (1-12) or the form and vehicle pages (73-144).

Not covered here: the secure snippets run on the bars' buttons (CB.HEAR, CB.FireSnippet),
which need the game's secure environment; Keys.lua's Step and Pick, which they run, are.
"""
import itertools
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402, F401
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
from lupa import lua51  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "..", "addon", "SimpleController_Bars", "Model.lua")
KEYS = os.path.join(HERE, "..", "addon", "SimpleController", "Keys.lua")
PRESSABLE = ["PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER", "PADPADDLE1", "PADPADDLE2"]

lua = lua51.LuaRuntime(unpack_returned_tuples=True)
lua.execute("""
GetBindingText = function(k) return k end
strlen, strsub, strfind = string.len, string.sub, string.find
tContains = function(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
""")
SC = lua.table()
lua.globals().loadfile(KEYS)("SimpleController", SC)
lua.globals().SimpleController = SC
CB = lua.table()
lua.globals().loadfile(MODEL)("SimpleController_Bars", CB)


def lua_list(t):
    return [t[i] for i in range(1, len(t) + 1)]


def picks(bars, groups):
    """The model's answer: the first bar whose buttons are those held, in an order kept.
    Only buttons the bars are told apart by count (the shoulders, the triggers and any
    button some bar's chord has): one no chord has is not counted."""
    told = {"PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER"} | {k for keys, _ in bars for k in keys}
    groups = [g for g in ([k for k in g if k in told] for g in groups) if g]
    held = [key for group in groups for key in group]
    for n, (keys, order) in enumerate(bars):
        if set(keys) != set(held):
            continue
        if order == "any":
            return n
        pos, ok = 0, True
        for group in groups:
            if len(group) > 1 and order != "together":
                ok = False
                break
            if set(group) != set(keys[pos:pos + len(group)]):
                ok = False
                break
            pos += len(group)
        if ok:
            return n
    return None


def picking(rng, runs):
    failures = []
    for run in range(runs):
        bars = []
        for _ in range(rng.randint(1, 5)):
            keys = rng.sample(PRESSABLE, rng.randint(1, 3))
            bars.append((keys, rng.choice(["any", "only", "together"])))
        lbars = lua.table_from([lua.table_from({"keys": lua.table_from(k), "order": o, "n": i}) for i, (k, o) in enumerate(bars)])
        order = SC.Order(lbars)
        seq, groups, down = "", [], set()
        for _ in range(rng.randint(1, 8)):
            if down and rng.random() < 0.35:
                gone = rng.choice(sorted(down))
                down.discard(gone)
                groups = [[k for k in g if k != gone] for g in groups]
                groups = [g for g in groups if g]
            else:
                free = [k for k in PRESSABLE if k not in down]
                if not free:
                    continue
                new = rng.sample(free, min(len(free), rng.choice([1, 1, 1, 2])))
                down |= set(new)
                groups.append(new)
            bar, seq = SC.Pressed(order, seq, lambda key: key in down, "a")
            got = None
            if bar is not None:
                got = bar.n
            want = picks(bars, groups)
            if got != want:
                failures.append(f"run {run}: bars {bars}, pressed {groups}: picked {got}, wanted {want} (seq {seq!r})")
                return failures
    return failures


def chord_problems(rng, runs):
    failures = []
    rows = lua_list(CB.Rows())
    pool = PRESSABLE + ["PAD1", "PADDUP", "PADBACK", "PADFORWARD", "PADLSTICKUP", "PADSYSTEM"]
    own = set(lua_list(SC.KEYS))
    for run in range(runs):
        others = []
        for row in rows[:4]:
            row["keys"] = lua.table_from(rng.sample(PRESSABLE, rng.randint(2, 3)))
            row["order"] = rng.choice(["any", "only", "together"])
            others.append(row)
        row = rows[5]
        keys = rng.sample(pool, rng.randint(1, 4))
        order = rng.choice(["any", "only", "together"])
        mode = rng.choice(["a", "c", "q"])
        got = CB.ChordProblem(lua.table_from(keys), order, row, lua.table_from(others), mode)
        want = None
        starter = any(k not in own and k not in ("PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER",
                                                     "PADBACK", "PADFORWARD", "PADLSTICKUP") for k in keys)
        for k in keys:
            if k in own:
                want = want or "bar's own buttons"
            elif k in ("PADBACK", "PADFORWARD"):
                want = want or "cannot be part of a chord"
            elif k == "PADLSTICKUP":
                want = want or "A stick pushed"
        if not want and len(keys) == 1 and not starter:
            want = "Add another button"
        if not want and len(keys) > 3:
            want = "at most three"
        if not want and order != "any" and CB.Untold(lua.table_from(keys), mode):
            want = "cannot be told"
        if not want:
            for other in others:
                ok = lua_list(other["keys"])
                if set(ok) != set(keys):
                    continue
                if order == "any" or other["order"] == "any" or ok == keys or (order == "together" and other["order"] == "together"):
                    want = other.name
                    break
        if (want is None) != (got is None) or (want and want not in got):
            failures.append(f"run {run}: {keys} {order} mode {mode} against "
                            f"{[(lua_list(o['keys']), o['order']) for o in others]}: gave {got!r}, wanted {want!r}")
            return failures
    for keys in (["PADPADDLE1"], ["PADLTRIGGER", "PADPADDLE1", "PADRSHOULDER"]):
        if CB.ChordKeys(CB.ChordText(lua.table_from(keys))) is None or lua_list(CB.ChordKeys(CB.ChordText(lua.table_from(keys)))) != keys:
            failures.append(f"ChordText/ChordKeys do not round-trip {keys}")
    return failures


def layouts(rng, runs):
    failures = []
    sources = lua_list(CB.SOURCES)
    ids = [src.id for src in sources]
    ranges = [(src.first, src.first + 7) for src in sources]
    for (a0, a1), (b0, b1) in itertools.combinations(ranges, 2):
        if a0 <= b1 and b0 <= a1:
            failures.append(f"sources overlap: {a0}-{a1} and {b0}-{b1}")
    for a0, a1 in ranges:
        if a0 <= 12 or (a0 <= 144 and a1 >= 73):
            failures.append(f"source {a0}-{a1} is on the main bar or a form/vehicle page")
    rows = lua_list(CB.Rows())
    for run in range(runs):
        full = {i for i in ids if rng.random() < 0.4}
        db = lua.table()
        for row in rows:
            if rng.random() < 0.6:
                db[row.setting] = True if row == CB.EXTRAS else rng.choice(["PADPADDLE1", "PADLSHOULDER>PADLTRIGGER", ""])
            if rng.random() < 0.4:
                db[CB.SlotsKey(row)] = rng.choice(ids + ["nonsense"])
        before = {row.setting: db[CB.SlotsKey(row)] for row in rows}
        kept, taken = {}, set()
        for row in rows:
            want = before[row.setting]
            if want in ids and want not in taken:
                kept[row.setting] = want
                taken.add(want)
        placed, paged = CB.Layout(db, lambda src: src.id not in full)
        paged = {r.setting for r in lua_list(paged)}
        rank = lambda i: (2 if i.startswith("page") else 0) + (1 if i in full else 0)
        free = [i for i in ids if i not in taken]
        seen = set()
        for row in rows:
            got = db[CB.SlotsKey(row)]
            if got is not None:
                if got in seen:
                    failures.append(f"run {run}: {got} given twice")
                seen.add(got)
            if not CB.Enabled(db, row):
                if placed[row] is not None:
                    failures.append(f"run {run}: {row.setting} is off but placed")
                if got != kept.get(row.setting):
                    failures.append(f"run {run}: {row.setting} is off and its slots changed to {got}")
                continue
            if placed[row] is None or placed[row].id != got:
                failures.append(f"run {run}: {row.setting} placed {placed[row]} but kept {got}")
            if row.setting in kept:
                if got != kept[row.setting]:
                    failures.append(f"run {run}: {row.setting} moved from {kept[row.setting]} to {got}")
                continue
            best = min(rank(i) for i in free)
            if rank(got) != best:
                failures.append(f"run {run}: {row.setting} got {got} (rank {rank(got)}), a rank {best} source was free")
            if (row.setting in paged) != got.startswith("page"):
                failures.append(f"run {run}: {row.setting} on {got}, said paged: {row.setting in paged}")
            free.remove(got)
        again = {row.setting: db[CB.SlotsKey(row)] for row in rows}
        _, paged2 = CB.Layout(db, lambda src: src.id not in full)
        if again != {row.setting: db[CB.SlotsKey(row)] for row in rows} or lua_list(paged2):
            failures.append(f"run {run}: laying out again changed something")
        if failures:
            return failures
    return failures


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 2000
    rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
    results = {"picking": picking(rng, runs), "chord problems": chord_problems(rng, runs), "layouts": layouts(rng, runs)}
    bad = False
    for name, failures in results.items():
        print(f"{name}: {'ok' if not failures else 'FAILED'}")
        for f in failures[:5]:
            print("   ", f)
        bad = bad or bool(failures)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
