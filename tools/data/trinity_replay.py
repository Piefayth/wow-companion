"""The Forever TrinityCore world's tables we read, each row with the file that last wrote it.

The world as the server has it is the release's dump plus every sql/custom/world file the dump's
`updates` table does not name, in name order (the server's updater's order on a database set up
from the release). Both run in SQLite (trinity_sql.py):

  served: the dump, then those later files, triggers recording each tracked row's writer;
  before: the files the dump names, in name order, from empty tracked tables (the 2026-09-27
          baseline writes each of them whole) and every other table as the dump holds it; a
          tracked row of the dump the replay reproduces exactly takes its writer from there, one
          it does not is written by "a file before the release, which one not known".

A row's `marked` says a file naming Wowhead or Questie (trinity_pack.tainted_files) ever wrote it.
A dump row the before-replay could not reproduce cannot say which files wrote it: it counts as
marked when any marked file before the release wrote its table at all (it may be one of theirs),
so nothing of theirs is let through by a row the replay could not account for.

    python -I tools/data/trinity_replay.py      replay (cached), print counts and refusals
"""
import os
import pickle
import shutil
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import trinity  # noqa: E402
import trinity_sql as S  # noqa: E402

VERSION = 4


def base_db():
    """The release's dump in SQLite, built once; its path and the dump's applied files."""
    path = os.path.join(trinity.home(), "world.sqlite")
    meta = path + ".applied"
    if not (os.path.exists(path) and os.path.exists(meta)):
        tmp = path + ".part"
        if os.path.exists(tmp):
            os.remove(tmp)
        w = S.World(tmp)
        applied = S.load_dump(w, trinity.world_sql())
        w.db.close()
        with open(meta + ".part", "w", encoding="utf-8") as f:
            f.write("\n".join(applied))
        os.replace(tmp, path)
        os.replace(meta + ".part", meta)
    with open(meta, encoding="utf-8") as f:
        return path, set(f.read().split("\n"))


def opened(path, copy):
    out = os.path.join(trinity.home(), copy)
    shutil.copyfile(path, out)
    w = S.World(out)
    w.read_tables()
    return w


def replay(w, names, marked, quiet=True, wrote=None):
    """Run names' statements on w; wrote, a set, gains each tracked table a marked file writes."""
    t0 = time.time()
    for n, name in enumerate(names):
        if not quiet and n % 100 == 0:
            print(f"  {n}/{len(names)} files, {time.time() - t0:.0f} s", flush=True)
        taint = name in marked
        for line, body in S.statements(trinity.custom_text(name)):
            w.writer(f"{name}:{line}", taint)
            w.apply(body, (name, line))
            if taint and wrote is not None:
                t = S.writes_tracked(body)
                if t:
                    wrote.add(t)
    w.db.commit()


def run(quiet=False, marked=None):
    cache = os.path.join(trinity.home(), f"replay-{VERSION}.pickle")
    if os.path.exists(cache):
        with open(cache, "rb") as f:
            return pickle.load(f)
    t0 = time.time()
    path, applied = base_db()
    if not quiet:
        print(f"dump in SQLite: {time.time() - t0:.0f} s")
    files = [n for n, _ in trinity.custom_files()]
    early = [n for n in files if n in applied]
    late = [n for n in files if n not in applied]
    if marked is None:
        import trinity_pack
        marked = trinity_pack.tainted_files(files)
    # before: the files the dump names, from empty tracked tables
    before = opened(path, "before.sqlite")
    for t in S.TRACKED:
        if t in before.tables and t != "gameobject_template":
            before.db.execute(f'DELETE FROM "{t}"')
    before.track()
    marked_tables = set()
    replay(before, early, marked, quiet, marked_tables)
    refused_before = before.refused
    if not quiet:
        print(f"before-release replay: {time.time() - t0:.0f} s")
    served = opened(path, "served.sqlite")
    dump_rows, keys = {}, {}
    for t in S.TRACKED:
        if t == "gameobject_template":
            continue
        dump_rows[t] = {served.keytext(t, r): r for r in served.db.execute(f'SELECT * FROM "{t}"')}
    # dump rows the before-replay reproduces take its writer
    origin = {}
    for t, rows in dump_rows.items():
        prov = before.provenance(t)
        got = {before.keytext(t, r): r for r in before.db.execute(f'SELECT * FROM "{t}"')}
        o = {}
        for k, row in rows.items():
            other = got.get(k)
            if other is not None and _same(row, other) and k in prov:
                o[k] = prov[k]
            else:
                o[k] = ("release", 1 if t in marked_tables else 0)
        origin[t] = o
    before.db.close()
    # served: the dump, then the later files; seeded with the before writers so an UPDATE keeps
    # an earlier mark
    served.track()
    for t, o in origin.items():
        served.db.executemany("INSERT OR REPLACE INTO _prov VALUES (?, ?, ?, ?)",
                              ((t, k, w, 1 if m else 0) for k, (w, m) in o.items()))
    replay(served, late, marked, quiet)
    out = {"late": late, "early": early, "marked": sorted(marked), "refused": served.refused, "refused_before": refused_before,
           "tables": {}}
    for t in S.TRACKED:
        cols, key = served.tables[t]
        prov = served.provenance(t) if t != "gameobject_template" else {}
        rows = []
        for r in served.db.execute(f'SELECT * FROM "{t}"'):
            k = served.keytext(t, r)
            w, m = prov.get(k, ("release", 0))
            rows.append((r, w, m))
        out["tables"][t] = (cols, key, rows)
    out["unreproduced"] = {t: sum(1 for w, _ in o.values() if w == "release") for t, o in origin.items()}
    out["marked_tables"] = sorted(marked_tables)
    served.db.close()
    for f in ("before.sqlite", "served.sqlite"):
        os.remove(os.path.join(trinity.home(), f))
    with open(cache, "wb") as f:
        pickle.dump(out, f, protocol=pickle.HIGHEST_PROTOCOL)
    if not quiet:
        print(f"done: {time.time() - t0:.0f} s")
    return out


def _same(a, b):
    for x, y in zip(a, b):
        if isinstance(x, float) or isinstance(y, float):
            try:
                if "%.6g" % float(x) != "%.6g" % float(y):
                    return False
            except (TypeError, ValueError):
                return False
        elif x != y:
            if x is None or y is None or str(x) != str(y):
                return False
    return True


def main():
    r = run()
    print(f"files: {len(r['early'])} in the release, {len(r['late'])} after it; {len(r['marked'])} name Wowhead or Questie")
    print(f"tables a marked file wrote before the release: {r['marked_tables']}")
    for t, (cols, key, rows) in r["tables"].items():
        print(f"  {t}: {len(rows)} rows; not reproduced before the release: {r['unreproduced'].get(t, '-')};"
              f" marked {sum(1 for _, _, m in rows if m)}")
    print(f"statements on tracked tables SQLite refused before the release: {len(r['refused_before'])}")
    for x in r["refused_before"][:20]:
        print("  ", x[:4], x[4][:100].replace("\n", " "))
    print(f"statements on tracked tables SQLite refused after the release: {len(r['refused'])}")
    for x in r["refused"][:40]:
        print("  ", x[:4], x[4][:100].replace("\n", " "))


if __name__ == "__main__":
    main()
