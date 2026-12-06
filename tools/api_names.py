"""The client's own list of its API (addon/WowCompanion_Agent/ApiNames.lua), read live through the
strip into docs/api-1.60.1.txt: every global function and C_ namespace function the game set,
under a line naming its build. Read only; agent Lua waits out a fight.

    python -I tools/api_names.py

Needs the companion running and WowCompanion_Agent loaded. Then python -I tools/api_surface.py."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
from taint_audit import send  # noqa: E402

PAGE = 40000  # bytes a strip carries in one read (measured 2026-12-05: 40,000 whole; a full read is about 49 KB)
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "docs", "api-1.60.1.txt")


def decode(text):
    """the build line ("1.60.1 71309") and the names, from the front-coded list"""
    lines = text.split("\n")
    names, before = [], ""
    for line in lines[1:]:
        before = before[:ord(line[0]) - 48] + line[1:]
        names.append(before)
    return lines[0], names


def main():
    size, count = (int(part) for part in send("WowCompanion_Strip.Send(table.concat({ WowCompanion_ApiNames.Dump() }, ' '))").split())
    pages = []
    for i in range(1, (size + PAGE - 1) // PAGE + 1):
        # a mark either side of the page, so none of its bytes is taken for the reply's own words or line end
        page = send(f"WowCompanion_Strip.Send('<' .. WowCompanion_ApiNames.Page({i}, {PAGE}) .. '>')")
        if not (page.startswith("<") and page.endswith(">")):
            sys.exit(f"page {i} came back cut: {page[:40]!r} ... {page[-40:]!r}")
        pages.append(page[1:-1])
    text = "".join(pages)
    if len(text.encode("utf-8")) != size:
        sys.exit(f"read {len(text)} bytes of {size}")
    build, names = decode(text)
    if len(names) != count:
        sys.exit(f"decoded {len(names)} names of {count}")
    version, number = build.split()
    with open(OUT, "w", encoding="utf-8", newline="\n") as out:
        out.write(f"-- World of Warcraft {version} build {number}\n")
        out.write("\n".join(sorted(names)) + "\n")
    print(f"{len(names)} names of build {number} in {len(pages)} reads: {OUT}")


if __name__ == "__main__":
    main()
