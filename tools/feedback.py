"""Send a bug report or suggestion to the developer's inbox.

Uses the bearer token (and optional url) from %LOCALAPPDATA%\\wow-companion\\harvest.toml
to POST a markdown report to <url>/feedback/<kind>.

Disabled on the developer's own machine (detected by the presence of
%LOCALAPPDATA%\\wow-companion\\harvest-b2.env).

Usage:
    python -I tools/guard.py tools/feedback.py <bug|suggestion|other> <title> --body <text>
    python -I tools/guard.py tools/feedback.py <bug|suggestion|other> <title> --file <path>
"""
import argparse
import datetime
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

DEFAULT_URL = "https://harvest.piefayth.dev"
MAX_BYTES = 256 * 1024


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

    if (base / "harvest-b2.env").exists():
        sys.exit("feedback.py is disabled on the developer's machine (harvest-b2.env present).")

    ap = argparse.ArgumentParser(description="Upload a bug report or suggestion to the developer inbox.")
    ap.add_argument("kind", choices=["bug", "suggestion", "other"])
    ap.add_argument("title", help="Short one-line summary")
    src = ap.add_mutually_exclusive_group()
    src.add_argument("--body", help="Report body text")
    src.add_argument("--file", type=Path, help="Read report body from a UTF-8 file")
    args = ap.parse_args()

    cfg = load_toml(base / "harvest.toml")
    token = cfg.get("token", "").strip()
    if not token:
        sys.exit("No sharing token configured in %LOCALAPPDATA%\\wow-companion\\harvest.toml.")
    url = cfg.get("url", DEFAULT_URL).strip().rstrip("/") or DEFAULT_URL

    if args.body is not None:
        body = args.body
    elif args.file is not None:
        body = args.file.read_text(encoding="utf-8")
    else:
        body = sys.stdin.read()

    body = body.strip()
    if not body:
        sys.exit("Report body is empty.")

    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%SZ")
    doc = f"# [{args.kind}] {args.title.strip()}\n\nSubmitted: {now}\n\n{body}\n"
    payload = doc.encode("utf-8")
    if len(payload) > MAX_BYTES:
        sys.exit(f"Report is too large ({len(payload)} bytes; max {MAX_BYTES}).")

    req = urllib.request.Request(
        f"{url}/feedback/{args.kind}",
        data=payload,
        method="POST",
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "text/markdown; charset=utf-8",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            print(f"Sent {args.kind} report: {data.get('key', 'ok')} ({data.get('bytes', len(payload))} bytes)")
    except urllib.error.HTTPError as e:
        err = e.read().decode("utf-8", errors="replace").strip()
        sys.exit(f"Upload failed (HTTP {e.code}): {err}")
    except Exception as e:
        sys.exit(f"Upload failed: {e}")


if __name__ == "__main__":
    main()
