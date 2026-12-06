"""The taint audit (addon/WowCompanion_Agent/TaintAudit.lua), run live through the strip:
every place Blizzard's Lua state holds a value an addon wrote, grouped by addon.

    python -I tools/taint_audit.py [--read] [--grep word] [--out file]

Starts the audit, waits for it, prints each addon's count and its entries (one
addon's when --grep matches it). --out keeps the whole list. Needs the companion
running and WowCompanion_Agent loaded."""
import argparse
import glob
import os
import subprocess
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

PAGE = 6000  # characters a strip carries comfortably (measured 7.8 KB)


def companion():
    bins = glob.glob(os.path.join(os.environ["LOCALAPPDATA"], "wow-companion", "bin", "companion-*", "companion-*.exe"))
    if not bins:
        sys.exit("no running companion copy found")
    return max(bins, key=os.path.getmtime)


def send(lua, seconds=30):
    while True:  # agent Lua waits out a fight: ask again after it
        out = subprocess.run([companion(), "strip", "--send", lua, str(seconds)], capture_output=True, text=True, encoding="utf-8")
        if not out.stdout.startswith("WAITING"):
            break
        print("waiting for the fight to end", file=sys.stderr)
        time.sleep(3)
    if out.returncode != 0 or out.stdout.startswith("LUA ERROR"):
        sys.exit((out.stdout + out.stderr).strip())
    return out.stdout.rstrip("\n")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--grep", default="")
    p.add_argument("--out")
    p.add_argument("--read", action="store_true", help="read the last audit, start none")
    args = p.parse_args()
    if not args.read:
        send("WowCompanion_TaintAudit.Start() WowCompanion_Strip.Send('started')", 30)
    status = ""
    for _ in range(120):
        time.sleep(1)
        status = send("local a = WowCompanion_TaintAudit.result "
                      "WowCompanion_Strip.Send(('%s %d %d %d'):format(tostring(a.done), a.tables, a.entries, a.count))")
        if status.startswith("true"):
            break
        print("walking:", status, file=sys.stderr)
    else:
        sys.exit("the audit did not finish in two minutes: " + status)
    _, tables, entries, count = status.split()
    hits, at = [], 0
    while True:
        page = send(("local h, out, n = WowCompanion_TaintAudit.result.hits, {}, 0 "
                     "for i = %d, #h do n = n + #h[i] + 1 if n > %d then break end out[#out + 1] = h[i] end "
                     "WowCompanion_Strip.Send('#' .. #out .. '\\n' .. table.concat(out, '\\n'))") % (at + 1, PAGE))
        first, _, body = page.partition("\n")
        n = int(first[1:])
        if n == 0:
            break
        hits += body.split("\n")[:n]
        at += n
    if args.out:
        open(args.out, "w", encoding="utf-8").write("\n".join(hits) + "\n")
    by = {}
    for line in hits:
        who, _, path = line.partition("\t")
        by.setdefault(who, []).append(path)
    print(f"{tables} tables, {entries} entries, {count} held values an addon wrote ({len(hits)} listed)")
    for who in sorted(by, key=lambda w: -len(by[w])):
        print(f"{len(by[who]):6}  {who}")
    # each addon's values by the table holding them: the path up to its last part
    for who in sorted(by):
        if args.grep and args.grep.lower() not in who.lower():
            continue
        print(f"\n== {who}")
        held = {}
        for path in by[who]:
            cut = max(path.rfind("."), path.rfind("["))
            held.setdefault(path[:cut] if cut > 0 else path, []).append(path[cut:] if cut > 0 else "")
        for table in sorted(held):
            parts = held[table]
            shown = " ".join(parts[:6]) + (f" ... ({len(parts)})" if len(parts) > 6 else "")
            print(f"  {table}  {shown}")


if __name__ == "__main__":
    main()
