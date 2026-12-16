"""Offline Harvest journal archive compiler & safe Harvest.lua pruner.

Folds the verified journal (tools/harvest.py's Journal: the save's chunks and the companion's
copies in `%LOCALAPPDATA%\\wow-companion\\harvest\\<install>\\*.txt`, src/harvest.rs, their one
writer) through chunk K, the last with a copy of every chunk up to it, offline with the REAL
Harvest_Checklist Lua folding code (`Checkpoint.lua` FORMAT 20) into a local LoadOnDemand addon
(`Harvest_Archive`); the game folds the chunks past K from the save. Then optionally prunes chunks
`1..K` from `Harvest.lua` (ONLY when WoW is closed, after backing it up): the pruned save is
written only once Lua 5.1 reads it as the save it was less those chunks, and tools/harvest.py
reads it, with the copies, as the same journal. The save's manifest is the game's and stays as
it was. A chunk the companion has not copied yet (it copies them as a save lands) stays in the
save: the dry run says how far the copies reach.

Usage:
    # Build Harvest_Archive into WoW's AddOns folder (safe even while WoW is running):
    python -I tools/guard.py tools/harvest_archive.py

    # Build Harvest_Archive AND prune archived chunks 1..K from Harvest.lua (WoW must be closed):
    python -I tools/guard.py tools/harvest_archive.py --prune

    # Dry-run summary (no writes):
    python -I tools/guard.py tools/harvest_archive.py --dry-run
"""
import argparse
import datetime
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
import game  # noqa: E402
import harvest  # noqa: E402
import saves  # noqa: E402
from wowsim import compendium as hc  # noqa: E402
import luagame  # noqa: E402

PER_FILE_ENTRIES = 3500
PER_FILE_BYTES = 1_500_000


def lua_str(s: str) -> str:
    raw = s.encode("utf-8", errors="surrogateescape")
    out = ['"']
    for b in raw:
        if b == 34:
            out.append('\\"')
        elif b == 92:
            out.append("\\\\")
        elif b == 10:
            out.append("\\n")
        elif b == 13:
            out.append("\\r")
        elif b == 9:
            out.append("\\t")
        elif b < 32 or b >= 127:
            out.append(f"\\{b:03d}")
        else:
            out.append(chr(b))
    out.append('"')
    return "".join(out)


def lua_key(k) -> str:
    if isinstance(k, int):
        return f"[{k}]"
    return f"[{lua_str(str(k))}]"


def lua_serialize(v, indent: str = "") -> str:
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return repr(v)
    if isinstance(v, str):
        return lua_str(v)
    if isinstance(v, dict):
        if not v:
            return "{}"
        lines = ["{"]
        keys = sorted(v.keys(), key=lambda x: (0, x) if isinstance(x, int) else (1, str(x)))
        nxt = indent + "\t"
        for k in keys:
            lines.append(f"{nxt}{lua_key(k)} = {lua_serialize(v[k], nxt)},")
        lines.append(f"{indent}}}")
        return "\n".join(lines)
    if isinstance(v, list):
        if not v:
            return "{}"
        lines = ["{"]
        nxt = indent + "\t"
        for item in v:
            lines.append(f"{nxt}{lua_serialize(item, nxt)},")
        lines.append(f"{indent}}}")
        return "\n".join(lines)
    raise TypeError(f"unsupported value for Lua serialization: {type(v)}")


def wow_is_running() -> bool:
    """Return True if WowClassic.exe or Wow.exe is currently running on Windows."""
    if os.name != "nt":
        return False
    p = subprocess.run(
        ["tasklist", "/NH", "/FO", "CSV"],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
    )
    out = p.stdout.lower()
    return '"wowclassic.exe"' in out or '"wow.exe"' in out


def _plain(v):
    if hasattr(v, "items"):
        return {k: _plain(x) for k, x in v.items()}
    return v


def _load_checklist_runtime(build_str: str):
    """Boot the real headless Harvest_Checklist folding stack in Lua 5.1."""
    lua, _ = hc.setup(0, chunks=[], headless=True)
    ver, _, bld = build_str.rpartition(".")
    ver = ver or "1.60.1"
    bld = bld or build_str
    lua.execute(
        f"""
        function GetBuildInfo() return {lua_str(ver)}, {lua_str(bld)} end
        function debugprofilestop() return 0 end
        function RUN_TASKS()
            for _ = 1, 200000 do
                TICK(1 / 60, true)
                local r = HarvestChecklist.LoadLog.read
                if r and r.ended then return end
            end
            error("archive fold did not settle")
        end
        """
    )
    return lua


def read_harvest_sv(raw: bytes) -> dict:
    """A Harvest.lua's HarvestDB as the game's Lua 5.1 reads it, as a plain Python dict."""
    lua = luagame.runtime()
    lua.execute(raw.decode("utf-8", errors="surrogateescape"))
    return _plain(lua.globals().HarvestDB)


def fold_archive(
    chunks: dict[int, str],
    install: str,
    build_str: str,
    manifest: dict,
    cut: int,
) -> dict:
    """Fold chunks 1..cut (and carried import 0 when present), verified by the save's manifest."""
    prefix = {n: chunks[n] for n in range(1, cut + 1)}
    if 0 in chunks:
        prefix[0] = harvest.carried(chunks[0], install)
    lua = _load_checklist_runtime(build_str)
    g = lua.globals()
    hdb = g.HarvestDB
    hdb.install = install
    hdb.seq = cut
    hdb.chunks = lua.table_from(prefix)
    hdb.manifest = lua.table_from(manifest, recursive=True)
    lua.execute(
        """
        local C = HarvestChecklist
        C.journal.before = HarvestDB.seq
        C.Read()
        RUN_TASKS()
        assert(C.Ready(), "archive fold did not become ready")
        assert(C.LoadLog.read and C.LoadLog.read.ended, "archive fold did not end")
        assert(not C.LoadLog.read.missing, "missing journal chunks")
        assert(not C.LoadLog.read.error, "archive fold error: " .. tostring(C.LoadLog.read.error))
        assert(C.LoadLog.read.kept and C.LoadLog.read.kept.ended, "archive checkpoint write did not finish")
        assert(not C.LoadLog.read.kept.error, "archive checkpoint write error: " .. tostring(C.LoadLog.read.kept.error))
        """
    )
    return _plain(g.HarvestChecklistDB.checkpoint)


def write_archive_addon(checkpoint: dict, addons_dir: Path) -> Path:
    """Write local LoadOnDemand Harvest_Archive addon split into bounded Data_N.lua files."""
    target = addons_dir / "Harvest_Archive"
    addons_dir.mkdir(parents=True, exist_ok=True)
    blocks = checkpoint["blocks"]

    init_lines = [
        "-- Generated offline by tools/harvest_archive.py (LoadOnDemand personal baseline).",
        "HarvestArchiveDB = {",
        f"\tformat = {int(checkpoint['format'])},",
        f"\tbuild = {lua_str(str(checkpoint['build']))},",
        f"\tinstall = {lua_str(str(checkpoint['install']))},",
        f"\tgeneration = {lua_serialize(checkpoint.get('generation'))},",
        f"\tcut = {int(checkpoint['cut'])},",
        f"\troot = {lua_serialize(checkpoint['root'])},",
        f"\thead = {lua_str(str(checkpoint['head']))},",
        "\tblocks = {",
    ]
    for dname in sorted(blocks):
        init_lines.append(f"\t\t[{lua_str(dname)}] = {{}},")
    init_lines.append("\t},")
    init_lines.append("}")
    init_src = "\n".join(init_lines) + "\n"

    data_files = []
    cur_lines = ["local B = HarvestArchiveDB.blocks"]
    cur_entries = 0
    cur_bytes = len(cur_lines[0])

    def flush():
        nonlocal cur_lines, cur_entries, cur_bytes
        if cur_entries == 0:
            return
        idx = len(data_files) + 1
        data_files.append((f"Data_{idx}.lua", "\n".join(cur_lines) + "\n"))
        cur_lines = ["local B = HarvestArchiveDB.blocks"]
        cur_entries = 0
        cur_bytes = len(cur_lines[0])

    for dname in sorted(blocks):
        rows = blocks[dname]
        if not rows:
            continue
        header = f"do local T = B[{lua_str(dname)}]"
        if cur_entries > 0 and cur_entries >= PER_FILE_ENTRIES:
            flush()
        cur_lines.append(header)
        cur_bytes += len(header)
        keys = sorted(rows.keys(), key=lambda x: (0, x) if isinstance(x, int) else (1, str(x)))
        for k in keys:
            line = f"T{lua_key(k)}={lua_str(str(rows[k]))}"
            if cur_entries > 0 and (cur_entries >= PER_FILE_ENTRIES or cur_bytes + len(line) > PER_FILE_BYTES):
                cur_lines.append("end")
                flush()
                cur_lines.append(header)
                cur_bytes += len(header)
            cur_lines.append(line)
            cur_entries += 1
            cur_bytes += len(line) + 1
        cur_lines.append("end")
    flush()

    toc_lines = [
        "## Interface: 16001",
        "## Title: Harvest: Personal Archive",
        "## Notes: Local offline-compiled personal Harvest baseline (generated by tools/harvest_archive.py).",
        "## Group: WowCompanion",
        "## LoadOnDemand: 1",
        "",
        "Init.lua",
        *[name for name, _ in data_files],
    ]
    toc_src = "\n".join(toc_lines) + "\n"

    # Stage & compile-verify every Lua file before atomic swap
    with tempfile.TemporaryDirectory(dir=addons_dir, prefix=".Harvest_Archive-stage-") as tmp:
        stage = Path(tmp)
        (stage / "Harvest_Archive.toc").write_text(toc_src, encoding="utf-8", newline="\n")
        (stage / "Init.lua").write_text(init_src, encoding="utf-8", newline="\n")
        for name, body in data_files:
            (stage / name).write_text(body, encoding="utf-8", newline="\n")

        # Self-verify in Lua 5.1
        verify_lua = luagame.runtime()
        verify_lua.execute((stage / "Init.lua").read_text(encoding="utf-8"))
        for name, _ in data_files:
            verify_lua.execute((stage / name).read_text(encoding="utf-8"))
        loaded = verify_lua.globals().HarvestArchiveDB
        assert loaded.cut == checkpoint["cut"], "cut mismatch in staged Harvest_Archive"
        assert loaded.root == checkpoint["root"], "root mismatch in staged Harvest_Archive"

        backup_old = None
        if target.exists():
            backup_old = addons_dir / f".Harvest_Archive-old-{os.getpid()}"
            if backup_old.exists():
                shutil.rmtree(backup_old)
            target.rename(backup_old)
        try:
            shutil.move(str(stage), str(target))
        except Exception:
            if backup_old and backup_old.exists() and not target.exists():
                backup_old.rename(target)
            raise
        if backup_old and backup_old.exists():
            shutil.rmtree(backup_old)
    return target


def verify_archive_loads(
    addon_path: Path,
    install: str,
    build_str: str,
    manifest: dict,
    cut: int,
    delta_chunks: dict[int, str] | None = None,
) -> dict:
    """Verify real Harvest_Checklist K.Source + C.Read restores from Harvest_Archive with 0 errors."""
    lua = _load_checklist_runtime(build_str)
    lua.execute((addon_path / "Init.lua").read_text(encoding="utf-8"))
    toc_lines = (addon_path / "Harvest_Archive.toc").read_text(encoding="utf-8").splitlines()
    for ln in toc_lines:
        ln = ln.strip()
        if ln.endswith(".lua") and ln != "Init.lua":
            lua.execute((addon_path / ln).read_text(encoding="utf-8"))
    g = lua.globals()
    delta = delta_chunks or {}
    final_seq = max([cut] + list(delta.keys()))
    g.HarvestDB.install = install
    g.HarvestDB.seq = final_seq
    g.HarvestDB.manifest = lua.table_from(manifest, recursive=True)
    g.HarvestDB.chunks = lua.table_from(delta)
    lua.execute(
        """
        local C = HarvestChecklist
        C.journal.before = HarvestDB.seq
        C.Read()
        RUN_TASKS()
        assert(C.Ready(), "archive restore not ready")
        assert(C.LoadLog.read.restored == """ + str(cut) + """, "restored cut mismatch: " .. tostring(C.LoadLog.read.restored))
        assert(C.LoadLog.read.restoredFrom == "archive", "did not restore from Harvest_Archive")
        assert(not C.LoadLog.checkpointError, "checkpointError: " .. tostring(C.LoadLog.checkpointError))
        """
    )
    return _plain(g.HarvestChecklist.LoadLog.read)


def prune_harvest_sv(
    journal: "harvest.Journal",
    addon_path: Path,
    backup_dir: Path,
    cut: int,
    *,
    allow_running: bool = False,
) -> dict:
    """Prune chunks 1..cut from Harvest.lua (the save `journal` read), backed up first. Everything is made
    from the bytes `journal` read, and the bytes written are the ones checked: Lua 5.1 reads them as that
    save less chunks 1..cut, and tools/harvest.py, with the companion's copies, as the same journal."""
    if not allow_running and wow_is_running():
        raise RuntimeError("WoW is currently running; close WoW before pruning Harvest.lua")

    sv_path = Path(journal.path)
    orig_bytes = sv_path.read_bytes()
    if hashlib.sha256(orig_bytes).digest() != journal.save:
        raise RuntimeError("refusing to prune: Harvest.lua changed since the journal was read")
    harvest_db = read_harvest_sv(orig_bytes)

    # 1. Harvest_Archive restores exactly 1..cut of this journal
    verify_lua = luagame.runtime()
    verify_lua.execute((addon_path / "Init.lua").read_text(encoding="utf-8"))
    arch = verify_lua.globals().HarvestArchiveDB
    roots = harvest.numbered(journal.db["manifest"]["roots"])
    if arch.install != journal.db["install"] or arch.cut != cut or arch.root != roots.get(cut):
        raise RuntimeError("refusing to prune: Harvest_Archive does not match manifest root/cut/install")

    # 2. The pruned save, read back before anything is written: by the game's Lua 5.1, as the save less
    # chunks 1..cut, and by the PC's reader, as the same journal
    chunks = harvest_db.get("chunks") or {}
    kept = {k: text for k, text in chunks.items() if not (isinstance(k, int) and k <= cut)}
    harvest_db["chunks"] = kept
    data = ("HarvestDB = " + lua_serialize(harvest_db) + "\n").encode("utf-8", "surrogateescape")
    if read_harvest_sv(data) != harvest_db:
        raise RuntimeError("refusing to prune: the pruned save does not read back as the save less its pruned chunks")
    try:
        pruned_db = saves.variables(data.decode("utf-8-sig")).get("HarvestDB")
        same = harvest.journal_chunks(pruned_db, harvest.archive(pruned_db)) == (journal.prefix, journal.chunks)
    except ValueError as e:
        raise RuntimeError(f"refusing to prune: {e}") from e
    if not same:
        raise RuntimeError("refusing to prune: the pruned save does not read back as the same journal")

    # 3. Backup original Harvest.lua verbatim and read back to verify
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup_path = backup_dir / f"Harvest-before-prune-{cut}-{stamp}.lua"
    backup_path.write_bytes(orig_bytes)
    if backup_path.read_bytes() != orig_bytes:
        raise RuntimeError(f"backup verification failed for {backup_path}")

    # 4. Write the pruned save beside, then rename it over
    part = sv_path.with_suffix(".lua.part")
    part.write_bytes(data)
    if part.read_bytes() != data:
        raise RuntimeError(f"write verification failed for {part}")
    part.replace(sv_path)

    return {
        "pruned_chunks": len(chunks) - len(kept),
        "kept_chunks": len(kept),
        "before_mib": round(len(orig_bytes) / 1048576, 2),
        "after_mib": round(sv_path.stat().st_size / 1048576, 2),
        "backup": str(backup_path),
    }


def detect_build(chunks: dict[int, str], fallback: str = "1.60.1.71346") -> str:
    for n in sorted(chunks, reverse=True):
        m = re.search(r"\bbuild=([^\s]+)", chunks[n][:400])
        if m:
            return m.group(1)
    return fallback


def main():
    ap = argparse.ArgumentParser(description="Compile offline Harvest_Archive and optionally prune Harvest.lua.")
    ap.add_argument("--prune", action="store_true", help="Prune the archived chunks 1..K from Harvest.lua (WoW must be closed)")
    ap.add_argument("--dry-run", action="store_true", help="Inspect only; write nothing")
    args = ap.parse_args()

    addons = game.addons()
    if not addons:
        sys.exit("the game's AddOns folder is not known (settings.toml's addons)")
    journal = harvest.Journal()
    journal.refresh()
    if not journal.db:
        sys.exit("no Harvest save")
    install, seq, cut = journal.prefix["install"], journal.prefix["seq"], journal.copied_through
    chunks = dict(journal.chunks)
    build_str = detect_build({n: text for n, text in chunks.items() if n})
    print(f"Harvest install={install[:8]} build={build_str} journal_chunks={seq} "
          f"sv_chunks={len(journal.db.get('chunks') or {})} copied_through={cut} (the archive's and the prune's cut)")
    if args.dry_run:
        return
    if not cut:
        sys.exit("no chunk copied yet: the companion copies the save's chunks as each save lands (src/harvest.rs)")

    manifest = journal.db["manifest"]
    checkpoint = fold_archive(chunks, install, build_str, manifest, cut)
    addon_path = write_archive_addon(checkpoint, Path(addons))
    read_log = verify_archive_loads(addon_path, install, build_str, manifest, cut)
    data_count = len(list(addon_path.glob("Data_*.lua")))
    print(f"Built & verified {addon_path} ({data_count} data files, cut={cut}, restoredFrom={read_log.get('restoredFrom')})")

    if args.prune:
        backups = Path(game.HOME) / "backups" / "harvest-prune"
        res = prune_harvest_sv(journal, addon_path, backups, cut)
        print(
            f"Pruned {res['pruned_chunks']} chunks from Harvest.lua "
            f"({res['before_mib']} MiB -> {res['after_mib']} MiB, {res['kept_chunks']} kept; backup={res['backup']})"
        )


if __name__ == "__main__":
    main()
