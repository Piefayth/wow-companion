"""End-to-end offline tests for Harvest_Archive compilation, Harvest.lua pruning, and delta restore."""
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import harvest_archive as ha  # noqa: E402
from harness_compendium import inputs, world  # noqa: E402
from harness_checklist import snapshot as plain  # noqa: E402


def main():
    seed = 20261214
    chunks = inputs(seed, plant=True)
    # Add one extra delta chunk after the archive cut so we prove archive + live delta == full unpruned fold!
    cut = len(chunks)
    delta_line = chunks[0].splitlines()[0]
    all_chunks = chunks + [delta_line]

    # Ground truth: unpruned full fold of all_chunks
    full = world(seed, all_chunks)
    expected = plain(full.globals().HarvestChecklistDB.checkpoint)

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        sv_path = root / "Harvest.lua"
        archive_root = root / "harvest"
        addons_dir = root / "AddOns"
        backup_dir = root / "backups"

        install = "testinstall01"
        build_str = "1.60.1.71346"
        sv_db = {
            "install": install,
            "seq": len(all_chunks),
            "on": True,
            "chunks": {i + 1: text for i, text in enumerate(all_chunks)},
        }
        sv_path.write_text("HarvestDB = " + ha.lua_serialize(sv_db) + "\n", encoding="utf-8")

        # 1. Sync chunks to archive dir and compile Harvest_Archive up to `cut`
        got_install, max_seq, disk_chunks = ha.sync_chunks_to_archive(ha.read_harvest_sv(sv_path), archive_root)
        assert got_install == install and max_seq == len(all_chunks) and len(disk_chunks) == len(all_chunks)

        checkpoint, manifest = ha.fold_archive(disk_chunks, install, build_str, None, cut)
        addon_path = ha.write_archive_addon(checkpoint, addons_dir)
        assert (addon_path / "Harvest_Archive.toc").is_file()
        assert (addon_path / "Init.lua").is_file()

        # 2. Verify Harvest_Archive restores cut cleanly by itself
        r1 = ha.verify_archive_loads(addon_path, install, build_str, manifest, cut)
        assert r1["restored"] == cut and r1["restoredFrom"] == "archive", r1

        # 3. Prune chunks 1..cut from Harvest.lua (keeping chunk cut+1)
        res = ha.prune_harvest_sv(
            sv_path, archive_root, addon_path, backup_dir, cut, manifest, allow_running=True
        )
        assert res["pruned_chunks"] == cut and res["kept_chunks"] == 1, res
        assert Path(res["backup"]).is_file(), res
        pruned_db = ha.read_harvest_sv(sv_path)
        assert list(pruned_db["chunks"].keys()) == [cut + 1], pruned_db["chunks"].keys()
        assert pruned_db["manifest"]["archivedCut"] == cut

        # 4. Verify cold Harvest_Checklist (no saved checkpoint!) restores 1..cut from Harvest_Archive,
        #    folds delta chunk cut+1, and matches the unpruned full fold bit-for-bit!
        lua = world(seed, [], start=False)
        lua.execute((addon_path / "Init.lua").read_text(encoding="utf-8"))
        for ln in (addon_path / "Harvest_Archive.toc").read_text(encoding="utf-8").splitlines():
            ln = ln.strip()
            if ln.endswith(".lua") and ln != "Init.lua":
                lua.execute((addon_path / ln).read_text(encoding="utf-8"))
        g = lua.globals()
        # Use same build as world()
        g.HarvestArchiveDB.build = lua.eval("HarvestChecklist.Game.Build()")
        g.HarvestDB.install = install
        g.HarvestDB.seq = len(all_chunks)
        g.HarvestDB.manifest = lua.table_from(pruned_db["manifest"], recursive=True)
        g.HarvestDB.chunks = lua.table_from(pruned_db["chunks"])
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

    print(f"test_harvest_archive: ok (cut={cut}, pruned={res['pruned_chunks']}, delta=1, bit-exact parity)")


if __name__ == "__main__":
    main()
