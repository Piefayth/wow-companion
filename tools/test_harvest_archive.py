"""End-to-end offline tests for Harvest_Archive compilation, Harvest.lua pruning, and delta restore:
the archive and the prune stop at the last chunk the companion has copied every chunk through, and
the pruned save reads back, with the companion's copies, as the same journal (tools/harvest.py)."""
import io
import sys
import tempfile
from contextlib import redirect_stdout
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
        backup_dir = root / "refused"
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
            assert journal.prefix["seq"] == len(all_chunks) and journal.copied_through == cut

            def run(*flags):
                out = io.StringIO()
                with patch.object(ha.game, "addons", return_value=str(addons_dir)), \
                        patch.object(ha.game, "HOME", str(root)), \
                        patch.object(ha, "wow_is_running", return_value=False), \
                        patch.object(sys, "argv", ["harvest_archive.py", *flags]), redirect_stdout(out):
                    ha.main()
                return out.getvalue()

            # --dry-run (the dev MCP tool's status) says how far the copies reach and writes nothing anywhere
            listed = sorted(p.relative_to(root) for p in root.rglob("*"))
            said = run("--dry-run")
            assert f"journal_chunks={len(all_chunks)} " in said and f"copied_through={cut} " in said, said
            assert sorted(p.relative_to(root) for p in root.rglob("*")) == listed

            # a prune past what the companion has copied is refused, the save untouched
            saved = sv_path.read_bytes()
            data = {n: text for n, text in journal.chunks.items() if n}
            whole = ha.fold_archive(data, INSTALL, build_str, journal.db["manifest"], cut + 1)
            past = ha.write_archive_addon(whole, root / "AddOns2")
            try:
                ha.prune_harvest_sv(journal, past, backup_dir, cut + 1, allow_running=True)
            except RuntimeError:
                pass
            else:
                raise AssertionError("pruned a chunk the archive has no copy of")
            assert sv_path.read_bytes() == saved

            # a prune with the newest chunk not copied yet (its save landed with no companion running)
            # builds the archive and prunes through the last copied one; the copies are read, never written
            listed = sorted(p.name for p in archive.iterdir())
            said = run("--prune")
            assert f"cut={cut}," in said and f"Pruned {cut} chunks" in said and "1 kept" in said, said
            assert sorted(p.name for p in archive.iterdir()) == listed
            addon_path = addons_dir / "Harvest_Archive"
            backups = list((root / "backups" / "harvest-prune").iterdir())
            assert len(backups) == 1 and backups[0].read_bytes() == saved, backups

            # the pruned save is still the whole journal to every PC reader
            pruned = harvest.Journal()
            pruned.refresh()
            assert sorted(harvest.numbered(pruned.db["chunks"])) == [cut + 1]
            assert (pruned.prefix, pruned.chunks) == before
            assert pruned.db["manifest"] == journal.db["manifest"]
            # and the rest of the save is as it was
            assert {**pruned.db, "chunks": None} == {**journal.db, "chunks": None}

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

    print(f"test_harvest_archive: ok (cut={cut}, pruned={cut}, delta=1, read back as the same journal)")


if __name__ == "__main__":
    main()
