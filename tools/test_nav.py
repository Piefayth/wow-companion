"""Property tests for the Compendium's stack of places (addon/WowCompanion/Nav.lua).

    python -I tools/test_nav.py [runs] [seed]      (needs `pip install lupa`)

Under Lua 5.1, as the game's. For random walks of pushes, pops and pops to a crumb, against a model
of a stack written here:
  1. the stack is the model's: a push of a place already on it pops back to it (never a place held
     twice, so it is never longer than the places visited), else adds it on top; a pop at Home
     pops nothing; PopTo keeps the entries up to it; Reset leaves Home alone
  2. each entry keeps its memory (filter, cursor, row, scroll) while it is under the top and when it
     is popped back to; a place pushed anew starts at its top (row 1, scroll 0, no cursor)
  3. Under is the entry under the top (nil at Home): the back prompt's name
  4. Fold keeps every crumb when they fit; else the first and the current always, the parent while
     the first, a fold and the parent and current fit; each crumb pops to its own index; the fold's
     crumb pops to none and says how many crumbs it holds ("2 more", never an ellipsis)
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402, F401
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
from lupa import lua51  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(1 << 30)
    rnd = random.Random(seed)
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("WC = {}")
    with open(os.path.join(ROOT, "addon", "WowCompanion", "Nav.lua"), encoding="utf-8") as f:
        lua.execute(f.read())
    N = lua.eval("WC.Nav")
    problems = []
    places = ["home"] + ["p%d" % i for i in range(12)]
    for run in range(runs):
        nav = N.New(lua.table_from({"id": "home"}))
        model = ["home"]
        memory = {}  # place id -> (filter, cursor, row, scroll) as written while it was on the stack
        for step in range(rnd.randrange(1, 60)):
            op = rnd.random()
            if op < 0.5:
                pid = rnd.choice(places[1:])
                top = nav.Push(nav, lua.table_from({"id": pid}))
                if pid in model:
                    del model[model.index(pid) + 1:]
                else:
                    model.append(pid)
                    memory.pop(pid, None)
                    if top.row != 1 or top.scroll != 0 or top.cursor is not None:
                        problems.append("run %d: %s pushed anew not at its top" % (run, pid))
            elif op < 0.75:
                top = nav.Pop(nav)
                if len(model) == 1:
                    if top is not None:
                        problems.append("run %d: a pop at Home popped" % run)
                else:
                    gone = model.pop()
                    memory.pop(gone, None)
            elif op < 0.85:
                i = rnd.randrange(1, len(model) + 1)
                nav.PopTo(nav, i)
                for gone in model[i:]:
                    memory.pop(gone, None)
                del model[i:]
            elif op < 0.9:
                nav.Reset(nav)
                for gone in model[1:]:
                    memory.pop(gone, None)
                del model[1:]
            else:
                # the page writes the top's memory
                top = nav.Top(nav)
                mem = (rnd.choice(["all", "vendor", None]), rnd.choice(["npc:1", "npc:2", None]), rnd.randrange(1, 9), rnd.randrange(0, 300))
                top.filter, top.cursor, top.row, top.scroll = mem
                memory[model[-1]] = mem
            ids = [nav.Entry(nav, i).place.id for i in range(1, nav.Depth(nav) + 1)]
            if ids != model:
                problems.append("run %d step %d: stack %s, model %s" % (run, step, ids, model))
                break
            if len(set(ids)) != len(ids):
                problems.append("run %d: a place held twice %s" % (run, ids))
            under = nav.Under(nav)
            if (under is None) != (len(model) == 1) or (under is not None and under.place.id != model[-2]):
                problems.append("run %d: Under is not the entry under the top" % run)
            for i, pid in enumerate(model):
                if pid in memory:
                    e = nav.Entry(nav, i + 1)
                    if (e.filter, e.cursor, e.row, e.scroll) != memory[pid]:
                        problems.append("run %d: %s's memory lost" % (run, pid))
        # the trail's fold, against widths a crumb's letters
        n = rnd.randrange(1, 8)
        names = ["crumb%d%s" % (i, "x" * rnd.randrange(0, 12)) for i in range(n)]
        room = rnd.randrange(10, 120)
        fits = lambda texts: sum(len(t) + 3 for t in texts.values()) <= room
        crumbs = N.Fold(lua.table_from(names), fits)
        got = [(crumbs[i].text, crumbs[i].at) for i in range(1, len(crumbs) + 1)]
        whole = [(names[i], i + 1) for i in range(n)]
        if sum(len(t) + 3 for t in names) <= room or n <= 2:
            if got != whole:
                problems.append("fold %s in %d: %s, all fit" % (names, room, got))
        else:
            if got[0] != whole[0] or got[-1] != whole[-1]:
                problems.append("fold %s: first or current lost: %s" % (names, got))
            if n > 3:
                four = [names[0], "%d more" % (n - 3), names[-2], names[-1]]
                want = [whole[0], ("%d more" % (n - 3), None), whole[-2], whole[-1]] if sum(len(t) + 3 for t in four) <= room else [whole[0], ("%d more" % (n - 2), None), whole[-1]]
                if got != want:
                    problems.append("fold %s in %d: %s, wanted %s" % (names, room, got, want))
    for p in problems[:20]:
        print(p)
    print("%d runs, seed %d: %s" % (runs, seed, "ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
