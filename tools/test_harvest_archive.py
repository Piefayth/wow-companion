"""End-to-end offline tests for Harvest_Archive compilation, Harvest.lua pruning, and delta restore:
the pruned save reads back, with the companion's copies, as the same journal (tools/harvest.py)."""
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import harvest  # noqa: E402
import harvest_archive as ha  # noqa: E402
from lupa import lua51  # noqa: E402
from wowsim.compendium import inputs, world  # noqa: E402
from wowsim.compendium import snapshot as plain  # noqa: E402

INSTALL = "A"  # the install the simulated journal's session headers name


def manifest(chunks):
    """The manifest the game's Journal.lua keeps for these closed chunks (Model.lua's Commit)."""
    lua = lua51.LuaRuntime()
    lua.execute("Harvest = {}")
    M = lua.execute((HERE.parent / "addon/Harvest/Model.lua").read_bytes())
    m = lua.table_from({"install": INSTALL, "generation": "g1", "cut": 0, "bytes": 0})
    m.roots = lua.table()
    for n, text in enumerate(chunks, 1):
        M.Commit(m, n, len(text.encode()), M.Digest(text))
    return {"install": m.install, "generation": m.generation, "cut": int(m.cut), "bytes": int(m.bytes),
            "root": int(m.root), "roots": {n: int(m.roots[n]) for n in range(1, len(chunks) + 1)}}


def main():
    seed = 20261214
    # each chunk closed as Journal.lua closes one: its counts its last line
    chunks = [text + "\n" + text.rpartition("\n")[2].split(" ", 1)[0] + " count" for text in inputs(seed, plant=True)]
    # one more chunk past the archive's cut: archive + live delta == the full unpruned fold
    cut = len(chunks)
    all_chunks = chunks + [chunks[0].partition("\n")[0] + "\n0 count"]

    full = world(seed, all_chunks)
    expected = plain(full.globals().HarvestChecklistDB.checkpoint)

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        sv_path = root / "Harvest.lua"
        archive = root / "harvest"
        addons_dir = root / "AddOns"
        backup_dir = root / "backups"
        build_str = "1.60.1.71346"
        sv_path.write_text("HarvestDB = " + ha.lua_serialize({
            "install": INSTALL, "seq": len(all_chunks), "on": True,
            "chunks": {n: text for n, text in enumerate(all_chunks, 1)},
            "manifest": manifest(all_chunks),
        }) + "\n", encoding="utf-8", newline="\n")
        # the companion's copies (src/harvest.rs, their one writer): every chunk but the last, not landed yet
        archive.mkdir()
        for n, text in enumerate(chunks, 1):
            (archive / f"{n}.txt").write_bytes(text.encode())

        with patch.object(harvest.saves, "newest", return_value=str(sv_path)), \
                patch.object(harvest, "store", return_value=str(archive)):
            journal = harvest.Journal()
            journal.refresh()
            before = journal.prefix, journal.chunks
            assert journal.prefix["seq"] == len(all_chunks)

            # --dry-run (the dev MCP tool's status) writes nothing anywhere
            listed = sorted(p.relative_to(root) for p in root.rglob("*"))
            with patch.object(ha.game, "addons", return_value=str(addons_dir)), \
                    patch.object(sys, "argv", ["harvest_archive.py", "--dry-run"]):
                ha.main()
            assert sorted(p.relative_to(root) for p in root.rglob("*")) == listed

            # the copies are read, never written: nothing beside the save lands in the archive
            listed = sorted(p.name for p in archive.iterdir())
            data = {n: text for n, text in journal.chunks.items() if n}
            checkpoint = ha.fold_archive(data, INSTALL, build_str, journal.db["manifest"], cut)
            addon_path = ha.write_archive_addon(checkpoint, addons_dir)
            r1 = ha.verify_archive_loads(addon_path, INSTALL, build_str, journal.db["manifest"], cut)
            assert r1["restored"] == cut and r1["restoredFrom"] == "archive", r1
            assert sorted(p.name for p in archive.iterdir()) == listed

            # a prune past what the companion has copied is refused, the save untouched
            saved = sv_path.read_bytes()
            whole = ha.fold_archive(data, INSTALL, build_str, journal.db["manifest"], cut + 1)
            past = ha.write_archive_addon(whole, root / "AddOns2")
            try:
                ha.prune_harvest_sv(journal, past, backup_dir, cut + 1, allow_running=True)
            except RuntimeError:
                pass
            else:
                raise AssertionError("pruned a chunk the archive has no copy of")
            assert sv_path.read_bytes() == saved

            res = ha.prune_harvest_sv(journal, addon_path, backup_dir, cut, allow_running=True)
            assert res["pruned_chunks"] == cut and res["kept_chunks"] == 1, res
            assert Path(res["backup"]).read_bytes() == saved

            # the pruned save is still the whole journal to every PC reader
            pruned = harvest.Journal()
            pruned.refresh()
            assert sorted(harvest.numbered(pruned.db["chunks"])) == [cut + 1]
            assert (pruned.prefix, pruned.chunks) == before
            assert pruned.db["manifest"] == journal.db["manifest"]

        # a cold Harvest_Checklist (no saved checkpoint) restores 1..cut from Harvest_Archive, folds
        # chunk cut+1 from the save, and matches the unpruned fold bit for bit
        lua = world(seed, [], start=False)
        lua.execute((addon_path / "Init.lua").read_text(encoding="utf-8"))
        for ln in (addon_path / "Harvest_Archive.toc").read_text(encoding="utf-8").splitlines():
            ln = ln.strip()
            if ln.endswith(".lua") and ln != "Init.lua":
                lua.execute((addon_path / ln).read_text(encoding="utf-8"))
        g = lua.globals()
        g.HarvestArchiveDB.build = lua.eval("HarvestChecklist.Game.Build()")
        g.HarvestDB.install = INSTALL
        g.HarvestDB.seq = len(all_chunks)
        g.HarvestDB.manifest = lua.table_from(pruned.db["manifest"], recursive=True)
        g.HarvestDB.chunks = lua.table_from(harvest.numbered(pruned.db["chunks"]))
        g.EXPECTED = lua.table_from(expected, recursive=True)
        lua.execute(
            f"""
            C.journal.before = HarvestDB.seq
            C.Read()
            finish()
            assert(C.LoadLog.read.restored == {cut}, "expected restore at cut: " .. tostring(C.LoadLog.read.restored))
            assert(C.LoadLog.read.restoredFrom == "archive", "expected archive restore")
            compare(EXPECTED)
            """
        )

    print(f"test_harvest_archive: ok (cut={cut}, pruned={res['pruned_chunks']}, delta=1, read back as the same journal)")


if __name__ == "__main__":
    main()
