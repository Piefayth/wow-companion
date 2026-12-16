"""src/items.rs, the one Rust item source (python -I tools/guard.py tools/test_items.py):

- availability witness derivation (tools/item_availability.py) separates observations from definitions;
- the in-game pack (addon/WowCompanion_Items): Get finds every item of a made-up pack by halving its
  long string, first, last and lone ones too, and nothing for an ID between or past them; and finds
  every item of the real pack;
- no other tool answers an item question itself: game.db2_table and `wow-companion items table-path`
  refuse any Item* table, and no file under tools/, src/ or crates/ other than src/items* and this
  test may read DBCache, ItemProbe, or hotfixes(.

The census, DBD layout decoder, DBCache.bin hotfix reader, CASC WDC5 stat/armor/damage/set resolver,
compare, and full field-by-field oracle live in src/items.rs (`cargo test --bin wow-companion items::tests`).
"""
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import game  # noqa: E402

problems = []


def check(ok, what):
    if not ok:
        problems.append(what)


def pack_reads():
    import luagame
    root = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Items")
    source = open(os.path.join(root, "Items.lua"), encoding="utf-8").read()
    for ids in ([7], [3, 9], [1, 2, 3, 40, 41, 1000, 99999], list(range(5, 400, 7))):
        lua = luagame.runtime()
        lua.execute(source)
        lines = ["%d\tItem %d\t%s\t%d\t%d" % (i, i, "" if i % 2 else str(i % 5), i % 60, 0 if i % 3 else i) for i in ids]
        lua.globals().WowCompanionItems.data = "\n" + "\n".join(lines) + "\n"
        get = lua.globals().WowCompanionItems.Get
        for i in ids:
            got = get(i)
            want = ("Item %d" % i, None if i % 2 else i % 5, i % 60, None if i % 3 else i)
            check(tuple(got) == want, "Get(%d) of %r: %r" % (i, ids, got))
        for i in set(range(0, max(ids) + 3)) - set(ids):
            check(get(i) is None, "Get(%d) of %r: %r, want nothing" % (i, ids, get(i)))
    # Read every packed field, including the zero sentinel for absent icons.
    lua = luagame.runtime()
    lua.execute(source)
    data = open(os.path.join(root, "Data.lua"), encoding="utf-8").read()
    lua.execute(data)
    get = lua.globals().WowCompanionItems.Get
    rows = [line.split("\t") for line in data.splitlines() if "\t" in line]
    check(len(rows) > 20000, "the real pack holds %d items" % len(rows))
    for i, name, quality, level, icon in rows:
        want = (name, int(quality) if quality else None, int(level) if level else None, int(icon) or None)
        check(get(int(i)) == want, "wrong packed fields for item " + i)


def item_tables():
    """Item* tables (any case), unconsumed non-item tables, and path-traversal locales/builds are
    refused by both game.db2_table and `wow-companion items table-path`. Rust is the sole allowlist owner."""
    import json
    import tempfile
    game_src = open(os.path.join(HERE, "game.py"), encoding="utf-8").read()
    check('"SpellReagents"' not in game_src and '"WorldMapOverlayTile"' not in game_src,
          "tools/game.py must not maintain a duplicate allowlist (ask Rust)")
    allowed_out = subprocess.run([game.companion(), "items", "allowed-tables"], capture_output=True, text=True)
    check(allowed_out.returncode == 0 and "SpellName" in json.loads(allowed_out.stdout),
          "wow-companion items allowed-tables must return the Rust allowlist")
    for name in ("ItemSparse", "itemsparse", "ITEMSPARSE", "Item", "item", "ItemSearchName", "ItemEffect", "itemeffect", "CreatureDisplayInfo"):
        try:
            game.db2_table(name)
            problems.append("game.db2_table(%r) answered a disallowed table" % name)
        except PermissionError:
            pass
        p = subprocess.run([game.companion(), "items", "table-path", name], capture_output=True, text=True)
        check(p.returncode != 0, "wow-companion items table-path %r must be refused" % name)
    # Locale/build path traversal MUST NOT bypass table restriction even when synthetic ItemSparse.csv exists.
    with tempfile.TemporaryDirectory() as tmp:
        bdir = os.path.join(tmp, "wow-companion", "gamedata", "1.2.3.456")
        os.makedirs(bdir, exist_ok=True)
        open(os.path.join(bdir, "ItemSparse.csv"), "w", encoding="utf-8").write("ID,Display_lang\n1,Secret\n")
        for bad_loc in ("../1.2.3.456/ItemSparse", "..\\1.2.3.456\\ItemSparse", "", "en", "enUS/.."):
            try:
                game.db2_table("SpellName", locale=bad_loc)
                problems.append("game.db2_table('SpellName', locale=%r) must be refused" % bad_loc)
            except PermissionError:
                pass
            env = {**os.environ, "LOCALAPPDATA": tmp}
            p = subprocess.run(
                [game.companion(), "items", "table-path", "SpellName", "--locale", bad_loc, "--build", "1.2.3.456"],
                capture_output=True, text=True, env=env,
            )
            check(p.returncode != 0, "table-path with locale %r must be refused (got %r)" % (bad_loc, p.stdout))
        for bad_build in ("../1.2.3.456", "1.2.3", ""):
            p = subprocess.run(
                [game.companion(), "items", "table-path", "SpellName", "--build", bad_build],
                capture_output=True, text=True,
            )
            check(p.returncode != 0, "table-path with build %r must be refused" % bad_build)
        # Standalone Python MUST NOT trust WC_GAMEDATA_ALLOWED / WC_GAMEDATA_DIR from environment.
        spoof_env = {
            **os.environ,
            "WC_GAMEDATA_ALLOWED": json.dumps(["ItemSparse", "itemsparse", "ITEMSPARSE"]),
            "WC_GAMEDATA_DIR": bdir,
            "WC_GAMEDATA_BUILD": "1.2.3.456",
        }
        spoof_env.pop("WOW_COMPANION_TOOL", None)
        probe_py = (
            "import sys; sys.path.insert(0, %r); import game\n"
            "for n in ('ItemSparse', 'itemsparse', 'ITEMSPARSE'):\n"
            "    try:\n"
            "        game.db2_table(n)\n"
            "        sys.exit('allowed ' + n)\n"
            "    except PermissionError:\n"
            "        pass\n"
        ) % HERE
        sp = subprocess.run([sys.executable, "-I", "-c", probe_py], capture_output=True, text=True, env=spoof_env)
        check(sp.returncode == 0, "standalone Python trusted WC_GAMEDATA_ALLOWED: %s %s" % (sp.stdout, sp.stderr))


# Item raw sources (DBCache, ItemProbe, hotfixes, Item*.csv): owned by src/items alone.
OWN = re.compile(r"DBCache|ItemProbe|hotfixes\(|ItemSparse\.csv|\bItem\.csv|ItemEffect\.csv|ItemXItemEffect\.csv", re.I)
ALLOWED = {
    os.path.join("src", "items.rs"),
    os.path.join("src", "items", "dbd.rs"),
    os.path.join("src", "items", "probe.rs"),
    os.path.join("tools", "test_items.py"),
}


def no_other_source():
    root = os.path.dirname(HERE)
    for top in ("tools", "src", "crates"):
        for base, dirs, files in os.walk(os.path.join(root, top)):
            dirs[:] = [d for d in dirs if d not in ("__pycache__", "target")]
            for f in files:
                path = os.path.join(base, f)
                if not f.endswith((".py", ".rs", ".lua")) or os.path.relpath(path, root) in ALLOWED:
                    continue
                for n, line in enumerate(open(path, encoding="utf-8", errors="replace"), 1):
                    if OWN.search(line):
                        problems.append("%s:%d reads item raw sources (ask src/items.rs): %s"
                                        % (os.path.relpath(path, root), n, line.strip()[:120]))


def availability():
    import item_availability
    check(not hasattr(item_availability, "decode_status"), "Python must not own a parallel Availability decoder")
    r = item_availability.derive({10: {"observed:ah": "listing"}}, {1: {"spell": 22, "makes": [(11, 2)]}})
    check(r[10] == {"observed:ah": "listing"}, "market record is not a crafting witness")
    check(set(r[11]) == {"defined:recipe"}, "recipe is not a live observation")
    check(21409 not in r, "no item-specific phase verdict without evidence")


availability()
item_tables()
pack_reads()
no_other_source()
for p in problems:
    print("FAIL", p)
print("items: %d problems" % len(problems))
sys.exit(1 if problems else 0)
