"""Upload newly closed Harvest chunks to the Harvest Inbox Worker.

Reads token (and optional url) from %LOCALAPPDATA%\\wow-companion\\harvest.toml.
Walks %LOCALAPPDATA%\\wow-companion\\harvest\\<install>\\<n>.txt, compresses each
chunk not yet listed in uploaded.txt with gzip, and PUTs it to
<url>/chunks/<install>/<n>.

Usage:
    python tools/harvest_upload.py
"""
import gzip
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

DEFAULT_URL = "https://harvest.piefayth.dev"


def load_toml(path: Path) -> dict[str, str]:
    if not path.exists():
        return {}
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        out[k.strip()] = v.strip().strip('"')
    return out


def main() -> None:
    local_app = Path(os.environ.get("LOCALAPPDATA", ""))
    if not str(local_app):
        sys.exit("LOCALAPPDATA is not set")
    base = local_app / "wow-companion"
    cfg = load_toml(base / "harvest.toml")
    token = cfg.get("token", "").strip()
    if not token:
        return
    url = cfg.get("url", DEFAULT_URL).strip().rstrip("/") or DEFAULT_URL

    store = base / "harvest"
    if not store.is_dir():
        return
    ledger = store / "uploaded.txt"
    done: set[str] = set()
    if ledger.exists():
        done = {line.strip() for line in ledger.read_text(encoding="utf-8").splitlines() if line.strip()}

    uploaded = 0
    failed = 0
    for install_dir in sorted(p for p in store.iterdir() if p.is_dir()):
        install = install_dir.name
        if not install.isalnum():
            continue
        for chunk_file in sorted(install_dir.glob("*.txt")):
            chunk = chunk_file.stem
            if not chunk.isdigit():
                continue
            key = f"{install}/{chunk}"
            if key in done:
                continue
            raw = chunk_file.read_bytes()
            if not raw:
                continue
            gz = gzip.compress(raw, compresslevel=6)
            req = urllib.request.Request(
                f"{url}/chunks/{install}/{chunk}",
                data=gz,
                method="PUT",
                headers={
                    "Authorization": f"Bearer {token}",
                    "Content-Type": "application/gzip",
                    "Content-Encoding": "gzip",
                },
            )
            try:
                with urllib.request.urlopen(req, timeout=30) as resp:
                    if 200 <= resp.status < 300:
                        with ledger.open("a", encoding="utf-8") as f:
                            f.write(key + "\n")
                        done.add(key)
                        uploaded += 1
                    else:
                        failed += 1
            except urllib.error.HTTPError as e:
                print(f"harvest_upload: {key} HTTP {e.code}", file=sys.stderr)
                failed += 1
                if e.code == 401:
                    break
            except Exception as e:
                print(f"harvest_upload: {key} {e}", file=sys.stderr)
                failed += 1
                break
    if uploaded or failed:
        print(f"harvest_upload: uploaded {uploaded}, failed {failed}")


if __name__ == "__main__":
    main()
