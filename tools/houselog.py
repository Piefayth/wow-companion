"""Market's record of the house's messages (addon/WowCompanion_Market/HouseLog.lua), read off the save:
each auction house visit, its sends of ours with the throttle's word after each and its answer (or
none), then its timeline. On disk after a reload or logout.

    python -I tools/guard.py tools/houselog.py [visits]     (the newest, default all kept)
    python -I tools/guard.py tools/houselog.py --unanswered (only visits with a send never answered)
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import saves  # noqa: E402 (imports guard: contained)


def visits(text):
    """The kept visits, oldest first, as dicts (HouseLog.lua's fields)."""
    start = text.find('["houseLog"] = {')
    if start < 0:
        return []
    got = saves.lua_table(text, text.index("{", start))
    return got if isinstance(got, list) else list(got.values())


def show(v):
    at = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(v.get("at", 0)))
    cut = f", {v['cut']} lines past the limit not kept" if v.get("cut") else ""
    print(f"== {at} {v.get('house')} ({v.get('who')}), ended: {v.get('ended')}{cut}")
    print("sends:")
    for line in (v.get("sends") or "").split("\n"):
        if line:
            print("  " + line)
    print("timeline:")
    for line in (v.get("lines") or "").split("\n"):
        print("  " + line)


def main(argv):
    text = saves.saved("WowCompanion_Market")
    if text is None:
        print("no Market save found")
        return 1
    kept = visits(text)
    if "--unanswered" in argv:
        kept = [v for v in kept if "answer: none" in (v.get("sends") or "")]
        argv = [a for a in argv if a != "--unanswered"]
    if argv:
        kept = kept[-int(argv[0]):]
    if not kept:
        print("no visits recorded")
    for v in kept:
        show(v)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
