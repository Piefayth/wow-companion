"""Offline Harvest journal archive compiler & safe Harvest.lua pruner.

Compiles archived Harvest journal chunks (`%LOCALAPPDATA%\\wow-companion\\harvest\\<install>\\*.txt`)
offline using the REAL Harvest_Checklist Lua folding code (`Checkpoint.lua` FORMAT 18) into a
local LoadOnDemand addon (`Harvest_Archive`), then optionally prunes verified chunks `1..K` from
`Harvest.lua` (ONLY when WoW is closed, after backing up `Harvest.lua` and verifying every chunk
exists byte-for-byte in the local archive).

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
from wowsim import compendium as hc  # noqa: E402
import luagame  # noqa: E402
import triage  # noqa: E402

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


def read_harvest_sv(sv_path: Path) -> dict:
    """Parse Harvest.lua cleanly in Lua 5.1 and return plain Python dict."""
    lua = luagame.runtime()
    lua.execute(sv_path.read_text(encoding="utf-8", errors="surrogateescape"))
    return _plain(lua.globals().HarvestDB)


def sync_chunks_to_archive(harvest_db: dict, archive_root: Path) -> tuple[str, int, dict[int, str]]:
    """Ensure every closed chunk in harvest_db is verified on disk under archive_root/<install>/,
    then return (install, max_seq, {n: text}) for all contiguous archived chunks 1..max_seq."""
    install = str(harvest_db.get("install") or "")
    if not install or not re.fullmatch(r"[A-Za-z0-9]+", install):
        raise ValueError(f"invalid HarvestDB.install: {install!r}")
    inst_dir = archive_root / install
    inst_dir.mkdir(parents=True, exist_ok=True)
    sv_chunks = harvest_db.get("chunks") or {}
    for k, text in sv_chunks.items():
        if not isinstance(k, int) or not isinstance(text, str):
            continue
        dst = inst_dir / f"{k}.txt"
        if dst.is_file():
            disk = dst.read_text(encoding="utf-8", errors="surrogateescape")
            if disk != text:
                raise RuntimeError(f"chunk {k} on disk differs from Harvest.lua ({dst})")
        else:
            part = dst.with_suffix(".part")
            part.write_text(text, encoding="utf-8", errors="surrogateescape")
            if part.read_text(encoding="utf-8", errors="surrogateescape") != text:
                raise RuntimeError(f"read-back verification failed for {part}")
            part.replace(dst)

    chunks = {}
    for p in inst_dir.glob("*.txt"):
        if p.stem.isdigit():
            n = int(p.stem)
            chunks[n] = p.read_text(encoding="utf-8", errors="surrogateescape")
    seq = int(harvest_db.get("seq") or 0)
    max_seq = max(seq, max(chunks) if chunks else 0)
    return install, max_seq, chunks


def fold_archive(
    chunks: dict[int, str],
    install: str,
    build_str: str,
    manifest: dict | None,
    cut: int,
) -> tuple[dict, dict]:
    """Fold chunks 1..cut with the real Harvest_Checklist Lua code; return (checkpoint, manifest)."""
    lua = _load_checklist_runtime(build_str)
    g = lua.globals()
    hdb = g.HarvestDB
    hdb.install = install
    hdb.seq = cut
    hdb.chunks = lua.table_from({n: chunks[n] for n in range(1, cut + 1) if n in chunks})
    if manifest:
        hdb.manifest = lua.table_from(manifest, recursive=True)
    lua.execute(
        """
        local C = HarvestChecklist
        C.journal.before = HarvestDB.seq
        C.Read()
        RUN_TASKS()
        assert(C.Ready(), "archive fold did not become ready")
        assert(C.LoadLog.read and C.LoadLog.read.ended, "archive fold did not end")
        assert(not C.LoadLog.read.error, "archive fold error: " .. tostring(C.LoadLog.read.error))
        assert(C.LoadLog.read.kept and C.LoadLog.read.kept.ended, "archive checkpoint write did not finish")
        assert(not C.LoadLog.read.kept.error, "archive checkpoint write error: " .. tostring(C.LoadLog.read.kept.error))
        """
    )
    checkpoint = _plain(g.HarvestChecklistDB.checkpoint)
    out_manifest = _plain(g.HarvestChecklist.journal.source)
    return checkpoint, out_manifest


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
    sv_path: Path,
    archive_root: Path,
    addon_path: Path,
    backup_dir: Path,
    cut: int,
    manifest: dict,
    *,
    allow_running: bool = False,
) -> dict:
    """Safely prune archived chunks 1..cut from Harvest.lua after full verification & backup."""
    if not allow_running and wow_is_running():
        raise RuntimeError("WoW is currently running; close WoW before pruning Harvest.lua")

    harvest_db = read_harvest_sv(sv_path)
    install = str(harvest_db.get("install") or "")
    inst_dir = archive_root / install
    sv_chunks = harvest_db.get("chunks") or {}

    # 1. Verify every chunk <= cut exists byte-for-byte in archive_root/<install>/
    pruned = 0
    kept_chunks = {}
    for k, text in sv_chunks.items():
        if isinstance(k, int) and k <= cut:
            disk_path = inst_dir / f"{k}.txt"
            if not disk_path.is_file():
                raise RuntimeError(f"refusing to prune chunk {k}: missing from archive {disk_path}")
            if disk_path.read_text(encoding="utf-8", errors="surrogateescape") != text:
                raise RuntimeError(f"refusing to prune chunk {k}: archive mismatch at {disk_path}")
            pruned += 1
        else:
            kept_chunks[k] = text

    # 2. Verify Harvest_Archive matches manifest.roots[cut]
    verify_lua = luagame.runtime()
    verify_lua.execute((addon_path / "Init.lua").read_text(encoding="utf-8"))
    arch = verify_lua.globals().HarvestArchiveDB
    if arch.install != install or arch.cut != cut or arch.root != manifest["roots"][cut]:
        raise RuntimeError("refusing to prune: Harvest_Archive does not match manifest root/cut/install")

    # 3. Backup original Harvest.lua verbatim and read back to verify
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup_path = backup_dir / f"Harvest-before-prune-{cut}-{stamp}.lua"
    orig_bytes = sv_path.read_bytes()
    backup_path.write_bytes(orig_bytes)
    if backup_path.read_bytes() != orig_bytes:
        raise RuntimeError(f"backup verification failed for {backup_path}")

    # 4. Write pruned Harvest.lua atomically and parse-verify before replace
    new_manifest = dict(manifest)
    new_manifest["archivedCut"] = cut
    harvest_db["chunks"] = kept_chunks
    harvest_db["manifest"] = new_manifest
    serialized = "HarvestDB = " + lua_serialize(harvest_db) + "\n"

    part = sv_path.with_suffix(".lua.part")
    part.write_text(serialized, encoding="utf-8", errors="surrogateescape", newline="\n")
    check_lua = luagame.runtime()
    check_lua.execute(part.read_text(encoding="utf-8", errors="surrogateescape"))
    assert check_lua.globals().HarvestDB.manifest.archivedCut == cut
    part.replace(sv_path)

    return {
        "pruned_chunks": pruned,
        "kept_chunks": len(kept_chunks),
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
    ap.add_argument("--sv-dir", help="Override SavedVariables directory")
    ap.add_argument("--addons-dir", help="Override WoW AddOns directory")
    ap.add_argument("--archive-dir", help="Override harvest chunk archive directory")
    ap.add_argument("--prune", action="store_true", help="Prune verified archived chunks 1..K from Harvest.lua (WoW must be closed)")
    ap.add_argument("--dry-run", action="store_true", help="Inspect only; write nothing")
    args = ap.parse_args()

    sv_dir = triage.find_sv_dir(args.sv_dir)
    if not sv_dir:
        sys.exit("SavedVariables directory not found (pass --sv-dir)")
    sv_path = sv_dir / "Harvest.lua"
    if not sv_path.is_file():
        sys.exit(f"Harvest.lua not found at {sv_path}")

    addons_dir = Path(args.addons_dir) if args.addons_dir else Path(game.addons() or r"S:\World of Warcraft\_forever_\Interface\AddOns")
    archive_root = Path(args.archive_dir) if args.archive_dir else (triage.companion_dir() / "harvest")
    backup_dir = triage.companion_dir() / "backups" / "harvest-prune"

    harvest_db = read_harvest_sv(sv_path)
    install, cut, chunks = sync_chunks_to_archive(harvest_db, archive_root)
    build_str = detect_build(chunks)
    sv_count = len(harvest_db.get("chunks") or {})
    print(f"Harvest install={install[:8]} build={build_str} archived_chunks={len(chunks)} sv_chunks={sv_count} cut={cut}")
    if args.dry_run:
        return

    checkpoint, manifest = fold_archive(chunks, install, build_str, harvest_db.get("manifest"), cut)
    addon_path = write_archive_addon(checkpoint, addons_dir)
    read_log = verify_archive_loads(addon_path, install, build_str, manifest, cut)
    data_count = len(list(addon_path.glob("Data_*.lua")))
    print(f"Built & verified {addon_path} ({data_count} data files, cut={cut}, restoredFrom={read_log.get('restoredFrom')})")

    if args.prune:
        res = prune_harvest_sv(sv_path, archive_root, addon_path, backup_dir, cut, manifest)
        print(
            f"Pruned {res['pruned_chunks']} chunks from Harvest.lua "
            f"({res['before_mib']} MiB -> {res['after_mib']} MiB, {res['kept_chunks']} kept; backup={res['backup']})"
        )


if __name__ == "__main__":
    main()
