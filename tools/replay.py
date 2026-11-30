"""The trading conversation's thinking time replayed over the archived scans: as of each
moment it sees only the scans taken up to then (market.py's WC_MARKET_AS_OF), keeps a
journal of its own from empty, and its predictions are scored by the scans that came
after. No market is simulated: what is measured is the thinking (beliefs, questions,
predictions and their calibration), never trading profit, which would need a model of
who buys (docs/research/reports/Agent curiosity and strategic depth.md).

    python tools/replay.py [--of NAME] [--start HOURS] [--every HOURS] [--sessions N]

    --start     hours after the first archived scan to begin (default 48: the screens need
                that much history)
    --every     hours between sessions (default 12)
    --sessions  how many (default 3: each is a full high-effort Opus session, minutes and
                real money)
    --of        the replay's conversation, journal and logs (default replay-<today>)

Each session runs as `wow-companion reflect <of> <message>`, the companion's own launch,
below normal priority. At the end every prediction is resolved against the whole archive
and the journal printed with its calibration.
"""
import argparse
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXE = os.path.join(ROOT, "target", "debug", "wow-companion.exe")
HOME = os.path.join(os.environ["LOCALAPPDATA"], "wow-companion")


def first_scan():
    import market
    return min(s["taken"] for s in market.scans().values() if s["house"] == "Horde")


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--of", default="replay-" + time.strftime("%m%d"))
    ap.add_argument("--start", type=float, default=48)
    ap.add_argument("--every", type=float, default=12)
    ap.add_argument("--sessions", type=int, default=3)
    a = ap.parse_args(argv)
    if a.of in ("l1", "l2", "r1", "r2", "main", "quick"):
        sys.exit("a replay keeps a journal of its own: name it something other than a conversation")
    journal = os.path.join(ROOT, "player", f"journal-{a.of}.json")
    if os.path.exists(journal):
        sys.exit(f"{journal} exists: a replay starts from an empty journal (another --of, or delete it)")
    start = first_scan() + a.start * 3600
    for n in range(a.sessions):
        at = int(start + n * a.every * 3600)
        if at > time.time():
            break
        env = dict(os.environ, WC_MARKET_AS_OF=str(at))
        when = time.strftime("%m-%d %H:%M", time.localtime(at))
        visit = os.path.join(HOME, f"visit-{a.of}.txt")
        out = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "market.py"), "visit", a.of], env=env,
                             capture_output=True, text=True, creationflags=0x4000).stdout
        open(visit, "w", encoding="utf-8").write(out)
        said = (f"A replay of your thinking time as of {when}: the market as it stood then. {visit} holds what "
                f"came due, scored, and your journal (yours alone, `--of {a.of}` by default). The tools hold to "
                f"that moment; read nothing of the live fund (its notes, journal, saves or the trade record) "
                f"and nothing dated after {when}.")
        started = time.time()
        print(f"session {n + 1}: as of {when} ...", flush=True)
        r = subprocess.run([EXE, "reflect", a.of, said], env=env, creationflags=0x4000)
        print(f"  {'done' if r.returncode == 0 else 'failed'} in {(time.time() - started) / 60:.1f} min "
              f"(transcript: {os.path.join(HOME, f'think-{a.of}.log')})", flush=True)
    # every prediction against the whole archive
    subprocess.run([sys.executable, os.path.join(ROOT, "tools", "journal.py"), "resolve", "--of", a.of])
    subprocess.run([sys.executable, os.path.join(ROOT, "tools", "journal.py"), "show", "--of", a.of])


if __name__ == "__main__":
    main(sys.argv[1:])
