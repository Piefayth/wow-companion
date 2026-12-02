"""Tests for Simple Controller: Bars' rules (addon/SimpleController_Bars/Model.lua).

    python tools/test_simplecontroller.py [random runs] [seed]   (needs `pip install lupa`)

The model runs under Lua 5.1 (LuaJIT, as the game's). The game is simulated by
what was measured (docs/proposals/native-chords.md): a shoulder held alone shows
its targeting bar, which takes the eight keys; both shoulders down hide both, and
a shoulder's bar stays hidden after the other is let go until it is pressed again.

  1. every press reaches the right chord: for every set of chords switched on,
     every set of shoulders and triggers held, in every order and with letting
     go, each of the eight keys' secure snippet (run against mock frames and a
     mock pad state) casts the chord whose buttons are exactly those held, or
     passes the press to Blizzard's active bar when there is none; its
     release lets go of the look it pressed. The bars shown agree (the core's
     Exact while the targeting bar is up).
  1b. the player's own chords (a paddle, alone or with shoulders and triggers): the
     keys are theirs while a paddle of theirs is held, and every group's buttons pick
     the same chord among all of them; held buttons no chord has are not counted.
  1c. setting one: a starter is needed, Back and Menu, the bars' own buttons and more than three are
     refused, and so is another bar's chord in any order.
  2. a macro in a chord's slot runs as the chord's macro text.
  2d. a trade leaves out the slot the editor holds a spell from, and only that.
  2b. in the bind screen, where the buttons down are read, every set held in every
     order reaches the chord whose buttons are exactly those, or none.
  3. the layout never gives two rows the same slots, and never moves a row's
     spells: random saved states (rows on and off, slots already kept, some
     stale or doubled) and random bars already holding spells. A row keeps a
     valid slot it was given; a row without one takes the least bad free
     source (empty keyboard bar, keyboard bar with spells, empty controller
     page bar, page bar with spells) and is named as paged exactly when it got
     a page; laying out again changes nothing. No source overlaps another, the
     main bar (1-12) or Blizzard's form and vehicle pages (73-144).
"""
import itertools
import os
import random
import sys

from lupa import luajit21

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "..", "addon", "SimpleController_Bars", "Model.lua")
KEYS = os.path.join(HERE, "..", "addon", "SimpleController", "Keys.lua")
SHOULDER_KEYS = {"L": "PADLSHOULDER", "R": "PADRSHOULDER"}
TARGETING = {"L": "friendlyTargetingBar", "R": "hostileTargetingBar"}
BUTTONS = ["L1", "R1", "L2", "R2"]
STARTERS = ["P1", "P2"]  # two paddles, for the player's own chords
KEY_OF = {"L1": "PADLSHOULDER", "R1": "PADRSHOULDER", "L2": "PADLTRIGGER", "R2": "PADRTRIGGER",
          "P1": "PADPADDLE1", "P2": "PADPADDLE2"}

lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
CB = lua.table()
lua.execute("GetBindingText = function(k) return k end")
SC = lua.table()  # the core's keys (Simple Controller's editor picks a bar by them)
lua.globals().loadfile(KEYS)("SimpleController", SC)
lua.globals().SimpleController = SC
lua.globals().loadfile(MODEL)("SimpleController_Bars", CB)
# where each button sits in the pad's state: any places, as Bars.lua reads them
INDEX = {key: 3 + 2 * n for n, key in enumerate(KEY_OF.values())}


def lua_list(t):
    return [t[i] for i in range(1, len(t) + 1)]


CHORDS = lua_list(CB.CHORDS)
# the player's own bars, as chords set by holding them
PRESSED = lua_list(CB.PRESSED)
for row, held in zip(PRESSED, (["P1"], ["P1", "L2"], ["P2", "R1", "R2"], ["P2", "L1"])):
    row["keys"] = lua.table_from([KEY_OF[b] for b in held])


class Game:
    """What the game shows, by the measured rules."""

    def __init__(self):
        self.down = set()
        self.stuck = set()  # shoulders whose bar stays hidden until pressed again

    def press(self, b):
        self.down.add(b)
        if b in ("L1", "R1") and {"L1", "R1"} <= self.down:
            self.stuck |= {"L", "R"}

    def release(self, b):
        self.down.discard(b)
        if b in ("L1", "R1"):
            self.stuck.discard(b[0])

    def shown(self, s):
        other = "R1" if s == "L" else "L1"
        return s + "1" in self.down and other not in self.down and s not in self.stuck

    def is_down(self, key):
        return any(KEY_OF[b] == key for b in self.down)

    def pad(self):
        return lua.table_from({INDEX[KEY_OF[b]]: True for b in self.down})


# The secure snippet run against mock frames, all Lua: the pad reports its buttons,
# watches log what they are asked to run, and the button keeps its attributes.
HARNESS = lua.execute("""
return function(src, pad, attrs, refs, macroSlots)
    local log = {}
    local made = {}
    for k, r in pairs(refs) do
        if r.watch then
            made[k] = { RunAttribute = function(_, attr, i) log[#log + 1] = r.watch .. ":" .. attr .. ":" .. i end }
        else
            made[k] = { IsVisible = function() return true end, GetFrameLevel = function() return r.level end }
        end
    end
    local me = {
        GetAttribute = function(_, k) return attrs[k] end,
        SetAttribute = function(_, k, v) attrs[k] = v end,
        GetFrameRef = function(_, k) return made[k] end,
    }
    GetActionInfo = function(slot) return macroSlots[slot] and "macro" or "spell" end
    GetGamePadState = function() return { buttons = pad } end
    local fn = loadstring("return function(self, button, down) " .. src .. " end")()
    return function(down)
        for i = #log, 1, -1 do log[i] = nil end
        return fn(me, "LeftButton", down), log
    end
end
""")


def build_fire(all_on, i, game, slots, macros, passing):
    """One group's key-i button, its attributes and refs as Bars.lua sets them, picking
    among every chord on: returns click(down) -> (result, log) and its attributes."""
    keys = lua_list(SC.ChordKeys(lua.table_from(all_on)))
    # a shoulder's: one of Blizzard's bars, the active one; the player's own: none
    attrs, refs = {}, {}
    if passing:
        attrs["cb-pass1"] = passing
        refs["bar1"] = lua.table_from({"level": CB.ACTIVE_LEVEL})
    for k, key in enumerate(keys, 1):
        attrs["cb-index%d" % k] = INDEX[key]
    for n, chord in enumerate(all_on, 1):
        mine = lua_list(chord["keys"])
        attrs["cb-want%d" % n] = CB.Pattern(lua.table_from(keys), lambda key: key in mine)
        refs["watch%d" % n] = lua.table_from({"watch": chord.setting})
        attrs["cb-chord%d" % n] = "chord:" + chord.setting
        attrs["cb-slot%d" % n] = slots[chord.setting] + i - 1
        if macros.get(chord.setting):
            attrs["cb-macro%d" % n] = "macro:" + chord.setting
    attrs = lua.table_from(attrs)
    macro_slots = lua.table_from({slot: True for slot in macros.get("slots", ())})
    click = HARNESS(CB.FireSnippet(i, len(all_on), len(keys), 1 if passing else 0), game.pad(), attrs, lua.table_from(refs), macro_slots)

    def run(down):
        result, log = click(down)
        return result, lua_list(log)
    return run, attrs


def exact(all_on, game):
    """The chord whose buttons are exactly those held, of the buttons any chord on has."""
    used = {k for c in all_on for k in lua_list(c["keys"])} | set(lua_list(SC.CHORD_KEYS))
    held = frozenset(KEY_OF[b] for b in game.down) & used
    for chord in all_on:
        if frozenset(lua_list(chord["keys"])) == held:
            return chord
    return None


def groups(all_on, game):
    """The groups that have the eight keys now, each with its chords and its pass."""
    out = []
    for s in ("L", "R"):
        chords = [c for c in all_on if c.shoulder == s]
        if chords:
            out.append((s, chords, game.shown(s), "pass"))
    mine = [c for c in all_on if c.pressed]
    if mine:
        starters = {k for c in mine for k in lua_list(c["keys"]) if k in (KEY_OF[p] for p in STARTERS)}
        out.append(("P", mine, any(KEY_OF[b] in starters for b in game.down), ""))
    return out


def check_press(all_on, game, macros, slots, failures, what, keys=range(1, 9)):
    chord = exact(all_on, game)
    shown_by_exact = SC.Exact(lua.table_from(all_on), game.is_down) if all_on else None
    if (shown_by_exact.setting if shown_by_exact else None) != (chord.setting if chord else None):
        failures.append(f"{what}: the core's Exact gave {shown_by_exact and shown_by_exact.setting}, wanted {chord and chord.setting}")
        return
    for tag, chords, bound, passing in groups(all_on, game):
        # the bars shown: a shoulder's chord only while its targeting bar has the keys
        shows = chord if chord is not None and chord in chords and (tag == "P" or bound) else None
        if shows is not None and tag != "P" and not game.shown(tag):
            failures.append(f"{what}: {tag} shows {shows.setting} with its bar hidden")
        if not bound:
            continue  # its keys are bound only while its shoulder's bar shows, or a starter is held
        want = chord.setting if chord is not None else None
        for i in keys:
            click, attrs = build_fire(all_on, i, game, slots, macros, passing)
            _, log = click(True)
            text = attrs["macrotext"]
            if want is None:
                ok = text == passing and not log
            else:
                kind = "macro:" if macros.get(want) else "chord:"
                ok = text == kind + want and log == [f"{want}:cb-press:{i}"]
            if not ok:
                failures.append(f"{what}: key {i} on {tag} gave {text} {log}, wanted {want}")
                return
            result, log = click(False)
            if result is not False:
                failures.append(f"{what}: release went on to a click")
            if want is not None and log != [f"{want}:cb-release:{i}"]:
                failures.append(f"{what}: release of key {i} gave {log}")
            if attrs["cb-held"] is not None:
                failures.append(f"{what}: held stayed set after release")


def presses(rng, runs):
    failures = []
    slots = {c.setting: 1000 + 10 * n for n, c in enumerate(CHORDS + PRESSED)}
    for mask in range(1 << len(CHORDS)):
        on = [c for n, c in enumerate(CHORDS) if mask >> n & 1]
        for k in range(1, 5):
            for order in itertools.permutations(BUTTONS, k):
                game = Game()
                for b in order:
                    game.press(b)
                check_press(on, game, {}, slots, failures, f"on={[c.setting for c in on]} pressed {order}")
                if failures:
                    return failures
    # the player's own chords beside the shoulders': every set of them on, with every
    # shoulder chord on or none, every order of up to four buttons (two keys each)
    for mask in range(1, 1 << len(PRESSED)):
        mine = [c for n, c in enumerate(PRESSED) if mask >> n & 1]
        for shoulders in ([], CHORDS):
            on = shoulders + mine
            for k in range(1, 5):
                for order in itertools.permutations(BUTTONS + STARTERS, k):
                    game = Game()
                    for b in order:
                        game.press(b)
                    check_press(on, game, {}, slots, failures, f"on={[c.setting for c in on]} pressed {order}", (1, 8))
                    if failures:
                        return failures
    # letting go: random walks of presses and releases
    for run in range(runs):
        on = [c for c in CHORDS + PRESSED if rng.random() < 0.5]
        game = Game()
        steps = []
        for _ in range(12):
            b = rng.choice(BUTTONS + STARTERS)
            (game.release if b in game.down else game.press)(b)
            steps.append(("-" if b not in game.down else "+") + b)
            check_press(on, game, {}, slots, failures, f"run {run} {steps}", (1, 8))
            if failures:
                return failures
    return failures


def macros_run():
    failures = []
    slots = {c.setting: 1000 + 10 * n for n, c in enumerate(CHORDS)}
    game = Game()
    for b in ("L1", "R2"):
        game.press(b)
    left_cross = [c for c in CHORDS if c.setting == "leftCross"][0]
    macros = {"leftCross": True, "slots": {slots["leftCross"] + 2}}
    click, attrs = build_fire([left_cross], 3, game, slots, macros, "pass")
    click(True)
    if attrs["macrotext"] != "macro:leftCross":
        failures.append(f"a macro slot cast {attrs['macrotext']}")
    return failures


def chord_problems():
    """Setting a bar of the player's own: a starter is needed, the bar's own buttons and
    more than three are refused, and so is another bar's chord, whatever the order."""
    failures = []
    rows = lua_list(CB.Rows())
    row = PRESSED[0]
    cases = [
        (["P2"], None),
        (["L1", "P2", "R2"], None),
        (["L1", "L2"], "Add another button"),
        (["P2", "PADFORWARD"], "the game menu"),  # never in a chord, with a starter or without
        (["PADBACK", "L1"], "Focus UI"),
        (["P2", "PAD1"], "The d-pad and face buttons"),
        (["P2", "PADLSTICKUP"], "A stick pushed"),
        (["PADSYSTEM"], None),  # any other button starts one
        (["P2", "L1", "L2", "R2"], "at most three"),
        (["L2", "P1"], "has that chord"),  # Custom 2's, held in another order
        (["P1"], None),  # its own chord again
    ]
    for held, want in cases:
        keys = lua.table_from([KEY_OF.get(b, b) for b in held])
        got = CB.ChordProblem(keys, row, lua.table_from(rows))
        if (want is None) != (got is None) or (want and want not in got):
            failures.append(f"chord {held} for {row.name}: gave {got!r}, wanted {want!r}")
    if CB.ChordText(lua.table_from(["PADPADDLE1", "PADLTRIGGER"])) != "PADLTRIGGER+PADPADDLE1":
        failures.append("ChordText does not put the shoulders and triggers first")
    return failures


def keys_held():
    failures = []
    for mask in range(1 << len(CHORDS)):
        on = [c for n, c in enumerate(CHORDS) if mask >> n & 1]
        for k in range(1, 5):
            for held in itertools.combinations(BUTTONS, k):
                down = {KEY_OF[b] for b in held}
                found = SC.Exact(lua.table_from(on), lambda key: key in down)
                got = found.setting if found else None
                want = None
                for chord in on:
                    if frozenset(lua_list(chord["keys"])) == frozenset(down):
                        want = chord.setting
                if got != want:
                    failures.append(f"keys held: on={[c.setting for c in on]} held {held} gave {got}, wanted {want}")
                    return failures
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
            if rng.random() < 0.7:
                db[row.setting] = rng.random() < 0.5
            if rng.random() < 0.4:
                db[CB.SlotsKey(row)] = rng.choice(ids + ["nonsense"])
        before = {row.setting: db[CB.SlotsKey(row)] for row in rows}
        # what a correct layout keeps: valid, first claim wins, in row order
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
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
    results = {"presses": presses(rng, runs), "macros": macros_run(), "keys held": keys_held(), "chord problems": chord_problems(), "layouts": layouts(rng, runs)}
    bad = False
    for name, failures in results.items():
        print(f"{name}: {'ok' if not failures else 'FAILED'}")
        for f in failures[:5]:
            print("   ", f)
        bad = bad or bool(failures)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
