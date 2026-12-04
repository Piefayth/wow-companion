"""The Forever TrinityCore world database (GPL-2.0-or-later), fetched at a pinned revision.

Two parts make the world as the server has it:
  the release `forever-tdb-2026-10-14` (TDB_full_forever_2026_10_14.7z: the whole `world`
  database, built from TrinityCore TDB 1210.26091 with every sql/updates and sql/custom file up
  to f2b20d1863, each applied file named in its `updates` table), and
  every sql/custom/world file at REV, read in name order (the server's own order).

Cached under %LOCALAPPDATA%\\wow-companion\\data\\trinity\\<revision>\\ (fetch.py); nothing about
the player is sent. The release is unpacked with 7-Zip (7z.exe on PATH or in Program Files).

    python -I tools/data/trinity.py fetch      fetch the release and the custom files
"""
import json
import os
import shutil
import subprocess
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch  # noqa: E402

REPO = "advocaite/TrinityCore"
# the forever branch's head on 2026-12-03
REV = "4724f6c1172302eb6b09dcd060954efff61b1d73"
RELEASE = "forever-tdb-2026-10-14"
ASSET = "TDB_full_forever_2026_10_14.7z"
ASSET_SHA256 = "373cdca7963927d4d67933032b4b858a811eae0af960d4de4ff19833a88d4f41"
WORLD_SQL = "TDB_full_world_forever_2026_10_14.sql"
CUSTOM = "sql/custom/world"


def home():
    return os.path.join(fetch.HOME, "trinity", REV)


def custom_files():
    """[(name, size)] of sql/custom/world at REV, in the server's order (by name)."""
    data = fetch.cached("trinity", REV, "tree.json",
                        f"https://api.github.com/repos/{REPO}/git/trees/{REV}?recursive=1")
    tree = json.loads(data)
    if tree.get("truncated"):
        raise SystemExit("the repository's tree came back truncated")
    out = [(e["path"][len(CUSTOM) + 1:], e["size"]) for e in tree["tree"]
           if e["path"].startswith(CUSTOM + "/") and e["path"].endswith(".sql")]
    return sorted(out)


def custom_text(name):
    path = f"{CUSTOM}/{name}"
    return fetch.cached("trinity", REV, path,
                        f"https://raw.githubusercontent.com/{REPO}/{REV}/{path}").decode("utf-8", "replace")


def sevenzip():
    for c in (shutil.which("7z"), r"C:\Program Files\7-Zip\7z.exe", r"C:\Program Files (x86)\7-Zip\7z.exe"):
        if c and os.path.exists(c):
            return c
    raise SystemExit("7-Zip not found")


def world_sql():
    """The release's world dump, unpacked once; its path."""
    out = os.path.join(home(), WORLD_SQL)
    if os.path.exists(out):
        return out
    url = f"https://github.com/{REPO}/releases/download/{RELEASE}/{ASSET}"
    archive = os.path.join(fetch.HOME, "trinity", RELEASE, ASSET)
    if not os.path.exists(archive):
        os.makedirs(os.path.dirname(archive), exist_ok=True)
        import hashlib
        h = hashlib.sha256()
        tmp = archive + ".part"
        with urllib.request.urlopen(urllib.request.Request(url, headers=fetch.UA), timeout=600) as r, open(tmp, "wb") as f:
            while True:
                b = r.read(1 << 20)
                if not b:
                    break
                h.update(b)
                f.write(b)
        if h.hexdigest() != ASSET_SHA256:
            os.remove(tmp)
            raise SystemExit("the release's SHA-256 is not the one its notes give")
        os.replace(tmp, archive)
    os.makedirs(home(), exist_ok=True)
    subprocess.run([sevenzip(), "e", "-y", f"-o{home()}", archive, WORLD_SQL], check=True,
                   stdout=subprocess.DEVNULL)
    return out


def fetch_all():
    files = custom_files()
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(lambda f: custom_text(f[0]), files))
    print(f"{len(files)} custom files, {sum(s for _, s in files) / 1e6:.1f} MB")
    print(world_sql())


if __name__ == "__main__":
    if sys.argv[1:] == ["fetch"]:
        fetch_all()
    else:
        print(__doc__)
