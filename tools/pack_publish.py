"""Publish a Lua 5.1 addon generation under a single writer lock. The TOC is its commit."""
from hashlib import sha256
from pathlib import Path
import re
from tempfile import TemporaryDirectory

import os
from contextlib import contextmanager
import game


@contextmanager
def writer(lock):
    """One writer for a complete publication. The OS releases it on exit."""
    if os.name == "nt":
        with os.fdopen(os.open(lock, os.O_CREAT | os.O_EXCL | os.O_TEMPORARY | os.O_WRONLY), "wb"):
            yield
    else:
        import fcntl
        with open(lock, "ab") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            yield


def literal(v):
    if isinstance(v, str):
        return '"' + re.sub(r'["\\\x00-\x1f]', lambda m: "\\%03d" % ord(m[0]), v) + '"'
    if isinstance(v, bool):
        return str(v).lower()
    if isinstance(v, int):
        return str(v)
    if isinstance(v, dict):
        return "{" + ",".join(f"{k if isinstance(k, str) else f'[{k}]'}={literal(x)}"
                              for k, x in sorted(v.items())) + "}"
    return "{" + ",".join(map(literal, sorted(v) if isinstance(v, set) else v)) + "}"


def publish_pack(out, addon, title, notes, chunks, *, personal=False, author=None, licence=None):
    """Compile staged Lua first. One TOC rename commits all immutable chunks."""
    from lupa import lua51
    out = Path(out).resolve()
    if not re.fullmatch(r"[A-Za-z0-9_]+", addon):
        raise ValueError("invalid addon name")
    if personal and any((p / ".git").exists() for p in (out, *out.parents)):
        raise ValueError("personal packs belong outside the checkout")
    live = game.addons()
    if live and out.is_relative_to(Path(live).resolve()):
        raise ValueError("build to an offline directory")
    out.parent.mkdir(parents=True, exist_ok=True)
    toc = out / (addon + ".toc")
    lock = out.with_name("." + out.name + ".pack-lock")
    with writer(lock), TemporaryDirectory(dir=out.parent) as tmp:
        if any(other != toc for other in out.glob("*.toc")):
            raise ValueError("each optional addon needs its own output directory")
        previous = set(toc.read_text(encoding="utf-8").splitlines()) if toc.exists() else set()
        stage = Path(tmp)
        lua = lua51.LuaRuntime()
        files = []
        for label, body in chunks:
            if not re.fullmatch(r"[A-Za-z0-9_]+", label):
                raise ValueError("invalid chunk label")
            data = body.encode("utf-8")
            name = f"Data_{label}_{sha256(data).hexdigest()[:16]}.lua"
            lua.compile(data, name="@" + name)
            (stage / name).write_bytes(data)
            files.append(name)
        if not files or len(set(files)) != len(files):
            raise ValueError("empty pack or duplicate chunk")
        manifest = ["## Interface: 16001", f"## Title: Compendium: {title}", f"## Notes: {notes}",
                    "## Group: WowCompanion"]
        assets = []
        if author:
            manifest.append(f"## Author: {author}")
        if licence:
            data = licence.encode()
            name = f"LICENSE-DATA_{sha256(data).hexdigest()[:16]}.txt"
            (stage / name).write_bytes(data)
            assets.append(name)
            manifest.append(f"## X-Data-License: {name}")
        manifest.extend(["", *files, ""])
        (stage / toc.name).write_bytes("\n".join(manifest).encode())
        out.mkdir(exist_ok=True)
        for name in files + assets:
            target = out / name
            if target.exists():
                if target.read_bytes() != (stage / name).read_bytes():
                    raise ValueError(f"immutable chunk differs: {target}")
            else:
                (stage / name).replace(target)
        (stage / toc.name).replace(toc)
        # Only after commit can we retire unreachable chunks, including abandoned
        # staging attempts. Fixed names are owned only if the prior TOC listed them.
        for old in out.iterdir():
            if old.name in files or old.name in assets:
                continue
            if (re.fullmatch(r"Data_\w+_[0-9a-f]{16}\.lua|LICENSE-DATA_[0-9a-f]{16}\.txt", old.name)
                    or old.name in previous and re.fullmatch(r"Data(?:_[a-zA-Z]*\d+)?\.lua", old.name)):
                old.unlink()
        return [out / name for name in files]


def claims_chunks(name, metadata, records, per_file, sizes):
    """Each claims index is a map of string or integer IDs to encoded records."""
    fields = {**metadata, **{kind: {} for kind in records}}
    yield "Init", f"{name} = {literal(fields)}\n"
    for kind, rows in records.items():
        sizes[kind] = 0
        for start in range(0, len(rows), per_file):
            part = rows[start:start + per_file]
            body = f"local d = {name}.{kind}\n" + "".join(
                f"d[{literal(key)}]={literal(value)}\n" for key, value in part)
            sizes[kind] += len(body.encode())
            yield kind, body
