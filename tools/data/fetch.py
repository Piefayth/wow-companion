"""Fetching the outside sources at pinned revisions, cached on this PC.

Every file is fetched once into <data_home>\\data\\<source>\\<revision>\\<path>
and read from there after: a revision never changes, so a cached file is never fetched again.
Nothing about the player is ever sent: a plain user agent and the file's own URL, no more.
"""
import os
import sys
import time
import urllib.request

_TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)
import guard  # noqa: E402

HOME = os.path.join(guard.data_home(), "data")
UA = {"User-Agent": "wow-companion data import"}


def cached(source, revision, path, url):
    """The bytes of url, cached under source/revision/path."""
    out = os.path.join(HOME, source, revision, *path.split("/"))
    with guard.produce(out) as stage:
        if stage is None:
            with open(out, "rb") as f:
                return f.read()
        for attempt in range(4):
            try:
                with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
                    data = r.read()
                break
            except Exception:
                if attempt == 3:
                    raise
                time.sleep(2 * (attempt + 1))
        stage.write(data)
        return data
