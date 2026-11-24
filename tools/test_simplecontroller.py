"""Tests for Simple Controller: Bars' rules (addon/SimpleController_Bars/Model.lua).

    python tools/test_simplecontroller.py [random runs] [seed]   (needs `pip install lupa`)

The model runs under Lua 5.1 (LuaJIT, as the game's). The game is simulated by
what was measured (docs/proposals/native-chords.md): a shoulder held alone shows
its targeting bar; both shoulders down hide both, and a shoulder's bar stays
hidden after the other is let go until it is pressed again; L2 and R2 light
Blizzard's bottom bar together, L2 alone the left bar, R2 alone the right bar
(the stance bar in a form).

  1. every press reaches the right chord: for every set of chords switched on,
     every set of shoulders and triggers held, in every order and with letting
     go, in and out of a form, each of the eight keys' secure snippet (run
     against mock frames) casts the chord whose buttons are exactly those held,
     or passes the press to Blizzard's targeting bar when there is none; its
     release lets go of the look it pressed. The model's ChordFor agrees.
  2. a macro in a chord's slot runs as the chord's macro text.
  3. the layout never gives two rows the same slots: random source choices;
     every switched-on row is placed or named as a clash, and only a row whose
     source is taken or unknown clashes. No source overlaps another, the main
     bar (1-12) or Blizzard's form and vehicle pages (73-144).
  4. every source a row's dropdown offers keeps a clash-free layout clash-free.
"""
import itertools
import os
import random
import sys

from lupa import luajit21

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "..", "addon", "SimpleController_Bars", "Model.lua")
SHOULDER_KEYS = {"L": "PADLSHOULDER", "R": "PADRSHOULDER"}
TARGETING = {"L": "friendlyTargetingBar", "R": "hostileTargetingBar"}
BUTTONS = ["L1", "R1", "L2", "R2"]
KEY_OF = {"L1": "PADLSHOULDER", "R1": "PADRSHOULDER", "L2": "PADLTRIGGER", "R2": "PADRTRIGGER"}

lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
CB = lua.table()
lua.execute("GetBindingText = function(k) return k end")
lua.globals().loadfile(MODEL)("SimpleController_Bars", CB)
ACTIVE = CB.ACTIVE_LEVEL


def lua_list(t):
    return [t[i] for i in range(1, len(t) + 1)]


CHORDS = lua_list(CB.CHORDS)


class Game:
    """What the game shows, by the measured rules."""

    def __init__(self, in_form):
        self.down = set()
        self.stuck = set()  # shoulders whose bar stays hidden until pressed again
        self.in_form = in_form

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

    def lit(self):
        l2, r2 = "L2" in self.down, "R2" in self.down
        if l2 and r2:
            return "bottomBar"
        if l2:
            return "leftBar"
        if r2:
            return "stanceBar" if self.in_form else "rightBar"
        return None

    def level(self, bar):
        return ACTIVE if bar == self.lit() else 4


# The secure snippet run against mock frames, all Lua: bars report their level,
# watches log what they are asked to run, and the button keeps its attributes.
HARNESS = lua.execute("""
return function(src, levels, attrs, refs, macroSlots)
    local log = {}
    local made = {}
    for k, r in pairs(refs) do
        if r.bar then
            made[k] = { GetFrameLevel = function() return levels[r.bar] end }
        else
            made[k] = { RunAttribute = function(_, attr, i) log[#log + 1] = r.watch .. ":" .. attr .. ":" .. i end }
        end
    end
    local me = {
        GetAttribute = function(_, k) return attrs[k] end,
        SetAttribute = function(_, k, v) attrs[k] = v end,
        GetFrameRef = function(_, k) return made[k] end,
    }
    GetActionInfo = function(slot) return macroSlots[slot] and "macro" or "spell" end
    local fn = loadstring("return function(self, button, down) " .. src .. " end")()
    return function(down)
        for i = #log, 1, -1 do log[i] = nil end
        return fn(me, "LeftButton", down), log
    end
end
""")
BARS = ["leftBar", "rightBar", "stanceBar", "bottomBar"]


def build_fire(chords, i, game, slots, macros):
    """One shoulder's key-i button, its attributes and refs as Bars.lua sets them:
    returns click(down) -> (result, log) and its attribute table."""
    attrs, refs = {"cb-pass": "pass"}, {}
    for n, chord in enumerate(chords, 1):
        lit = lua_list(chord.lit)
        refs["a%d" % n] = lua.table_from({"bar": lit[0]})
        if len(lit) > 1:
            refs["b%d" % n] = lua.table_from({"bar": lit[1]})
        refs["watch%d" % n] = lua.table_from({"watch": chord.setting})
        attrs["cb-chord%d" % n] = "chord:" + chord.setting
        attrs["cb-slot%d" % n] = slots[chord.setting] + i - 1
        if macros.get(chord.setting):
            attrs["cb-macro%d" % n] = "macro:" + chord.setting
    attrs = lua.table_from(attrs)
    levels = lua.table_from({bar: game.level(bar) for bar in BARS})
    macro_slots = lua.table_from({slot: True for slot in macros.get("slots", ())})
    click = HARNESS(CB.FireSnippet(i, len(chords)), levels, attrs, lua.table_from(refs), macro_slots)

    def run(down):
        result, log = click(down)
        return result, lua_list(log)
    return run, attrs


def expect(on, game, shoulder):
    if not game.shown(shoulder):
        return None
    held = frozenset(KEY_OF[b] for b in game.down)
    for chord in on:
        if chord.shoulder == shoulder and frozenset(lua_list(chord["keys"])) == held:
            return chord.setting
    return None


def check_press(on, game, macros, slots, failures, what):
    for shoulder in ("L", "R"):
        chords = [c for c in on if c.shoulder == shoulder]
        if not chords:
            continue
        want = expect(on, game, shoulder)
        found = CB.ChordFor(lua.table_from(chords), game.shown(shoulder), lambda bar: game.level(bar))
        got = found[0].setting if found else None
        if got != want:
            failures.append(f"{what}: ChordFor {shoulder} gave {got}, wanted {want}")
        if not game.shown(shoulder):
            continue  # the shoulder's keys are bound only while its bar is shown
        for i in range(1, 9):
            click, attrs = build_fire(chords, i, game, slots, macros)
            _, log = click(True)
            text = attrs["macrotext"]
            if want is None:
                ok = text == "pass" and not log
            else:
                kind = "macro:" if macros.get(want) else "chord:"
                ok = text == kind + want and log == [f"{want}:cb-press:{i}"]
            if not ok:
                failures.append(f"{what}: key {i} on {shoulder} gave {text} {log}, wanted {want}")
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
    slots = {c.setting: 1000 + 10 * n for n, c in enumerate(CHORDS)}
    for mask in range(1 << len(CHORDS)):
        on = [c for n, c in enumerate(CHORDS) if mask >> n & 1]
        for in_form in (False, True):
            for k in range(1, 5):
                for order in itertools.permutations(BUTTONS, k):
                    game = Game(in_form)
                    for b in order:
                        game.press(b)
                    check_press(on, game, {}, slots, failures, f"on={[c.setting for c in on]} form={in_form} pressed {order}")
                    if failures:
                        return failures
    # letting go: random walks of presses and releases
    for run in range(runs):
        on = [c for c in CHORDS if rng.random() < 0.5]
        game = Game(rng.random() < 0.5)
        steps = []
        for _ in range(12):
            b = rng.choice(BUTTONS)
            (game.release if b in game.down else game.press)(b)
            steps.append(("-" if b not in game.down else "+") + b)
            check_press(on, game, {}, slots, failures, f"run {run} {steps}")
            if failures:
                return failures
    return failures


def macros_run():
    failures = []
    slots = {c.setting: 1000 + 10 * n for n, c in enumerate(CHORDS)}
    game = Game(False)
    for b in ("L1", "R2"):
        game.press(b)
    left_cross = [c for c in CHORDS if c.setting == "leftCross"][0]
    macros = {"leftCross": True, "slots": {slots["leftCross"] + 2}}
    click, attrs = build_fire([left_cross], 3, game, slots, macros)
    click(True)
    if attrs["macrotext"] != "macro:leftCross":
        failures.append(f"a macro slot cast {attrs['macrotext']}")
    return failures


def layouts(rng, runs):
    failures = []
    sources = lua_list(CB.SOURCES)
    ids = [s.id for s in sources]
    ranges = [(s.first, s.first + 7) for s in sources]
    for (a0, a1), (b0, b1) in itertools.combinations(ranges, 2):
        if a0 <= b1 and b0 <= a1:
            failures.append(f"sources overlap: {a0}-{a1} and {b0}-{b1}")
    for a0, a1 in ranges:
        if a0 <= 12 or (a0 <= 144 and a1 >= 73):
            failures.append(f"source {a0}-{a1} is on the main bar or a form/vehicle page")
    rows = lua_list(CB.Rows())
    for run in range(runs):
        db = lua.table()
        for row in rows:
            if row.setting != "extras" and rng.random() < 0.5:
                db[row.setting] = rng.random() < 0.5
            if rng.random() < 0.6:
                db[CB.SlotsKey(row)] = rng.choice(ids + ["nonsense"])
        placed, clashes = CB.Layout(db)
        clashed = set(r.setting for r in lua_list(clashes))
        taken = {}
        for row in rows:
            if not CB.Enabled(db, row):
                if placed[row] is not None or row.setting in clashed:
                    failures.append(f"run {run}: {row.setting} is off but placed or clashed")
                continue
            want = db[CB.SlotsKey(row)] or row.source
            if placed[row] is not None:
                if placed[row].id != want or want in taken:
                    failures.append(f"run {run}: {row.setting} placed on {placed[row].id}, wanted {want}, taken by {taken.get(want)}")
                taken[want] = row.setting
            elif row.setting not in clashed:
                failures.append(f"run {run}: {row.setting} neither placed nor clashed")
            elif want in ids and want not in taken:
                failures.append(f"run {run}: {row.setting} clashed on a free source {want}")
        if clashed:
            continue
        # 4: any offered choice keeps it clash-free
        row = rng.choice(rows)
        for source in lua_list(CB.Choices(db, row)):
            before = db[CB.SlotsKey(row)]
            db[CB.SlotsKey(row)] = source.id
            if len(lua_list(CB.Layout(db)[1])) != 0:
                failures.append(f"run {run}: choosing {source.id} for {row.setting} made a clash")
            db[CB.SlotsKey(row)] = before
        if failures:
            return failures
    return failures


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
    results = {"presses": presses(rng, runs), "macros": macros_run(), "layouts": layouts(rng, runs)}
    bad = False
    for name, failures in results.items():
        print(f"{name}: {'ok' if not failures else 'FAILED'}")
        for f in failures[:5]:
            print("   ", f)
        bad = bad or bool(failures)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
