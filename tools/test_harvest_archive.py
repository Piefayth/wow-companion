"""A journal whose save has dropped its copied chunks, rebuilt offline, must match an independent, complete cold fold.

Pass the characterization suite's private saves-cp file and generated Archive.lua
to also compare a real journal snapshot. Report only aggregate counts.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest import TestCase
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import harvest  # noqa: E402
from wowsim import native  # noqa: E402
from lupa import lua51  # noqa: E402
from wowsim.compendium import H, MAP, W, inputs, literal, to_lua, world  # noqa: E402
from wowsim.compendium import snapshot as plain  # noqa: E402

INSTALL = "A"  # the install the simulated journal's session headers name


def manifest(lua, model, chunks):
    """The manifest the game's Journal.lua keeps for these closed chunks (Model.lua's Commit)."""
    m = lua.table_from({"install": INSTALL, "generation": "g1", "cut": 0, "bytes": 0})
    m.roots = lua.table()
    for n, text in enumerate(chunks, 1):
        model.Commit(m, n, len(text.encode()), model.Digest(text))
    return plain(m)


def compare_items(cold, archive):
    lua = world(0, [], start=False)
    lua.execute(cold.read_bytes(), name="@cold.lua")
    lua.execute(archive.read_bytes(), name="@Archive.lua")
    before, after = lua.execute("""
        local function decode(cp)
            assert(cp.format == K.FORMAT)
            return K.UnpackDir("book.items", cp.blocks["book.items"], cp.cut)
        end
        local a,b = HarvestChecklistDB.checkpoint, HarvestArchiveDB
        assert(a.cut == b.cut and a.root == b.root and a.install == b.install and a.generation == b.generation)
        return decode(a), decode(b)
    """)
    before, after = plain(before), plain(after)
    for label, items in (("Cold fold", before), ("Rebuilt", after)):
        loot = sum(len(row.get("loot", {})) for row in items.values())
        opened = sum("opened" in row for row in items.values())
        print(f"{label} items={len(items)} loot={loot} opened={opened}")
    assert before and before == after, "archive differs from the complete item directory"


def main():
    seed = 20261214
    lua = lua51.LuaRuntime()
    model = lua.execute((HERE.parent / "addon/Harvest/Model.lua").read_bytes())
    planted, = inputs(seed, plant=True)
    head = planted.partition("\n")[0]

    def chunk(*rows):
        lines = [model.Line(to_lua(lua, row), i) for i, row in enumerate(rows, 1)]
        return "\n".join([head, *lines, f"{len(rows)} count"])

    chunks = [
        planted + "\n" + planted.rpartition("\n")[2].partition(" ")[0] + " count",
        chunk(dict(kind="loot", window="kill", src="npc", id=7, items={5001: 1}),
              dict(kind="loot", window="fish", map=MAP, items={5002: 2}),
              dict(kind="container", id=5003, items={5004: 1}),
              dict(kind="vendor", npc=10, rows=[dict(item=5005)]),
              dict(kind="vendor", npc=10, rows=[dict(item=5006)]),
              dict(kind="loot", window="herb", src="object", id=31, items={5007: 1}),
              dict(kind="loot", window="object", src="object", id=32, items={5001: 1})),
    ]
    cut = len(chunks)
    all_chunks = chunks + [chunk(dict(kind="container", id=5008, items={5001: 1}))]
    m = manifest(lua, model, all_chunks)
    full = world(seed, all_chunks, manifest=m)
    expected = plain(full.globals().HarvestChecklistDB.checkpoint)
    full.execute("""
        local items = unpackFold(HarvestChecklistDB.checkpoint).book.items
        for id=5001,5008 do assert(items[id],id) end
        assert(items[5003].opened and items[5004].loot and items[5005].vendors)
        local n = 0
        for _ in pairs(items[5001].loot) do n = n+1 end
        assert(n == 3)
    """)

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        accounts = root / "WTF" / "Account"
        sv_path = accounts / "First" / "SavedVariables" / "Harvest.lua"
        sv_path.parent.mkdir(parents=True)
        link = sv_path.with_name("WowCompanion_Link.lua")
        other = accounts / "Second" / "SavedVariables" / link.name
        other.parent.mkdir(parents=True)
        link.touch()
        other.hardlink_to(link)
        with patch.object(harvest.saves.game, "client", return_value=tmp):
            with TestCase().assertRaisesRegex(ValueError, "ambiguous account"):
                harvest.saves.newest("WowCompanion_Link")
        archive = root / "harvest" / INSTALL
        addons = root / "AddOns"
        target = addons / "Harvest_Archive"
        target.mkdir(parents=True)
        old = target / "Init.lua"
        old.write_text("HarvestArchiveDB = {format=18}")
        save = "HarvestDB = " + literal(dict(install=INSTALL, seq=len(all_chunks), on=True,
                                              chunks={cut+1: all_chunks[-1]}, manifest=m))
        sv_path.write_text(save)
        archive.mkdir(parents=True)
        for n, text in enumerate(chunks, 1):
            (archive / f"{n}.txt").write_bytes(text.encode())

        # Give both hosts the same synthetic map dimensions.
        binary = native.executable()
        version, build = full.eval("GetBuildInfo()")[:2]
        gd = root / "gamedata" / f"{version}.{build}"
        gd.mkdir(parents=True)
        (gd / "UiMap.csv").write_text(f"Name_lang,ID,ParentUiMapID,Type\nTest Zone,{MAP},1,3\n")
        (gd / "UiMapAssignment.csv").write_text(
            "UiMin_0,UiMin_1,UiMax_0,UiMax_1,Region_0,Region_1,Region_3,Region_4,UiMapID,OrderIndex,MapID\n"
            f"0,0,1,1,0,0,{H},{W},{MAP},0,0\n"
        )

        def run(mode, ok=True):
            p = subprocess.run([binary, "harvest-archive", mode, root, addons, sv_path, f"{version}.{build}"],
                               capture_output=True, text=True, env=dict(os.environ, WOWSIM_ADDONS=str(native.ROOT / "addon")))
            assert (p.returncode == 0) == ok, p.stderr
            return p.stdout if ok else p.stderr

        listed = sorted(root.rglob("*"))
        assert f"copied_through={cut}" in run("status")
        assert sorted(root.rglob("*")) == listed
        first = archive / "1.txt"
        first.write_bytes(chunks[0].replace("character=c1", "character=c2").encode())
        assert "digest mismatch" in run("build", False) and old.is_file()
        first.write_bytes(chunks[0].encode())
        assert f"cut={cut}," in run("build")
        assert not old.exists() and sv_path.read_text() == save
        assert "LoadOnDemand" not in (target / "Harvest_Archive.toc").read_text()
        prefix = plain(world(seed, chunks, manifest=m).globals().HarvestChecklistDB.checkpoint)
        cold = root / "cold.lua"
        cold.write_text("HarvestChecklistDB = " + literal({"checkpoint": prefix}), encoding="utf-8")
        compare_items(cold, target / "Archive.lua")
        with patch.object(harvest.saves.game, "client", return_value=tmp), \
                patch.object(harvest, "store", return_value=str(archive)):
            pruned = harvest.Journal()
            pruned.refresh()
            assert list(pruned.chunks.values()) == all_chunks and pruned.copied_through == cut

        # The game drops each chunk the checkpoint covers once copied, and the manifest's roots before the
        # first still needed (Journal.lua's H.Covered): the copies and the kept roots still prove the journal.
        trimmed = dict(m, roots={n: r for n, r in m["roots"].items() if n >= cut})
        sv_path.write_text("HarvestDB = " + literal(dict(install=INSTALL, seq=len(all_chunks), on=True,
                                                          chunks={cut+1: all_chunks[-1]}, manifest=trimmed)))
        assert f"cut={cut}," in run("build")
        with patch.object(harvest.saves.game, "client", return_value=tmp), \
                patch.object(harvest, "store", return_value=str(archive)):
            dropped = harvest.Journal()
            dropped.refresh()
            assert list(dropped.chunks.values()) == all_chunks and dropped.copied_through == cut
        first.unlink()
        assert "missing chunk 1" in run("build", False)
        first.write_bytes(chunks[0].encode())
        sv_path.write_text(save)

        # The archive alone and the checkpoint after replaying a live suffix
        # must each preserve the entire fold, including every item field.
        for end in (cut, len(all_chunks)):
            lua = world(seed, [], manifest=m, start=False)
            lua.execute((target / "Archive.lua").read_bytes())
            g = lua.globals()
            g.HarvestDB.seq = end
            if end > cut:
                g.HarvestDB.chunks = lua.table_from(pruned.db["chunks"])
                reference = expected
            else:
                reference = prefix
            g.EXPECTED = lua.table_from(reference, recursive=True)
            lua.execute(f"""
                HarvestChecklistDB.checkpoint = {{format=C.Checkpoint.FORMAT-1}}
                C.journal.before = HarvestDB.seq
                C.Read()
                finish()
                assert(C.LoadLog.read.restored == {cut} and C.LoadLog.read.restoredFrom == "archive")
                assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
                compare(EXPECTED)
            """)

        # Reloading before the offline rebuild cannot replace a pruned checkpoint
        # with the suffix, or mistake either obsolete cache for the journal.
        lua = world(seed, [], manifest=pruned.db["manifest"], start=False)
        lua.globals().HarvestDB.seq = len(all_chunks)
        lua.globals().HarvestDB.chunks = lua.table_from(harvest.numbered(pruned.db["chunks"]))
        lua.execute("""
            local original = {format=19}
            HarvestChecklistDB.checkpoint = original
            HarvestArchiveDB = {format=18, blocks={}}
            local problems = 0
            WC.Problem = function() problems = problems + 1 end
            C.journal.before = HarvestDB.seq
            C.Read()
            finish()
            assert(problems == 1 and C.LoadLog.read.missing == HarvestDB.seq - 1)
            assert(not C.LoadLog.read.restored and HarvestChecklistDB.checkpoint == original)
        """)

    print(f"test_harvest_archive: ok (cut={cut}, pruned={cut}, delta=1, all directories equal)")


if __name__ == "__main__":
    main()
    if sys.argv[1:]:
        compare_items(*map(Path, sys.argv[1:]))
