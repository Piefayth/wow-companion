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

        # Format-19 -> Format-20 migration on pruned saves (both saved checkpoint and Harvest_Archive):
        # build a genuine format-19 checkpoint at cut (book.made/variants, index.byItem/rewards, no book.items).
        f19_lua = world(seed, [], start=False)
        f19_lua.globals().CP20 = f19_lua.table_from(whole_cut := ha.fold_archive(
            {n: text for n, text in enumerate(chunks, 1)}, INSTALL, build_str, pruned.db["manifest"], cut
        ), recursive=True)
        f19_lua.execute(r"""
            local K = HarvestChecklist.Checkpoint
            local cp = CP20
            cp.build = HarvestChecklist.Game.Build()
            local head = K.Decode("head", cp.cut, cp.head)
            local items = K.UnpackDir("book.items", cp.blocks["book.items"], cp.cut)
            local made, variants = {}, {}
            local madeN, varN = 0, 0
            for item, f in pairs(items) do
                if f.made then
                    made[item] = K.Encode("book.made", item, f.made, cp.cut, 1)
                    madeN = madeN + 1
                end
                if f.variants then
                    local out = {}
                    for k, v in pairs(f.variants) do
                        local from = {}
                        if v.src and v.id then from[v.src .. ":" .. v.id] = v.n end
                        out[k] = { suffix = v.suffix, bonus = v.bonus, n = v.n, from = from }
                    end
                    variants[item] = K.Encode("book.variants", item, out, cp.cut, 1)
                    varN = varN + 1
                end
            end
            cp.format = 19
            cp.blocks["book.items"] = nil
            cp.blocks["book.made"] = made
            cp.blocks["book.variants"] = variants
            cp.blocks["index.byItem"] = {}
            cp.blocks["index.rewards"] = {}
            head.fields.book.items = nil
            head.fields.book.made = madeN
            head.fields.book.variants = varN
            head.fields.index.byItem = 0
            head.fields.index.rewards = 0
            cp.head = K.Encode("head", cp.cut, head, cp.cut, 0)
            F19 = cp
        """)
        f19_cp = plain(f19_lua.globals().F19)

        # (a) Pruned save + format-19 HarvestChecklistDB.checkpoint migrates in-game with 0 missing chunks.
        m_lua = world(seed, [], start=False)
        mg = m_lua.globals()
        mg.HarvestDB.install = INSTALL
        mg.HarvestDB.seq = len(all_chunks)
        mg.HarvestDB.manifest = m_lua.table_from(pruned.db["manifest"], recursive=True)
        mg.HarvestDB.chunks = m_lua.table_from(harvest.numbered(pruned.db["chunks"]))
        mg.HarvestChecklistDB.checkpoint = m_lua.table_from(f19_cp, recursive=True)
        mg.EXPECTED = m_lua.table_from(expected, recursive=True)
        m_lua.execute(
            f"""
            C.journal.before = HarvestDB.seq
            C.Read()
            finish()
            assert(not C.LoadLog.read.missing, "format-19 migration dropped pruned chunks: " .. tostring(C.LoadLog.read.missing))
            assert(C.LoadLog.read.restored == {cut}, "expected restore at cut: " .. tostring(C.LoadLog.read.restored))
            assert(C.LoadLog.read.migratedFrom == 19, "expected migratedFrom=19")
            local cp = assert(HarvestChecklistDB.checkpoint, "migrated checkpoint not written")
            assert(cp.format == C.Checkpoint.FORMAT and cp.cut == {len(all_chunks)})
            assert(cp.blocks["book.items"] ~= nil and cp.blocks["book.made"] == nil and cp.blocks["book.variants"] == nil)
            assert(cp.blocks["index.byItem"] == nil and cp.blocks["index.rewards"] == nil)
            -- All npcs, objects, quests, made, variants, vendors, trainers, rewards survive migration.
            local expNpcs = K.UnpackDir("book.npcs", EXPECTED.blocks["book.npcs"], EXPECTED.cut)
            local gotNpcs = K.UnpackDir("book.npcs", cp.blocks["book.npcs"], cp.cut)
            for id in pairs(expNpcs) do assert(gotNpcs[id] ~= nil, "lost npc " .. tostring(id)) end
            local expItems = K.UnpackDir("book.items", EXPECTED.blocks["book.items"], EXPECTED.cut)
            local gotItems = K.UnpackDir("book.items", cp.blocks["book.items"], cp.cut)
            for id, ef in pairs(expItems) do
                if ef.vendors or ef.trainers or ef.rewards or ef.made or ef.variants then
                    local gf = assert(gotItems[id], "lost migrated item " .. tostring(id))
                    if ef.vendors then for npc in pairs(ef.vendors) do assert(gf.vendors and gf.vendors[npc], "lost vendor " .. npc .. " for item " .. id) end end
                    if ef.trainers then for npc in pairs(ef.trainers) do assert(gf.trainers and gf.trainers[npc], "lost trainer " .. npc .. " for item " .. id) end end
                    if ef.rewards then for q in pairs(ef.rewards) do assert(gf.rewards and gf.rewards[q], "lost reward " .. q .. " for item " .. id) end end
                    if ef.made then for who in pairs(ef.made) do assert(gf.made and gf.made[who], "lost made for item " .. id) end end
                    if ef.variants then for k in pairs(ef.variants) do assert(gf.variants and gf.variants[k], "lost variant for item " .. id) end end
                end
            end
            """
        )

        # (b) Pruned save + format-19 Harvest_Archive (no saved checkpoint) migrates with 0 missing chunks.
        a_lua = world(seed, [], start=False)
        ag = a_lua.globals()
        ag.HarvestDB.install = INSTALL
        ag.HarvestDB.seq = len(all_chunks)
        ag.HarvestDB.manifest = a_lua.table_from(pruned.db["manifest"], recursive=True)
        ag.HarvestDB.chunks = a_lua.table_from(harvest.numbered(pruned.db["chunks"]))
        ag.HarvestArchiveDB = a_lua.table_from(f19_cp, recursive=True)
        a_lua.execute(
            f"""
            C.journal.before = HarvestDB.seq
            C.Read()
            finish()
            assert(not C.LoadLog.read.missing, "format-19 archive dropped pruned chunks")
            assert(C.LoadLog.read.restored == {cut} and C.LoadLog.read.restoredFrom == "archive")
            assert(C.LoadLog.read.migratedFrom == 19)
            assert(HarvestChecklistDB.checkpoint and HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
            """
        )

        # (c) Unpruned save + format-19 checkpoint cold-folds directly for 100% exact format-20 state.
        u_lua = world(seed, all_chunks, start=False)
        ug = u_lua.globals()
        ug.HarvestDB.install = INSTALL
        ug.HarvestDB.manifest = u_lua.table_from(pruned.db["manifest"], recursive=True)
        ug.HarvestChecklistDB.checkpoint = u_lua.table_from(f19_cp, recursive=True)
        ug.EXPECTED = u_lua.table_from(expected, recursive=True)
        u_lua.execute(
            """
            C.journal.before = HarvestDB.seq
            C.Read()
            finish()
            assert(not C.LoadLog.read.restored and not C.LoadLog.read.migratedFrom)
            compare(EXPECTED)
            """
        )

        # (d) Unmigratable format-18 checkpoint on a pruned save is NOT wiped when chunks are missing.
        f18_cp = dict(f19_cp, format=18)
        k_lua = world(seed, [], start=False)
        kg = k_lua.globals()
        kg.HarvestDB.install = INSTALL
        kg.HarvestDB.seq = len(all_chunks)
        kg.HarvestDB.manifest = k_lua.table_from(pruned.db["manifest"], recursive=True)
        kg.HarvestDB.chunks = k_lua.table_from(harvest.numbered(pruned.db["chunks"]))
        kg.HarvestChecklistDB.checkpoint = k_lua.table_from(f18_cp, recursive=True)
        k_lua.execute(
            """
            local orig = HarvestChecklistDB.checkpoint
            local problems = {}
            local origProblem = WC.Problem
            WC.Problem = function(msg) problems[#problems + 1] = tostring(msg) end
            C.journal.before = HarvestDB.seq
            C.Read()
            finish()
            WC.Problem = origProblem
            assert(#problems == 1 and problems[1]:find("missing", 1, true), "expected missing-history problem")
            assert(C.LoadLog.read.missing and C.LoadLog.read.missing > 0)
            assert(HarvestChecklistDB.checkpoint == orig, "must not wipe saved checkpoint when chunks are missing")
            """
        )

    print(f"test_harvest_archive: ok (cut={cut}, pruned={cut}, delta=1, read back as the same journal)")


if __name__ == "__main__":
    main()
