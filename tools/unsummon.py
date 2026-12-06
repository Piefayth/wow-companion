"""The PC's copies of Harvest's chunks (src/harvest.rs: %LOCALAPPDATA%\\wow-companion\\harvest\\
<install>\\<n>.txt) cleaned as the game cleans its save at load: Model.lua's Unsummon, the
very function, run here through lupa over each install's copies, which every record of
player summons leaves (addon/Harvest/Summons.lua). Prints what each install lost,
by creature; a second run removes nothing. A chunk the save had not yet cleaned when it was
copied (closed before the game first loaded the step) is cleaned by running this after.

    python -I tools/unsummon.py

Deleted with Summons.lua and Unsummon (docs/PLAN.md).
"""
import glob
import os
import sys

from lupa import luajit21
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

HERE = os.path.dirname(os.path.abspath(__file__))
HARVEST = os.path.join(HERE, "..", "addon", "Harvest")
STORE = os.path.join(os.environ.get("LOCALAPPDATA", "."), "wow-companion", "harvest")


def lua():
    rt = luajit21.LuaRuntime(unpack_returned_tuples=True)
    rt.execute("Harvest = {}")
    model = rt.execute(open(os.path.join(HARVEST, "Model.lua"), encoding="utf-8").read())
    rt.execute(open(os.path.join(HARVEST, "Summons.lua"), encoding="utf-8").read())
    return rt, model


def clean(folder, rt, model):
    """{npc: lines removed} for one install's copies, the changed files rewritten (beside,
    then renamed over)."""
    paths = {int(os.path.basename(p)[:-4]): p for p in glob.glob(os.path.join(folder, "*.txt"))}
    texts = {n: open(p, encoding="utf-8", newline="").read() for n, p in paths.items()}
    chunks = rt.table_from(texts)
    gone = model.Unsummon(chunks, rt.globals().Harvest.Summons)
    for n, p in paths.items():
        text = chunks[n]
        if text != texts[n]:
            with open(p + ".part", "w", encoding="utf-8", newline="") as f:
                f.write(text)
            os.replace(p + ".part", p)
    return {int(k): int(v) for k, v in gone.items()}


def main():
    rt, model = lua()
    for folder in sorted(glob.glob(os.path.join(STORE, "*"))):
        if os.path.isdir(folder):
            gone = clean(folder, rt, model)
            print(os.path.basename(folder), sum(gone.values()), "lines", dict(sorted(gone.items())))


if __name__ == "__main__":
    sys.exit(main())
