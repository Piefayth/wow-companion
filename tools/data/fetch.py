"""Fetching the outside sources at pinned revisions, cached on this PC.

Every file is fetched once into %LOCALAPPDATA%\\wow-companion\\data\\<source>\\<revision>\\<path>
and read from there after: a revision never changes, so a cached file is never fetched again.
Nothing about the player is ever sent: a plain user agent and the file's own URL, no more.
"""
import os
import time
import urllib.request

HOME = os.path.join(os.environ.get("LOCALAPPDATA", "."), "wow-companion", "data")
UA = {"User-Agent": "wow-companion data import"}


def cached(source, revision, path, url):
    """The bytes of url, cached under source/revision/path."""
    out = os.path.join(HOME, source, revision, *path.split("/"))
    if os.path.exists(out):
        with open(out, "rb") as f:
            return f.read()
    os.makedirs(os.path.dirname(out), exist_ok=True)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
                data = r.read()
            break
        except Exception:
            if attempt == 3:
                raise
            time.sleep(2 * (attempt + 1))
    tmp = out + ".part"
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, out)
    return data
