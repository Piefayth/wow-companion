"""The trading conversation replayed over the archived scans: at each moment a scan was
taken, as a kept scan wakes it live, its request runs as live (its thinking time, then its
own turn), seeing only the scans taken up to then (market.py's WC_MARKET_AS_OF). It keeps
a journal of its own from empty, and a paper fund from 10 g or --gold (tools/paper.py: the fund's
tools, with what sold settled by the scans after). Its predictions are scored by the
scans that came after; the fund is valued at the end by both of paper.py's counts of what
sold, the truth between them.

    python tools/replay.py [--of NAME] [--start HOURS] [--every HOURS] [--sessions N]
                           [--gold G] [--thinking MODEL] [--turn MODEL]

    --start     hours after the first archived scan to begin (default 48: the screens need
                that much history)
    --every     the fewest hours between sessions (default 12): each is at the first scan
                that many hours after the last
    --sessions  how many (default 3: each is a high-effort session and a turn, minutes and
                real money)
    --of        the replay's conversation, journal, paper fund and logs (default
                replay-<today>)
    --gold      the paper fund's starting gold (default 10)
    --thinking  the thinking time's model, --turn the turn's (default the companion's:
                Opus), e.g. claude-fable-5-2

Each session runs as `wow-companion reflect <of> <message> <thinking> <turn>`, from a copy
of the build (with its DLLs) taken at the start, so a rebuild meanwhile changes nothing
mid-replay. Its tools see the moment through WC_MARKET_AS_OF, and the strip refuses under
it: nothing reaches the game.
"""
import argparse
import glob
import os
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXE = os.path.join(ROOT, "target", "debug", "wow-companion.exe")
HOME = os.path.join(os.environ["LOCALAPPDATA"], "wow-companion")


def home_scans():
    """The times of the scans of the house played (tools/game.py), read in a process of its own: the archive read whole is about
    2 GB, which this process would otherwise hold for the hours the replay runs (six
    replays at once ran the PC out of memory, 2026-11-30)."""
    out = subprocess.check_output([sys.executable, "-I", "-c", "import sys; sys.path.insert(0, sys.argv[1]); import market, game; "
                                   "print(*sorted(s['taken'] for s in market.scans().values() if s['house'] == game.house()))",
                                   os.path.join(ROOT, "tools")], text=True)
    return [int(t) for t in out.split()]


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("--of", default="replay-" + time.strftime("%m%d"))
    ap.add_argument("--start", type=float, default=48)
    ap.add_argument("--every", type=float, default=12)
    ap.add_argument("--sessions", type=int, default=3)
    ap.add_argument("--gold", type=float, default=10)
    ap.add_argument("--thinking", default="")
    ap.add_argument("--turn", default="")
    a = ap.parse_args(argv)
    if a.of in ("l1", "l2", "r1", "r2", "main", "quick"):
        sys.exit("a replay keeps a journal of its own: name it something other than a conversation")
    for kept in (os.path.join(game.DATA, f"journal-{a.of}.json"), os.path.join(game.DATA, f"paper-{a.of}.json"),
                 os.path.join(HOME, f"thread-{a.of}.txt")):
        if os.path.exists(kept):
            sys.exit(f"{kept} exists: a replay starts from nothing (another --of, or delete it)")
    scans = home_scans()
    moments, at = [], scans[0] + a.start * 3600
    for taken in scans:
        if taken >= at and len(moments) < a.sessions:
            moments.append(taken)
            at = taken + a.every * 3600
    import paper
    paper.save(a.of, {"start": int(a.gold * 10000), "acts": []})
    copy = os.path.join(HOME, "replay-bin", a.of)
    os.makedirs(copy, exist_ok=True)
    for built in [EXE] + glob.glob(os.path.join(os.path.dirname(EXE), "*.dll")):
        shutil.copy2(built, copy)
    exe = os.path.join(copy, os.path.basename(EXE))
    for n, taken in enumerate(moments):
        at = taken + 60
        env = dict(os.environ, WC_MARKET_AS_OF=str(at))
        when = time.strftime("%m-%d %H:%M", time.localtime(at))
        said = (f"A {game.house()} auction house scan was kept, and the player is at the house. This is a replay, as of "
                f"{when}: the market as it stood then. `python -I tools/market.py visit` gives your predictions "
                f"due, scored, the fund's ledger and your journal (yours alone, `--of {a.of}` by default). The "
                f"fund is a paper fund from {game.money(a.gold * 1e4)}: `python -I tools/paper.py` (its docstring) does what WC.Trade, "
                f"the Look and the presses do in the game, so there is no strip, no game and no step to send, and "
                f"what you would ask of the player is done there. The tools hold to that moment; read nothing of "
                f"the live fund (its notes, journal, saves or the trade record) and nothing dated after {when}.")
        started = time.time()
        print(f"session {n + 1}: as of {when} ...", flush=True)
        r = subprocess.run([exe, "reflect", a.of, said, a.thinking, a.turn], env=env)
        print(f"  {'done' if r.returncode == 0 else 'failed'} in {(time.time() - started) / 60:.1f} min "
              f"(thinking: {os.path.join(HOME, f'think-{a.of}.log')})", flush=True)
    # every prediction against the whole archive, and the fund by both counts
    tools = os.path.join(ROOT, "tools")
    subprocess.run([sys.executable, "-I", os.path.join(tools, "journal.py"), "resolve", "--of", a.of])
    subprocess.run([sys.executable, "-I", os.path.join(tools, "journal.py"), "show", "--of", a.of])
    subprocess.run([sys.executable, "-I", os.path.join(tools, "paper.py"), "ledger", "--of", a.of])
    for fills in ("low", "high"):
        subprocess.run([sys.executable, "-I", os.path.join(tools, "paper.py"), "value", "--of", a.of, "--fills", fills])


if __name__ == "__main__":
    main(sys.argv[1:])
